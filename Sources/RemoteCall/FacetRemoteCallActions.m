// SPDX-License-Identifier: GPL-3.0-only
#import "FacetRemoteCallActions.h"

#import <dlfcn.h>
#import <mach/mach.h>
#import <string.h>

static NSError *FacetRCActionError(NSString *message) {
    return [NSError errorWithDomain:@"Facet.RemoteCall" code:100
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

// Resolve classes locally when already loaded in the shared cache, and fall
// back to remote NSClassFromString inside SpringBoard for SpringBoard-private
// classes (dlopen'ing SpringBoard.framework outside SpringBoard asserts in
// SBStaticInitializer on iOS 27).
static uint64_t FacetRCClass(RCDuoRemoteContext *remote, const char *name) {
    uint64_t cls = RCDuoRemoteLookupClass(remote, name);
    if (cls) return cls;
    uint64_t str = RCDuoRemoteCreateString(remote, name, NULL);
    if (!str) return 0;
    (void)RCDuoRemoteCallFunction(remote, "NSClassFromString", &str, 1, &cls,
                                  NULL);
    return cls;
}

static uint64_t FacetRCSel(RCDuoRemoteContext *remote, const char *name) {
    return RCDuoRemoteLookupSelector(remote, name);
}

static BOOL FacetRCMsg(RCDuoRemoteContext *remote, uint64_t object,
                       const char *selector, uint64_t a1, uint64_t a2,
                       uint64_t a3, uint64_t a4, uint64_t *result,
                       NSError **error) {
    uint64_t args[4] = {a1, a2, a3, a4};
    return RCDuoRemoteSendMessage(remote, object, selector, args, 4,
                                  result, error);
}

static BOOL FacetRCCall(RCDuoRemoteContext *remote, const char *symbol,
                        const uint64_t *args, NSUInteger count,
                        uint64_t *result, NSError **error) {
    return RCDuoRemoteCallFunction(remote, symbol, args, count, result,
                                   error);
}

static BOOL FacetRCRequire(uint64_t value, const char *what,
                           NSError **error) {
    if (value) return YES;
    if (error) *error = FacetRCActionError([NSString stringWithFormat:
        @"SpringBoard did not provide %s", what]);
    return NO;
}

// Resolve a shared-cache symbol inside SpringBoard with its own dlsym.
static uint64_t FacetRCRemoteSymbol(RCDuoRemoteContext *remote,
                                    const char *name, NSError **error) {
    uint64_t ns = RCDuoRemoteCreateString(remote, name, error);
    if (!ns) return 0;
    uint64_t cstr = 0;
    if (!FacetRCMsg(remote, ns, "UTF8String", 0, 0, 0, 0, &cstr, error) ||
        !cstr) return 0;
    uint64_t args[2] = {(uint64_t)(intptr_t)RTLD_DEFAULT, cstr};
    uint64_t symbol = 0;
    if (!FacetRCCall(remote, "dlsym", args, 2, &symbol, error) || !symbol) {
        if (error && !*error) {
            *error = FacetRCActionError([NSString stringWithFormat:
                @"SpringBoard symbol %s was unavailable", name]);
        }
        return 0;
    }
    return symbol;
}

// RemoteCall's ABI passes only integer x0-x7 arguments, so an NSTimer factory
// (whose NSTimeInterval argument lives in d0) cannot be called. A GCD source
// timer uses only integer arguments. Its handler is the aggregator's own
// -_updateTimeItems IMP, with the aggregator installed as the dispatch
// context, so it runs on SpringBoard's main queue once a second.
static BOOL FacetRCInstallSecondTicker(RCDuoRemoteContext *remote,
                                       uint64_t aggregator,
                                       uint64_t updateSelector,
                                       NSError **error) {
    // Idempotent per SpringBoard lifetime: keep the source associated with
    // the aggregator under the _updateTimeItems selector as a unique key.
    uint64_t existing = 0;
    uint64_t getArgs[2] = {aggregator, updateSelector};
    if (FacetRCCall(remote, "objc_getAssociatedObject", getArgs, 2,
                    &existing, NULL) && existing) {
        return YES;
    }

    uint64_t updateIMP = 0;
    if (!FacetRCMsg(remote, aggregator, "methodForSelector:", updateSelector,
                    0, 0, 0, &updateIMP, error) || !updateIMP) {
        if (error && !*error) *error = FacetRCActionError(
            @"SpringBoard _updateTimeItems IMP was unavailable");
        return NO;
    }

    uint64_t timerType = FacetRCRemoteSymbol(remote,
        "_dispatch_source_type_timer", error);
    if (!timerType) return NO;
    uint64_t mainQueue = FacetRCRemoteSymbol(remote, "_dispatch_main_q",
                                             error);
    if (!mainQueue) return NO;

    uint64_t createArgs[4] = {timerType, 0, 0, mainQueue};
    uint64_t source = 0;
    if (!FacetRCCall(remote, "dispatch_source_create", createArgs, 4,
                     &source, error) || !source) return NO;

    uint64_t contextArgs[2] = {source, aggregator};
    if (!FacetRCCall(remote, "dispatch_set_context", contextArgs, 2,
                     NULL, error)) return NO;

    uint64_t handlerArgs[2] = {source, updateIMP};
    if (!FacetRCCall(remote, "dispatch_source_set_event_handler_f",
                     handlerArgs, 2, NULL, error)) return NO;

    // DISPATCH_TIME_NOW = 0; 1 s period; 10 ms leeway.
    uint64_t timerArgs[4] = {source, 0, 1000000000ULL, 10000000ULL};
    if (!FacetRCCall(remote, "dispatch_source_set_timer", timerArgs, 4,
                     NULL, error)) return NO;

    uint64_t resumeArgs[1] = {source};
    if (!FacetRCCall(remote, "dispatch_resume", resumeArgs, 1,
                     NULL, error)) return NO;

    // OBJC_ASSOCIATION_ASSIGN keeps the raw pointer; the +1 reference from
    // dispatch_source_create is intentionally never released, so the timer
    // stays alive for SpringBoard's lifetime.
    uint64_t setArgs[4] = {aggregator, updateSelector, source, 0};
    (void)FacetRCCall(remote, "objc_setAssociatedObject", setArgs, 4,
                      NULL, NULL);
    return YES;
}

BOOL FacetRCActionStatusBarTimeFormat(RCDuoRemoteContext *remote,
                                      NSString *format,
                                      BOOL liveSeconds,
                                      NSError **error) {
    uint64_t fmt = RCDuoRemoteCreateString(remote,
        (format.length ? format : @"HH:mm").UTF8String, error);
    uint64_t appClass = FacetRCClass(remote, "UIApplication");
    uint64_t app = 0;
    if (!fmt || !appClass ||
        !FacetRCMsg(remote, appClass, "sharedApplication", 0, 0, 0, 0,
                    &app, error))
        return NO;
    uint64_t aggregator = 0;
    if (!FacetRCMsg(remote, app, "statusBarStateAggregator", 0, 0, 0, 0,
                    &aggregator, error) || !aggregator) {
        if (error && !*error) *error = FacetRCActionError(
            @"SpringBoard statusBarStateAggregator was unavailable");
        return NO;
    }
    uint64_t key = RCDuoRemoteCreateString(remote,
                                           "_timeItemDateFormatter", error);
    uint64_t formatter = 0;
    if (key && FacetRCMsg(remote, aggregator, "valueForKey:", key, 0, 0, 0,
                         &formatter, error) && formatter)
        (void)FacetRCMsg(remote, formatter, "setDateFormat:", fmt, 0, 0, 0,
                         NULL, error);
    uint64_t shortKey = RCDuoRemoteCreateString(remote,
        "_shortTimeItemDateFormatter", error);
    uint64_t shortFormatter = 0;
    if (shortKey && FacetRCMsg(remote, aggregator, "valueForKey:", shortKey,
                               0, 0, 0, &shortFormatter, error) &&
        shortFormatter)
        (void)FacetRCMsg(remote, shortFormatter, "setDateFormat:", fmt, 0, 0,
                         0, NULL, error);
    uint64_t update = FacetRCSel(remote, "_updateTimeItems");
    if (!update) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard _updateTimeItems selector was unavailable");
        return NO;
    }
    (void)FacetRCMsg(remote, aggregator,
                     "performSelectorOnMainThread:withObject:waitUntilDone:",
                     update, 0, 0, 0, NULL, error);

    // SpringBoard only refreshes its status-bar clock once a minute. A format
    // containing seconds therefore stays static until the minute changes. We can
    // install a 1-second GCD timer to make the seconds tick live, but that forces
    // a status-bar re-render every second (SBStatusBarStateAggregator only skips
    // the update when the string is unchanged, which with :ss it never is), which
    // is costly on iOS 27 and makes SpringBoard laggy. So only install the ticker
    // when the user has explicitly opted into live seconds.
    BOOL hasSeconds = [format rangeOfString:@"s"].location != NSNotFound ||
                      [format rangeOfString:@"S"].location != NSNotFound;
    if (liveSeconds && hasSeconds) {
        NSError *tickerError = nil;
        if (!FacetRCInstallSecondTicker(remote, aggregator, update,
                                        &tickerError)) {
            if (error) *error = tickerError ?: FacetRCActionError(
                @"SpringBoard second-ticker installation failed");
            return NO;
        }
    }
    return YES;
}

BOOL FacetRCActionHideIconLabels(RCDuoRemoteContext *remote, NSError **error) {
    uint64_t clsNSObject = FacetRCClass(remote, "NSObject");
    uint64_t clsSBIconView = FacetRCClass(remote, "SBIconView");
    if (!clsNSObject || !clsSBIconView) {
        if (error) *error = FacetRCActionError(
            @"SBIconView classes were unavailable in SpringBoard");
        return NO;
    }
    uint64_t selIsProxy = FacetRCSel(remote, "isProxy");
    uint64_t methodReturn0 = 0;
    if (!FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsNSObject, selIsProxy}, 2,
                     &methodReturn0, error) || !methodReturn0)
        return NO;
    uint64_t impReturn0 = 0;
    if (!FacetRCCall(remote, "method_getImplementation",
                     (uint64_t[]){methodReturn0}, 1, &impReturn0, error) ||
        !FacetRCRequire(impReturn0, "SBIconView return-NO IMP", error))
        return NO;
    uint64_t selGet = FacetRCSel(remote, "allowsLabelArea");
    uint64_t methodGet = 0;
    if (!FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsSBIconView, selGet}, 2,
                     &methodGet, error) || !methodGet) {
        if (error && !*error) *error = FacetRCActionError(
            @"SBIconView allowsLabelArea was unavailable");
        return NO;
    }
    if (!FacetRCCall(remote, "method_setImplementation",
                     (uint64_t[]){methodGet, impReturn0}, 2, NULL, error))
        return NO;
    uint64_t selNoOp = FacetRCSel(remote, "self");
    uint64_t methodNoOp = 0;
    if (!FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsNSObject, selNoOp}, 2, &methodNoOp,
                     error) || !methodNoOp)
        return NO;
    uint64_t impNoOp = 0;
    if (!FacetRCCall(remote, "method_getImplementation",
                     (uint64_t[]){methodNoOp}, 1, &impNoOp, error) ||
        !impNoOp)
        return NO;
    uint64_t selSet = FacetRCSel(remote, "setAllowsLabelArea:");
    uint64_t methodSet = 0;
    if (!FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsSBIconView, selSet}, 2, &methodSet,
                     error) || !methodSet) {
        if (error && !*error) *error = FacetRCActionError(
            @"SBIconView setAllowsLabelArea: was unavailable");
        return NO;
    }
    if (!FacetRCCall(remote, "method_setImplementation",
                     (uint64_t[]){methodSet, impNoOp}, 2, NULL, error))
        return NO;
    return YES;
}

// CoverSheet darkens the wallpaper behind Lock Screen notifications. The dim
// controller asks itself -isDimVisible on every update and hides its layers
// when the answer is NO, so answer NO with NSObject's own -isProxy IMP. This
// also covers the layer staying dark after the notifications are gone.
BOOL FacetRCActionDisableNotificationDimming(RCDuoRemoteContext *remote,
                                             NSError **error) {
    uint64_t clsNSObject = FacetRCClass(remote, "NSObject");
    uint64_t clsDim =
        FacetRCClass(remote, "CSNotificationLegibilityDimController");
    if (!clsNSObject || !clsDim) {
        if (error) *error = FacetRCActionError(
            @"CSNotificationLegibilityDimController was unavailable in SpringBoard");
        return NO;
    }
    uint64_t methodVisible = 0, methodNo = 0, impNo = 0, impOld = 0;
    if (!FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsDim, FacetRCSel(remote, "isDimVisible")},
                     2, &methodVisible, error) ||
        !FacetRCRequire(methodVisible, "isDimVisible", error))
        return NO;
    if (!FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsNSObject, FacetRCSel(remote, "isProxy")},
                     2, &methodNo, error) ||
        !FacetRCRequire(methodNo, "isProxy", error))
        return NO;
    if (!FacetRCCall(remote, "method_getImplementation",
                     (uint64_t[]){methodNo}, 1, &impNo, error) ||
        !FacetRCRequire(impNo, "return-NO IMP", error))
        return NO;
    return FacetRCCall(remote, "method_setImplementation",
                       (uint64_t[]){methodVisible, impNo}, 2, &impOld,
                       error) &&
        FacetRCRequire(impOld, "the original isDimVisible IMP", error);
}

// Sends an argument-free message that must return something. A missing receiver
// is passed through, so a chain of these reports its first failure.
static uint64_t FacetRCGet(RCDuoRemoteContext *remote, uint64_t object,
                           const char *getter, NSError **error) {
    uint64_t result = 0;
    if (object && !FacetRCMsg(remote, object, getter, 0, 0, 0, 0, &result,
                              error)) return 0;
    if (!result && !(error && *error)) FacetRCRequire(0, getter, error);
    return result;
}

static uint64_t FacetRCMethod(RCDuoRemoteContext *remote, uint64_t cls,
                              const char *selector, NSError **error) {
    uint64_t method = 0;
    if (cls && !FacetRCCall(remote, "class_getInstanceMethod",
                            (uint64_t[]){cls, FacetRCSel(remote, selector)},
                            2, &method, error)) return 0;
    if (!method && !(error && *error)) FacetRCRequire(0, selector, error);
    return method;
}

// Returns the ivar's name as an NSString key once the class is known to have
// it: key-value coding raises inside SpringBoard for a key that is missing.
static uint64_t FacetRCIvarKey(RCDuoRemoteContext *remote, uint64_t cls,
                               const char *name, NSError **error) {
    uint64_t key = RCDuoRemoteCreateString(remote, name, error), ivar = 0;
    uint64_t cName = key ? FacetRCGet(remote, key, "UTF8String", error) : 0;
    if (!cName || !FacetRCCall(remote, "class_getInstanceVariable",
                               (uint64_t[]){cls, cName}, 2, &ivar, error) ||
        !FacetRCRequire(ivar, name, error))
        return 0;
    return key;
}

// Returns the IMP of `selector` only when its machine code is exactly `code`.
// Every process maps the same shared cache, so the instructions SpringBoard
// would run can be compared from here before anything is changed.
static uint64_t FacetRCKnownIMP(RCDuoRemoteContext *remote, uint64_t cls,
                                const char *selector, const uint32_t *code,
                                size_t count, NSError **error) {
    uint64_t method = FacetRCMethod(remote, cls, selector, error), imp = 0;
    if (!method || !FacetRCCall(remote, "method_getImplementation", &method, 1,
                                &imp, error))
        return 0;
    uint32_t found[16] = {0};
    vm_size_t size = count * sizeof(uint32_t), copied = 0;
    // The mask drops the pointer authentication bits of an arm64e IMP.
    if (imp && size <= sizeof(found) &&
        vm_read_overwrite(mach_task_self(),
                          (vm_address_t)(imp & 0x7fffffffffULL), size,
                          (vm_address_t)found, &copied) == KERN_SUCCESS &&
        copied == size && memcmp(found, code, size) == 0)
        return imp;
    if (error) *error = FacetRCActionError([NSString stringWithFormat:
        @"%s is different on this iOS version, nothing was changed",
        selector]);
    return 0;
}

// Keeps CoverSheet's dimming, but only while a notification is on screen.
//
// CoverSheet dims from a remembered list offset, so the wallpaper can stay dark
// after the last notification is gone. It does track whether a notification is
// on screen, but only uses that for a "localized dim mode":
//     mode = wallpaper obscured && only media showing && no notification
// Pinning the first two flags to YES turns the mode into "no notification on
// screen", and CoverSheet already republishes it whenever that changes.
//
// The dim controller then gets two accessors that exist elsewhere in the system
// (its bytes 10-15 are padding between a BOOL at 9 and a double at 16):
//     setLocalizedDimMode:  stores the mode in byte 12
//     isDimVisible          byte 8 (_dimVisible) is 1 and the int at 12 is not 1
// _dimVisible still hides the dimming for Always On, Reduce Transparency and the
// wallpaper switcher. None of this needs the previous isDimVisible IMP, so this
// and FacetRCActionDisableNotificationDimming can replace each other.
BOOL FacetRCActionDimOnlyWithNotifications(RCDuoRemoteContext *remote,
                                           NSError **error) {
    static const uint32_t storeByte8[] = {0x39002002, 0xd65f03c0};
    static const uint32_t storeByte9[] = {0x39002402, 0xd65f03c0};
    static const uint32_t loadDouble16[] = {0xfd400800, 0xd65f03c0};
    static const uint32_t storeByte12[] = {0x39003002, 0xd65f03c0};
    static const uint32_t byte8AndNotInt12[] = {
        0x39402008, 0x7100051f, 0x540000a1, 0xb9400c08, 0x7100051f,
        0x1a9f07e0, 0xd65f03c0, 0x52800000, 0xd65f03c0,
    };
    static const char updateMode[] =
        "_updateNotificationDimmingLayerLocalizedDimMode";
    static const char updateLayer[] = "_updateNotificationDimmingLayer";

    // 1. The live objects.
    uint64_t manager = FacetRCGet(
        remote, FacetRCClass(remote, "SBLockScreenManager"), "sharedInstance",
        error);
    uint64_t cover = FacetRCGet(remote, manager, "coverSheetViewController",
                                error);
    uint64_t page = FacetRCGet(remote, cover, "mainPageContentViewController",
                               error);
    uint64_t list = FacetRCGet(remote, page, "combinedListViewController",
                               error);
    uint64_t dim = list ? FacetRCGet(
        remote, cover, "notificationLegibilityDimController", error) : 0;
    uint64_t clsCover = dim ? FacetRCGet(remote, cover, "class", error) : 0;
    uint64_t clsList = clsCover ? FacetRCGet(remote, list, "class", error) : 0;
    uint64_t clsDim = clsList ? FacetRCGet(remote, dim, "class", error) : 0;
    if (!clsDim) return NO;

    // 2. Look up and check everything before changing anything.
    uint64_t obscured = FacetRCIvarKey(remote, clsList,
                                       "_isWallpaperObscured", error);
    uint64_t mediaOnly = obscured ? FacetRCIvarKey(
        remote, clsList, "_hasOnlyMediaInSupplementaryContainers", error) : 0;
    uint64_t onScreen = mediaOnly ? FacetRCIvarKey(
        remote, clsList, "_notificationsVisibleInViewport", error) : 0;
    uint64_t component = onScreen ? FacetRCIvarKey(
        remote, clsList, "_notificationDimmingLayerComponent", error) : 0;
    uint64_t oldMode = component ? FacetRCIvarKey(
        remote, clsDim, "_localizedDimMode", error) : 0;
    if (!oldMode) return NO;
    uint64_t setObscured = 0, setMediaOnly = 0, setMode = 0, isVisible = 0;
    if (!(setObscured = FacetRCMethod(
              remote, clsList, "coverSheetViewController:didObscureWallpaper:",
              error)) ||
        !(setMediaOnly = FacetRCMethod(
              remote, clsList, "_updateMediaOnlyFlagInSupplementaryContainers",
              error)) ||
        !(setMode = FacetRCMethod(remote, clsDim, "setLocalizedDimMode:",
                                  error)) ||
        !(isVisible = FacetRCMethod(remote, clsDim, "isDimVisible", error)) ||
        !FacetRCMethod(remote, clsList, updateMode, error) ||
        !FacetRCMethod(remote, clsCover, updateLayer, error) ||
        !FacetRCKnownIMP(remote, clsDim, "setDimVisible:", storeByte8, 2,
                         error) ||
        !FacetRCKnownIMP(remote, clsDim, "setShouldAnimate:", storeByte9, 2,
                         error) ||
        !FacetRCKnownIMP(remote, clsDim, "fadeAnchorY", loadDouble16, 2,
                         error))
        return NO;
    uint64_t impStore = FacetRCKnownIMP(
        remote,
        FacetRCClass(remote, "UIInterfaceActionSelectionTrackingController"),
        "setSelectionGestureIsTracking:", storeByte12, 2, error);
    uint64_t impTest = impStore ? FacetRCKnownIMP(
        remote, FacetRCClass(remote, "PLPersistentHistoryTransactionModifiers"),
        "isSyncable", byte8AndNotInt12, 9, error) : 0;
    uint64_t methodNo = impTest ? FacetRCMethod(
        remote, FacetRCClass(remote, "NSObject"), "isProxy", error) : 0;
    uint64_t clsNumber = FacetRCClass(remote, "NSNumber");
    uint64_t impNo = 0, no = 0, yes = 0;
    if (!methodNo ||
        !FacetRCCall(remote, "method_getImplementation", &methodNo, 1, &impNo,
                     error) ||
        !FacetRCRequire(impNo, "return-NO IMP", error) ||
        !FacetRCMsg(remote, clsNumber, "numberWithBool:", 0, 0, 0, 0, &no,
                    error) ||
        !FacetRCMsg(remote, clsNumber, "numberWithBool:", 1, 0, 0, 0, &yes,
                    error) ||
        !FacetRCRequire(no && yes, "numberWithBool:", error))
        return NO;

    // 3. Swap the accessors, then pin the two flags. The original mode field is
    // cleared once nothing writes it any more, so the usual dim view stays in
    // use. Stopping halfway still leaves notifications dimmed.
    if (!FacetRCCall(remote, "method_setImplementation",
                     (uint64_t[]){setMode, impStore}, 2, NULL, error) ||
        !FacetRCMsg(remote, dim, "setValue:forKey:", no, oldMode, 0, 0, NULL,
                    error) ||
        !FacetRCCall(remote, "method_setImplementation",
                     (uint64_t[]){isVisible, impTest}, 2, NULL, error) ||
        !FacetRCCall(remote, "method_setImplementation",
                     (uint64_t[]){setObscured, impNo}, 2, NULL, error) ||
        !FacetRCCall(remote, "method_setImplementation",
                     (uint64_t[]){setMediaOnly, impNo}, 2, NULL, error) ||
        !FacetRCMsg(remote, list, "setValue:forKey:", yes, obscured, 0, 0,
                    NULL, error) ||
        !FacetRCMsg(remote, list, "setValue:forKey:", yes, mediaOnly, 0, 0,
                    NULL, error))
        return NO;

    // 4. Let CoverSheet work out the mode and redraw on its main thread.
    if (!FacetRCMsg(remote, list,
                    "performSelectorOnMainThread:withObject:waitUntilDone:",
                    FacetRCSel(remote, updateMode), 0, 1, 0, NULL, error) ||
        !FacetRCMsg(remote, cover,
                    "performSelectorOnMainThread:withObject:waitUntilDone:",
                    FacetRCSel(remote, updateLayer), 0, 1, 0, NULL, error))
        return NO;

    // 5. The mode must now be the opposite of "a notification is on screen".
    uint64_t shown = 0, mode = 0;
    if (!FacetRCMsg(remote, list, "valueForKey:", onScreen, 0, 0, 0, &shown,
                    error) ||
        !FacetRCMsg(remote, shown, "boolValue", 0, 0, 0, 0, &shown, error) ||
        !FacetRCMsg(remote, list, "valueForKey:", component, 0, 0, 0,
                    &component, error) ||
        !(mode = FacetRCGet(remote, component, "value", error)) ||
        !FacetRCMsg(remote, mode, "integerValue", 0, 0, 0, 0, &mode, error))
        return NO;
    if (mode == ((shown & 0xff) ? 0 : 1)) return YES;
    if (error) *error = FacetRCActionError(
        @"SpringBoard did not pick up the change, respring to undo it");
    return NO;
}

BOOL FacetRCActionDockColumns(RCDuoRemoteContext *remote, int count,
                              NSError **error) {
    if (count < 1) count = 1;
    if (count > 50) count = 50;
    uint64_t cls = FacetRCClass(remote, "SBIconController");
    uint64_t ctrl = 0;
    if (!cls || !FacetRCMsg(remote, cls, "sharedInstance", 0, 0, 0, 0,
                            &ctrl, error) || !ctrl)
        return NO;
    uint64_t manager = 0, dock = 0;
    if (FacetRCMsg(remote, ctrl, "iconManager", 0, 0, 0, 0, &manager, error) &&
        manager)
        (void)FacetRCMsg(remote, manager, "dockListView", 0, 0, 0, 0, &dock,
                         error);
    if (!dock)
        (void)FacetRCMsg(remote, ctrl, "dockListView", 0, 0, 0, 0, &dock,
                         error);
    if (!dock) {
        if (error && !*error) *error = FacetRCActionError(
            @"SpringBoard dockListView was unavailable");
        return NO;
    }
    uint64_t model = 0;
    if (FacetRCMsg(remote, dock, "model", 0, 0, 0, 0, &model, error) &&
        !model)
        (void)FacetRCMsg(remote, dock, "iconListModel", 0, 0, 0, 0, &model,
                         error);
    if (model) {
        uint64_t oldGrid = 0;
        (void)FacetRCMsg(remote, model, "gridSize", 0, 0, 0, 0, &oldGrid,
                         error);
        uint64_t newGrid = (oldGrid & 0xffff0000ULL) |
            ((uint64_t)count & 0xffffULL);
        (void)FacetRCMsg(remote, model, "setGridSize:", newGrid, 0, 0, 0,
                         NULL, error);
    }
    uint64_t layout = 0;
    if (FacetRCMsg(remote, dock, "layout", 0, 0, 0, 0, &layout, error) &&
        layout) {
        uint64_t config = 0;
        if (FacetRCMsg(remote, layout, "layoutConfiguration", 0, 0, 0, 0,
                       &config, error) && config)
            (void)FacetRCMsg(remote, config,
                             "setNumberOfPortraitColumns:", (uint64_t)count,
                             0, 0, 0, NULL, error);
    }
    uint64_t setNeedsLayout = FacetRCSel(remote, "setNeedsLayout");
    if (setNeedsLayout)
        (void)FacetRCMsg(remote, dock,
                         "performSelectorOnMainThread:withObject:waitUntilDone:",
                         setNeedsLayout, 0, 0, 0, NULL, error);
    return YES;
}

BOOL FacetRCActionUpsideDown(RCDuoRemoteContext *remote, NSError **error) {
    uint64_t clsAlert = FacetRCClass(remote, "SBAlertItemRootViewController");
    uint64_t clsHome = FacetRCClass(remote, "SBHomeScreenViewController");
    uint64_t clsLock =
        FacetRCClass(remote, "SBCoverSheetPrimarySlidingViewController");
    uint64_t clsShelf =
        FacetRCClass(remote, "SBShelfExpansionSwitcherModifier");
    uint64_t clsTraits =
        FacetRCClass(remote, "SBTraitsSceneParticipantDelegate");
    if (!clsAlert || !clsHome || !clsLock || !clsShelf || !clsTraits) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard orientation classes were unavailable");
        return NO;
    }
    uint64_t selAllowed = FacetRCSel(remote,
                                     "_isAllowedToHavePortraitUpsideDown");
    uint64_t selOrientations = FacetRCSel(remote,
                                          "supportedInterfaceOrientations");
    uint64_t selOrientationMode = FacetRCSel(remote, "_orientationMode");
    uint64_t selSupportedOrientations =
        FacetRCSel(remote, "_supportedOrientations");
    uint64_t selReturn6 = FacetRCSel(remote, "transactionCompletionOptions");
    uint64_t methodReturn6 = 0, methodHome = 0, methodLock = 0;
    uint64_t methodAllowed = 0, methodMode = 0, methodSupported = 0;
    uint64_t methodAlert = 0;
    if (!FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsShelf, selReturn6}, 2, &methodReturn6,
                     error) ||
        !FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsHome, selOrientations}, 2, &methodHome,
                     error) ||
        !FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsLock, selOrientations}, 2, &methodLock,
                     error) ||
        !FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsTraits, selAllowed}, 2, &methodAllowed,
                     error) ||
        !FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsTraits, selOrientationMode}, 2,
                     &methodMode, error) ||
        !FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsTraits, selSupportedOrientations}, 2,
                     &methodSupported, error) ||
        !FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsAlert, selOrientations}, 2, &methodAlert,
                     error) ||
        !methodReturn6 || !methodHome || !methodLock || !methodAllowed ||
        !methodMode || !methodSupported || !methodAlert) {
        if (error && !*error) *error = FacetRCActionError(
            @"SpringBoard orientation methods were incomplete");
        return NO;
    }
    uint64_t impReturn6 = 0, impAllowed = 0, impAlert = 0;
    if (!FacetRCCall(remote, "method_getImplementation",
                     (uint64_t[]){methodReturn6}, 1, &impReturn6, error) ||
        !FacetRCCall(remote, "method_getImplementation",
                     (uint64_t[]){methodAllowed}, 1, &impAllowed, error) ||
        !FacetRCCall(remote, "method_getImplementation",
                     (uint64_t[]){methodAlert}, 1, &impAlert, error) ||
        !impReturn6 || !impAllowed || !impAlert)
        return NO;
    return FacetRCCall(remote, "method_setImplementation",
                       (uint64_t[]){methodHome, impReturn6}, 2, NULL, error) &&
        FacetRCCall(remote, "method_setImplementation",
                    (uint64_t[]){methodLock, impReturn6}, 2, NULL, error) &&
        FacetRCCall(remote, "method_setImplementation",
                    (uint64_t[]){methodAllowed, impAllowed}, 2, NULL, error) &&
        FacetRCCall(remote, "method_setImplementation",
                    (uint64_t[]){methodMode, impAlert}, 2, NULL, error) &&
        FacetRCCall(remote, "method_setImplementation",
                    (uint64_t[]){methodSupported, impAlert}, 2, NULL, error);
}

BOOL FacetRCActionFloatingDock(RCDuoRemoteContext *remote, NSError **error) {
    uint64_t clsLock =
        FacetRCClass(remote, "SBCoverSheetPrimarySlidingViewController");
    uint64_t clsDock = FacetRCClass(remote, "SBFloatingDockController");
    uint64_t clsIcon = FacetRCClass(remote, "SBIconController");
    uint64_t clsWorkspace = FacetRCClass(remote, "SBMainWorkspace");
    if (!clsLock || !clsDock || !clsIcon || !clsWorkspace) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard Floating Dock classes were unavailable");
        return NO;
    }
    uint64_t selSupported = FacetRCSel(remote, "isFloatingDockSupported");
    uint64_t selUtilities =
        FacetRCSel(remote, "isFloatingDockUtilitiesSupported");
    uint64_t selReturn1 = FacetRCSel(remote, "_canShowWhileLocked");
    uint64_t methodSupported = 0, methodUtilities = 0, methodReturn1 = 0;
    if (!FacetRCCall(remote, "class_getClassMethod",
                     (uint64_t[]){clsDock, selSupported}, 2,
                     &methodSupported, error) ||
        !FacetRCCall(remote, "class_getClassMethod",
                     (uint64_t[]){clsDock, selUtilities}, 2,
                     &methodUtilities, error) ||
        !FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsLock, selReturn1}, 2, &methodReturn1,
                     error) ||
        !methodSupported || !methodUtilities || !methodReturn1) {
        if (error && !*error) *error = FacetRCActionError(
            @"SpringBoard Floating Dock support methods were unavailable");
        return NO;
    }
    uint64_t impReturn1 = 0;
    if (!FacetRCCall(remote, "method_getImplementation",
                     (uint64_t[]){methodReturn1}, 1, &impReturn1, error) ||
        !impReturn1)
        return NO;
    if (!FacetRCCall(remote, "method_setImplementation",
                     (uint64_t[]){methodSupported, impReturn1}, 2, NULL,
                     error) ||
        !FacetRCCall(remote, "method_setImplementation",
                     (uint64_t[]){methodUtilities, impReturn1}, 2, NULL,
                     error))
        return NO;
    uint64_t workspace = 0, scene = 0, iconController = 0;
    if (!FacetRCMsg(remote, clsWorkspace, "sharedInstance", 0, 0, 0, 0,
                    &workspace, error) || !workspace ||
        !FacetRCMsg(remote, workspace, "mainWindowScene", 0, 0, 0, 0,
                    &scene, error) || !scene ||
        !FacetRCMsg(remote, clsIcon, "sharedInstance", 0, 0, 0, 0,
                    &iconController, error) || !iconController)
        return NO;
    uint64_t create = FacetRCSel(remote,
        "createFloatingDockControllerForWindowScene:");
    uint64_t responds = 0;
    if (!FacetRCMsg(remote, iconController, "respondsToSelector:", create, 0,
                    0, 0, &responds, error))
        return NO;
    uint64_t dockController = 0;
    if (responds) {
        if (!FacetRCMsg(remote, iconController,
                        "createFloatingDockControllerForWindowScene:",
                        scene, 0, 0, 0, &dockController, error))
            return NO;
    } else {
        uint64_t homeScreenController = 0;
        if (!FacetRCMsg(remote, scene, "homeScreenController", 0, 0, 0, 0,
                        &homeScreenController, error) ||
            !homeScreenController ||
            !FacetRCMsg(remote, homeScreenController,
                        "createFloatingDockControllerForWindowScene:",
                        scene, 0, 0, 0, &dockController, error))
            return NO;
    }
    if (!dockController) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard did not create a Floating Dock controller");
        return NO;
    }
    uint64_t sceneDelegate = 0, sceneContext = 0;
    if (!FacetRCMsg(remote, scene, "delegate", 0, 0, 0, 0, &sceneDelegate,
                    error) || !sceneDelegate ||
        !FacetRCMsg(remote, sceneDelegate, "_sbWindowSceneContext", 0, 0, 0,
                    0, &sceneContext, error) || !sceneContext ||
        !FacetRCMsg(remote, sceneContext, "setFloatingDockController:",
                    dockController, 0, 0, 0, NULL, error))
        return NO;
    uint64_t iconManager = 0, rootFolder = 0;
    if (FacetRCMsg(remote, iconController, "iconManager", 0, 0, 0, 0,
                   &iconManager, error) && iconManager &&
        FacetRCMsg(remote, iconManager, "rootFolderController", 0, 0, 0, 0,
                   &rootFolder, error) && rootFolder) {
        uint64_t selDockListView = FacetRCSel(remote, "dockListView");
        uint64_t hasDockView = 0;
        if (FacetRCMsg(remote, rootFolder, "respondsToSelector:",
                       selDockListView, 0, 0, 0, &hasDockView, error) &&
            hasDockView) {
            uint64_t dockView = 0, dockBackground = 0;
            if (FacetRCMsg(remote, rootFolder, "dockListView", 0, 0, 0, 0,
                           &dockView, error) && dockView &&
                FacetRCMsg(remote, dockView, "superview", 0, 0, 0, 0,
                           &dockBackground, error) && dockBackground)
                (void)FacetRCMsg(remote, dockBackground, "setHidden:", 1, 0, 0,
                                 0, NULL, error);
        }
    }
    return YES;
}

BOOL FacetRCActionGridAppSwitcher(RCDuoRemoteContext *remote,
                                  NSError **error) {
    uint64_t clsDeck = FacetRCClass(remote, "SBDeckSwitcherModifier");
    uint64_t clsSettings = FacetRCClass(remote, "SBAppSwitcherSettings");
    if (!clsDeck || !clsSettings) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard app switcher classes were unavailable");
        return NO;
    }
    uint64_t selStyle = FacetRCSel(remote, "switcherStyle");
    uint64_t selDockUpdate = FacetRCSel(remote, "dockUpdateMode");
    uint64_t methodStyle = 0, methodDock = 0;
    if (!FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsSettings, selStyle}, 2, &methodStyle,
                     error) ||
        !FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsDeck, selDockUpdate}, 2, &methodDock,
                     error) || !methodStyle || !methodDock) {
        if (error && !*error) *error = FacetRCActionError(
            @"SpringBoard switcher style methods were unavailable");
        return NO;
    }
    uint64_t impDock = 0;
    if (!FacetRCCall(remote, "method_getImplementation",
                     (uint64_t[]){methodDock}, 1, &impDock, error) ||
        !impDock)
        return NO;
    return FacetRCCall(remote, "method_setImplementation",
                       (uint64_t[]){methodStyle, impDock}, 2, NULL, error);
}

BOOL FacetRCActionDebugOverlay(RCDuoRemoteContext *remote, NSError **error) {
    uint64_t clsWorkspace = FacetRCClass(remote, "SBMainWorkspace");
    uint64_t clsOverlay = FacetRCClass(remote, "UIDebuggingInformationOverlay");
    uint64_t clsHandler =
        FacetRCClass(remote, "UIDebuggingInformationOverlayInvokeGestureHandler");
    uint64_t clsTap = FacetRCClass(remote, "UITapGestureRecognizer");
    uint64_t clsWindow = FacetRCClass(remote, "UIWindow");
    if (!clsWorkspace || !clsOverlay || !clsHandler || !clsTap || !clsWindow) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard debug overlay classes were unavailable");
        return NO;
    }
    uint64_t selInit = FacetRCSel(remote, "init");
    uint64_t methodWindowInit = 0, methodOverlayInit = 0;
    if (!FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsWindow, selInit}, 2,
                     &methodWindowInit, error) ||
        !FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){clsOverlay, selInit}, 2,
                     &methodOverlayInit, error) ||
        !methodWindowInit || !methodOverlayInit) {
        if (error && !*error) *error = FacetRCActionError(
            @"SpringBoard debug overlay init methods were unavailable");
        return NO;
    }
    uint64_t impWindowInit = 0;
    if (!FacetRCCall(remote, "method_getImplementation",
                     (uint64_t[]){methodWindowInit}, 1, &impWindowInit,
                     error) || !impWindowInit)
        return NO;
    if (!FacetRCCall(remote, "method_setImplementation",
                     (uint64_t[]){methodOverlayInit, impWindowInit}, 2, NULL,
                     error))
        return NO;
    uint64_t workspace = 0, scene = 0;
    if (!FacetRCMsg(remote, clsWorkspace, "sharedInstance", 0, 0, 0, 0,
                    &workspace, error) || !workspace ||
        !FacetRCMsg(remote, workspace, "mainWindowScene", 0, 0, 0, 0,
                    &scene, error) || !scene)
        return NO;
    uint64_t selOverlay = FacetRCSel(remote, "overlay");
    uint64_t selSetScene = FacetRCSel(remote, "setWindowScene:");
    if (!FacetRCMsg(remote, clsOverlay,
                    "performSelectorOnMainThread:withObject:waitUntilDone:",
                    selOverlay, 0, 1, 0, NULL, error))
        return NO;
    uint64_t overlay = 0;
    if (!FacetRCMsg(remote, clsOverlay, "overlay", 0, 0, 0, 0, &overlay,
                    error) || !overlay)
        return NO;
    if (!FacetRCMsg(remote, overlay,
                    "performSelectorOnMainThread:withObject:waitUntilDone:",
                    selSetScene, scene, 1, 0, NULL, error))
        return NO;
    uint64_t target = 0;
    if (!FacetRCMsg(remote, clsHandler, "mainHandler", 0, 0, 0, 0, &target,
                    error) || !target)
        return NO;
    uint64_t gesture = 0;
    if (!FacetRCMsg(remote, clsTap, "alloc", 0, 0, 0, 0, &gesture, error) ||
        !gesture)
        return NO;
    uint64_t selActivate = FacetRCSel(remote, "_handleActivationGesture:");
    if (!FacetRCMsg(remote, gesture, "initWithTarget:action:", target,
                    selActivate, 0, 0, &gesture, error) || !gesture)
        return NO;
    if (!FacetRCMsg(remote, gesture, "setNumberOfTapsRequired:", 2, 0, 0, 0,
                    NULL, error))
        return NO;
    uint64_t app = 0, statusBar = 0;
    uint64_t appClass = FacetRCClass(remote, "UIApplication");
    if (!appClass ||
        !FacetRCMsg(remote, appClass, "sharedApplication", 0, 0, 0, 0, &app,
                    error) || !app ||
        !FacetRCMsg(remote, app, "statusBarForEmbeddedDisplay", 0, 0, 0, 0,
                    &statusBar, error) || !statusBar)
        return NO;
    uint64_t selAdd = FacetRCSel(remote, "addGestureRecognizer:");
    if (!FacetRCMsg(remote, statusBar,
                    "performSelectorOnMainThread:withObject:waitUntilDone:",
                    selAdd, gesture, 1, 0, NULL, error))
        return NO;
    return YES;
}

BOOL FacetRCActionPerformanceHUD(RCDuoRemoteContext *remote, int mode,
                                 NSError **error) {
    const uint64_t hudFlag = 0x10000000ULL;
    uint64_t flags = 0;
    if (!FacetRCCall(remote, "CARenderServerGetDebugFlags",
                     (uint64_t[]){0}, 1, &flags, error))
        return NO;
    if (mode >= 0) {
        if (!FacetRCCall(remote, "CARenderServerSetDebugValue",
                         (uint64_t[]){0, 1, (uint64_t)mode}, 3, NULL, error))
            return NO;
        flags |= hudFlag;
    } else {
        flags &= ~hudFlag;
    }
    return FacetRCCall(remote, "CARenderServerSetDebugFlags",
                       (uint64_t[]){0, hudFlag, flags}, 3, NULL, error);
}

BOOL FacetRCActionHomeScreenGrid(RCDuoRemoteContext *remote, int columns,
                                 int rows, NSError **error) {
    if (columns < 1) columns = 1;
    if (rows < 1) rows = 1;
    uint64_t cls = FacetRCClass(remote, "SBIconController");
    uint64_t controller = 0;
    if (!cls || !FacetRCMsg(remote, cls, "sharedInstance", 0, 0, 0, 0,
                            &controller, error) || !controller)
        return NO;
    uint64_t manager = 0;
    if (!FacetRCMsg(remote, controller, "iconManager", 0, 0, 0, 0, &manager,
                    error) || !manager)
        return NO;
    uint64_t provider = 0;
    if (FacetRCMsg(remote, manager, "listLayoutProvider", 0, 0, 0, 0,
                   &provider, error) && provider) {
        uint64_t rootLocation = RCDuoRemoteCreateString(remote,
            "SBIconLocationRoot", error);
        uint64_t layout = 0;
        if (rootLocation &&
            FacetRCMsg(remote, provider, "layoutForIconLocation:",
                       rootLocation, 0, 0, 0, &layout, error) && layout) {
            uint64_t cfg = 0;
            if (FacetRCMsg(remote, layout, "layoutConfiguration", 0, 0, 0, 0,
                           &cfg, error) && cfg) {
                (void)FacetRCMsg(remote, cfg, "setNumberOfPortraitColumns:",
                                 (uint64_t)columns, 0, 0, 0, NULL, error);
                (void)FacetRCMsg(remote, cfg, "setNumberOfPortraitRows:",
                                 (uint64_t)rows, 0, 0, 0, NULL, error);
                (void)FacetRCMsg(remote, cfg, "setNumberOfLandscapeColumns:",
                                 (uint64_t)rows, 0, 0, 0, NULL, error);
                (void)FacetRCMsg(remote, cfg, "setNumberOfLandscapeRows:",
                                 (uint64_t)columns, 0, 0, 0, NULL, error);
            }
        }
    }
    uint64_t rootFolder = 0;
    if (!FacetRCMsg(remote, manager, "rootFolderController", 0, 0, 0, 0,
                    &rootFolder, error) || !rootFolder)
        return NO;
    uint64_t newGrid = (((uint64_t)rows & 0xffffULL) << 16) |
        ((uint64_t)columns & 0xffffULL);
    uint64_t viewCount = 0;
    (void)FacetRCMsg(remote, rootFolder, "iconListViewCount", 0, 0, 0, 0,
                     &viewCount, error);
    if (viewCount > 64) viewCount = 64;
    for (uint64_t index = 0; index < viewCount; ++index) {
        uint64_t listView = 0;
        if (!FacetRCMsg(remote, rootFolder, "iconListViewAtIndex:", index, 0,
                        0, 0, &listView, error) || !listView)
            continue;
        (void)FacetRCMsg(remote, listView,
                         "setAutomaticallyAdjustsLayoutMetricsToFit:", 0, 0,
                         0, 0, NULL, error);
        uint64_t model = 0;
        if (FacetRCMsg(remote, listView, "model", 0, 0, 0, 0, &model,
                       error) && !model)
            (void)FacetRCMsg(remote, listView, "iconListModel", 0, 0, 0, 0,
                             &model, error);
        if (model)
            (void)FacetRCMsg(remote, model, "setGridSize:", newGrid, 0, 0, 0,
                             NULL, error);
    }
    uint64_t dock = 0;
    if (FacetRCMsg(remote, manager, "dockListView", 0, 0, 0, 0, &dock,
                   error) && dock) {
        (void)FacetRCMsg(remote, dock,
                         "setAutomaticallyAdjustsLayoutMetricsToFit:", 0, 0,
                         0, 0, NULL, error);
        uint64_t model = 0;
        if (FacetRCMsg(remote, dock, "model", 0, 0, 0, 0, &model, error) &&
            !model)
            (void)FacetRCMsg(remote, dock, "iconListModel", 0, 0, 0, 0,
                             &model, error);
        if (model)
            (void)FacetRCMsg(remote, model, "setGridSize:", newGrid, 0, 0, 0,
                             NULL, error);
    }
    return YES;
}

// Experimental, one-shot "home screen page flip": spins the SpringBoard icon
// view a full turn around its Y axis. There is no persistent per-swipe hook
// (that needs code injection), so this plays once per call. Floats cannot ride
// the integer-register remote call, so animation scalars are built as NSNumbers
// from strings and assigned through KVC.
// Experimental "3D home screen": gives the icon area a static perspective tilt
// so pages slide past at an angle. A real per-swipe page transition would need
// a per-frame scroll hook (injected code), which is not available; this is the
// closest no-hook visual. Perspective + rotation are set through Core
// Animation's KVC sub-keys, so no CATransform3D struct has to cross the
// integer-only remote call. Reverts on respring.
static uint64_t FacetRCHomeFolderViewLayer(RCDuoRemoteContext *remote,
                                           NSError **error) {
    // Diagnostic: on failure the error reports every hop's value so the break
    // point is visible from the RemoteCall log.
    uint64_t clsIcon = FacetRCClass(remote, "SBIconController");
    uint64_t iconController = 0, host = 0, rootFC = 0, folderView = 0;
    uint64_t respondsMgr = 0;
    if (clsIcon)
        FacetRCMsg(remote, clsIcon, "sharedInstance", 0, 0, 0, 0,
                   &iconController, error);
    if (iconController) {
        uint64_t selMgr = FacetRCSel(remote, "iconManager");
        if (selMgr &&
            FacetRCMsg(remote, iconController, "respondsToSelector:", selMgr, 0, 0,
                       0, &respondsMgr, error) && respondsMgr) {
            FacetRCMsg(remote, iconController, "iconManager", 0, 0, 0, 0, &host, error);
        }
        if (!host) host = iconController;
        FacetRCMsg(remote, host, "rootFolderController", 0, 0, 0, 0, &rootFC, error);
        if (!rootFC)
            FacetRCMsg(remote, host, "_rootFolderController", 0, 0, 0, 0, &rootFC, error);
    }
    const char *sels[] = { "folderView", "rootFolderView", "contentView", NULL };
    if (rootFC) {
        for (int i = 0; sels[i] && !folderView; i++) {
            uint64_t selName = FacetRCSel(remote, sels[i]);
            uint64_t responds = 0;
            if (selName &&
                FacetRCMsg(remote, rootFC, "respondsToSelector:", selName, 0, 0, 0,
                           &responds, error) && responds) {
                FacetRCMsg(remote, rootFC, sels[i], 0, 0, 0, 0, &folderView, error);
            }
        }
    }
    uint64_t layer = 0;
    if (folderView)
        FacetRCMsg(remote, folderView, "layer", 0, 0, 0, 0, &layer, error);
    if (!layer && error) {
        *error = FacetRCActionError([NSString stringWithFormat:
            @"home container miss: cls=%d ctrl=0x%llx mgr?=%llu host=0x%llx "
             "rootFC=0x%llx folderView=0x%llx",
            clsIcon != 0, (unsigned long long)iconController, respondsMgr,
            (unsigned long long)host, (unsigned long long)rootFC,
            (unsigned long long)folderView]);
    }
    return layer;
}

static BOOL FacetRCSetLayerKeyPathNumber(RCDuoRemoteContext *remote,
                                         uint64_t layer, const char *keyPath,
                                         const char *decimalString,
                                         NSError **error) {
    uint64_t clsNum = FacetRCClass(remote, "NSDecimalNumber");
    uint64_t str = RCDuoRemoteCreateString(remote, decimalString, error);
    uint64_t kp = RCDuoRemoteCreateString(remote, keyPath, error);
    uint64_t num = 0;
    if (!clsNum || !str || !kp ||
        !FacetRCMsg(remote, clsNum, "decimalNumberWithString:", str, 0, 0, 0,
                    &num, error) || !num)
        return NO;
    return FacetRCMsg(remote, layer, "setValue:forKeyPath:", num, kp, 0, 0,
                      NULL, error);
}

BOOL FacetRCActionPageFlip(RCDuoRemoteContext *remote, NSError **error) {
    uint64_t layer = FacetRCHomeFolderViewLayer(remote, error);
    if (!layer) {
        if (error && !*error) *error = FacetRCActionError(
            @"Could not reach the Home Screen icon container");
        return NO;
    }
    // Perspective first so the rotation reads as depth, then a gentle Y tilt.
    BOOL ok = FacetRCSetLayerKeyPathNumber(remote, layer,
                "sublayerTransform.m34", "-0.0018", error);
    ok = FacetRCSetLayerKeyPathNumber(remote, layer,
                "sublayerTransform.rotation.y", "0.32", error) && ok;
    if (!ok && error && !*error)
        *error = FacetRCActionError(@"Could not apply the 3D transform");
    return ok;
}

// Resets the Home Screen transform without a respring.
BOOL FacetRCActionPageFlipReset(RCDuoRemoteContext *remote, NSError **error) {
    uint64_t layer = FacetRCHomeFolderViewLayer(remote, error);
    if (!layer) return NO;
    BOOL ok = FacetRCSetLayerKeyPathNumber(remote, layer,
                "sublayerTransform.rotation.y", "0", error);
    ok = FacetRCSetLayerKeyPathNumber(remote, layer,
                "sublayerTransform.m34", "0", error) && ok;
    return ok;
}
