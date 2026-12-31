// SPDX-License-Identifier: GPL-3.0-only
#import "FacetRemoteCallActions.h"

#import <dlfcn.h>
#import <math.h>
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
    if (!selIsProxy) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard isProxy selector was unavailable");
        return NO;
    }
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
    if (!selGet) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard allowsLabelArea selector was unavailable");
        return NO;
    }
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
    if (!selNoOp) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard self selector was unavailable");
        return NO;
    }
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
    if (!selSet) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard setAllowsLabelArea: selector was unavailable");
        return NO;
    }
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

static void FacetRCResetDockSpacing(RCDuoRemoteContext *remote,
                                    uint64_t manager, uint64_t dock);
static uint64_t FacetRCStockConfig(RCDuoRemoteContext *remote, uint64_t cfg,
                                   NSError **error);

BOOL FacetRCActionDockColumns(RCDuoRemoteContext *remote, int count,
                              NSError **error) {
    if (count < 1) count = 1;
    if (count > 30) count = 30;   // SpringBoard asserts columnCount in [1,30].
    uint64_t cls = FacetRCClass(remote, "SBIconController");
    uint64_t ctrl = 0;
    if (!cls || !FacetRCMsg(remote, cls, "sharedInstance", 0, 0, 0, 0,
                            &ctrl, error) || !ctrl)
        return NO;
    uint64_t manager = 0;
    if (!FacetRCMsg(remote, ctrl, "iconManager", 0, 0, 0, 0, &manager, error) ||
        !manager)
        return NO;

    // Update the dock's own layout configuration columns.
    uint64_t provider = 0;
    if (FacetRCMsg(remote, manager, "listLayoutProvider", 0, 0, 0, 0,
                   &provider, error) && provider) {
        uint64_t dockLocation = RCDuoRemoteCreateString(remote,
            "SBIconLocationDock", error);
        uint64_t layout = 0;
        if (dockLocation &&
            FacetRCMsg(remote, provider, "layoutForIconLocation:",
                       dockLocation, 0, 0, 0, &layout, error) && layout) {
            uint64_t cfg = 0;
            if (FacetRCMsg(remote, layout, "layoutConfiguration", 0, 0, 0, 0,
                           &cfg, error) && cfg) {
                (void)FacetRCStockConfig(remote, cfg, NULL);
                (void)FacetRCMsg(remote, cfg, "setNumberOfPortraitColumns:",
                                 (uint64_t)count, 0, 0, 0, NULL, error);
                (void)FacetRCMsg(remote, cfg, "setNumberOfLandscapeColumns:",
                                 (uint64_t)count, 0, 0, 0, NULL, error);
            }
        }
    }

    uint64_t dock = 0;
    if (!FacetRCMsg(remote, manager, "dockListView", 0, 0, 0, 0, &dock,
                    error) || !dock) {
        if (error && !*error) *error = FacetRCActionError(
            @"SpringBoard dockListView was unavailable");
        return NO;
    }
    // iOS 26/27 lays icons out with SBIconListFlowExtendedLayout, which derives
    // each cell's size from the column count only when it is allowed to adjust
    // its metrics to fit. Leaving this OFF keeps the old (4-column) cell size,
    // so a new column count packs same-size icons on top of each other — the
    // "icons all bunch up / overlap" bug. Turn it ON so the layout recomputes
    // the icon size for the new column count. (Verified on a live iOS 27.2
    // SpringBoard via frida: OFF overlaps, ON reflows cleanly.)
    (void)FacetRCMsg(remote, dock,
                     "setAutomaticallyAdjustsLayoutMetricsToFit:", 1, 0, 0, 0,
                     NULL, error);
    uint64_t model = 0;
    if (FacetRCMsg(remote, dock, "model", 0, 0, 0, 0, &model, error) &&
        !model)
        (void)FacetRCMsg(remote, dock, "iconListModel", 0, 0, 0, 0, &model,
                         error);
    if (model) {
        uint64_t oldGrid = 0;
        (void)FacetRCMsg(remote, model, "gridSize", 0, 0, 0, 0, &oldGrid,
                         error);
        // SBHIconGridSize = { unsigned short columns; unsigned short rows; }
        // Keep the dock's existing row count, overwrite only the columns.
        uint64_t newGrid = (oldGrid & 0xffff0000ULL) |
            ((uint64_t)count & 0xffffULL);
        (void)FacetRCMsg(remote, model, "setGridSize:", newGrid, 0, 0, 0,
                         NULL, error);
    }
    FacetRCResetDockSpacing(remote, manager, dock);
    // Force the icon manager to recompute every list's metrics and re-place
    // icons. animationType 0 = none, forceRelayout 1 = YES (both integer args,
    // so the RemoteCall FP-free ABI handles them directly).
    (void)FacetRCMsg(remote, manager, "layoutIconListsWithAnimationType:forceRelayout:",
                     0, 1, 0, 0, NULL, error);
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
    if (!selAllowed || !selOrientations || !selOrientationMode ||
        !selSupportedOrientations || !selReturn6) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard orientation selectors were unavailable");
        return NO;
    }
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
    if (!selSupported || !selUtilities || !selReturn1) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard Floating Dock selectors were unavailable");
        return NO;
    }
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
        if (selDockListView &&
            FacetRCMsg(remote, rootFolder, "respondsToSelector:",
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
    if (!selStyle || !selDockUpdate) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard switcher selectors were unavailable");
        return NO;
    }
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
    if (!selInit) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard init selector was unavailable");
        return NO;
    }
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
    if (!selOverlay || !selSetScene) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard debug overlay selectors were unavailable");
        return NO;
    }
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
    if (!selActivate) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard debug gesture selector was unavailable");
        return NO;
    }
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
    if (!selAdd) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard addGestureRecognizer: selector was unavailable");
        return NO;
    }
    if (!FacetRCMsg(remote, statusBar,
                    "performSelectorOnMainThread:withObject:waitUntilDone:",
                    selAdd, gesture, 1, 0, NULL, error))
        return NO;
    return YES;
}

BOOL FacetRCActionPerformanceHUD(RCDuoRemoteContext *remote, int mode,
                                 NSError **error) {
    const uint64_t hudFlag = 0x10000000ULL;
    if (mode > 16) mode = 16;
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
    if (columns > 30) columns = 30;   // SpringBoard's layout ranges, same as dock columns
    if (rows > 30) rows = 30;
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
        // SpringBoard may move a page that holds widgets to its own layout, so
        // both Home Screen layouts need the new grid.
        const char *locations[] = {"SBIconLocationRoot",
                                   "SBIconLocationRootWithWidgets"};
        for (int i = 0; i < 2; ++i) {
            uint64_t location = RCDuoRemoteCreateString(remote, locations[i],
                                                        error);
            uint64_t layout = 0, cfg = 0;
            if (!location ||
                !FacetRCMsg(remote, provider, "layoutForIconLocation:",
                            location, 0, 0, 0, &layout, error) || !layout ||
                !FacetRCMsg(remote, layout, "layoutConfiguration", 0, 0, 0, 0,
                            &cfg, error) || !cfg)
                continue;
            (void)FacetRCStockConfig(remote, cfg, NULL);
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
        // ON (1), not OFF: let SBIconListFlowExtendedLayout recompute each cell's
        // size for the new column count. OFF keeps the old icon size, so the new
        // columns overlap — the "home icons all bunch up" bug. Verified on a live
        // iOS 27.2 SpringBoard (frida): OFF overlaps, ON reflows into a clean grid.
        (void)FacetRCMsg(remote, listView,
                         "setAutomaticallyAdjustsLayoutMetricsToFit:", 1, 0,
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
    // Recompute metrics and re-place icons across every list for the new grid.
    // Both args are integers (0 = no animation, 1 = force), so the integer-only
    // RemoteCall ABI passes them directly.
    (void)FacetRCMsg(remote, manager,
                     "layoutIconListsWithAnimationType:forceRelayout:",
                     0, 1, 0, 0, NULL, error);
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

// Sets the Home Screen layer's CAMediaTiming `speed` (a time multiplier): >1
// speeds up, <1 slows down SpringBoard's home-screen animations. Memory-only;
// reverts after a respring. The coefficient is passed as a decimal STRING so it
// goes through the integer-register NSDecimalNumber path (RemoteCall has no
// floating-point argument support).
BOOL FacetRCActionAnimationSpeed(RCDuoRemoteContext *remote,
                                 NSString *coefficient, NSError **error) {
    uint64_t layer = FacetRCHomeFolderViewLayer(remote, error);
    if (!layer) return NO;
    // The coefficient arrives as a decimal string. Parse, bound and re-format
    // it here so KVC can never receive NaN / a negative / an absurd multiplier.
    double value = coefficient.length ? coefficient.doubleValue : 1.0;
    if (!isfinite(value)) value = 1.0;
    if (value < 0.05) value = 0.05;
    if (value > 20.0) value = 20.0;
    char coeff[32];
    snprintf(coeff, sizeof(coeff), "%.4f", value);
    BOOL ok = FacetRCSetLayerKeyPathNumber(remote, layer, "speed", coeff, error);
    if (!ok && error && !*error)
        *error = FacetRCActionError(@"Could not set the animation speed");
    return ok;
}

// MARK: - Icon size, icon spacing, dock background

// Copy `count` doubles between this process and a zeroed-or-known remote
// buffer using integer-only calls. OSAtomicAdd64 returns the new value in x0,
// so adding 0 reads a slot and adding (new - old) writes one, bit for bit.
static BOOL FacetRCReadDoubles(RCDuoRemoteContext *remote, uint64_t buffer,
                               double *values, NSUInteger count,
                               NSError **error) {
    for (NSUInteger i = 0; i < count; ++i) {
        uint64_t bits = 0;
        if (!FacetRCCall(remote, "OSAtomicAdd64",
                         (uint64_t[]){0, buffer + i * 8}, 2, &bits, error))
            return NO;
        memcpy(&values[i], &bits, sizeof(bits));
    }
    return YES;
}

static BOOL FacetRCWriteDoubles(RCDuoRemoteContext *remote, uint64_t buffer,
                                const double *values, NSUInteger count,
                                NSError **error) {
    for (NSUInteger i = 0; i < count; ++i) {
        uint64_t old = 0, bits = 0, written = 0;
        memcpy(&bits, &values[i], sizeof(bits));
        if (!FacetRCCall(remote, "OSAtomicAdd64",
                         (uint64_t[]){0, buffer + i * 8}, 2, &old, error) ||
            !FacetRCCall(remote, "OSAtomicAdd64",
                         (uint64_t[]){bits - old, buffer + i * 8}, 2,
                         &written, error))
            return NO;
        if (written != bits) {
            if (error) *error = FacetRCActionError(
                @"SpringBoard layout value did not verify");
            return NO;
        }
    }
    return YES;
}

// Reads a property made of doubles (a scalar or a struct) through KVC.
static BOOL FacetRCGetDoubles(RCDuoRemoteContext *remote, uint64_t object,
                              const char *key, uint64_t buffer, double *values,
                              NSUInteger count, NSError **error) {
    uint64_t boxed = 0;
    uint64_t name = RCDuoRemoteCreateString(remote, key, error);
    return name &&
        FacetRCMsg(remote, object, "valueForKey:", name, 0, 0, 0, &boxed,
                   error) && FacetRCRequire(boxed, key, error) &&
        FacetRCMsg(remote, boxed, "getValue:size:", buffer, count * 8, 0, 0,
                   NULL, error) &&
        FacetRCReadDoubles(remote, buffer, values, count, error);
}

// Returns an untouched copy of a layout configuration, taken the first time
// Facet sees it and kept on the object. Every apply starts from this copy, so
// repeated applies never compound. Call before changing the configuration.
static uint64_t FacetRCStockConfig(RCDuoRemoteContext *remote, uint64_t cfg,
                                   NSError **error) {
    uint64_t key = FacetRCSel(remote, "setNumberOfPortraitColumns:");
    uint64_t stock = 0;
    if (!FacetRCCall(remote, "objc_getAssociatedObject",
                     (uint64_t[]){cfg, key}, 2, &stock, error))
        return 0;
    if (stock) return stock;
    // OBJC_ASSOCIATION_RETAIN_NONATOMIC == 1
    if (!FacetRCMsg(remote, cfg, "copy", 0, 0, 0, 0, &stock, error) ||
        !FacetRCRequire(stock, "a layout copy", error) ||
        !FacetRCCall(remote, "objc_setAssociatedObject",
                     (uint64_t[]){cfg, key, stock, 1}, 4, NULL, error))
        return 0;
    (void)FacetRCMsg(remote, stock, "release", 0, 0, 0, 0, NULL, NULL);
    return stock;
}

static BOOL FacetRCSetDoubles(RCDuoRemoteContext *remote, uint64_t object,
                              const char *key, uint64_t buffer,
                              const double *values, NSUInteger count,
                              NSError **error) {
    uint64_t name = RCDuoRemoteCreateString(remote, key, error);
    uint64_t current = 0, type = 0, boxed = 0;
    uint64_t valueClass = FacetRCClass(remote, "NSValue");
    return name && valueClass &&
        FacetRCMsg(remote, object, "valueForKey:", name, 0, 0, 0, &current,
                   error) && FacetRCRequire(current, key, error) &&
        FacetRCMsg(remote, current, "objCType", 0, 0, 0, 0, &type, error) &&
        FacetRCRequire(type, "layout value type", error) &&
        FacetRCWriteDoubles(remote, buffer, values, count, error) &&
        FacetRCMsg(remote, valueClass, "valueWithBytes:objCType:", buffer,
                   type, 0, 0, &boxed, error) &&
        FacetRCRequire(boxed, "layout value", error) &&
        FacetRCMsg(remote, object, "setValue:forKey:", boxed, name, 0, 0,
                   NULL, error);
}

// Drops a list's icon views so they are rebuilt at the new size; existing
// views keep their old bounds and would sit off-centre.
static void FacetRCRebuildIconList(RCDuoRemoteContext *remote, uint64_t list) {
    (void)FacetRCMsg(remote, list, "removeAllIconViews", 0, 0, 0, 0, NULL,
                     NULL);
    (void)FacetRCMsg(remote, list, "setNeedsLayout", 0, 0, 0, 0, NULL, NULL);
}

// When dock icons get tight, SpringBoard pins an explicit horizontal gap on the
// dock list and never clears it, so later layouts stay bunched up. Put the gap
// back to "unset" (what an untouched Home Screen page reports) and let the dock
// lay itself out again. Best effort: a failure only keeps the old gap.
static void FacetRCResetDockSpacing(RCDuoRemoteContext *remote,
                                    uint64_t manager, uint64_t dock) {
    uint64_t rootFolder = 0, page = 0;
    if (!dock ||
        !FacetRCMsg(remote, manager, "rootFolderController", 0, 0, 0, 0,
                    &rootFolder, NULL) || !rootFolder ||
        !FacetRCMsg(remote, rootFolder, "iconListViewAtIndex:", 0, 0, 0, 0,
                    &page, NULL) || !page)
        return;
    uint64_t buffer = RCDuoRemoteAllocBuffer(remote, 2 * sizeof(double), NULL);
    if (!buffer) return;
    double unset[2] = {0}, gap[2] = {0};
    if (FacetRCGetDoubles(remote, page, "iconSpacing", buffer, unset, 2,
                          NULL) &&
        FacetRCGetDoubles(remote, dock, "iconSpacing", buffer, gap, 2,
                          NULL) &&
        unset[0] < 0 && gap[0] != unset[0]) {
        gap[0] = unset[0];
        (void)FacetRCSetDoubles(remote, dock, "iconSpacing", buffer, gap, 2,
                                NULL);
    }
    (void)FacetRCCall(remote, "free", (uint64_t[]){buffer}, 1, NULL, NULL);
    uint64_t view = dock;
    for (int i = 0; i < 2; ++i) {
        if (!FacetRCMsg(remote, view, "superview", 0, 0, 0, 0, &view, NULL) ||
            !view)
            break;
        (void)FacetRCMsg(remote, view, "setNeedsLayout", 0, 0, 0, 0, NULL,
                         NULL);
    }
}

static double FacetRCClamp(double value, double low, double high) {
    if (!isfinite(value)) return 1.0;
    return value < low ? low : (value > high ? high : value);
}

typedef struct {
    double icon[4];     // width, height, screen scale, corner radius
    double insets[4];   // top, left, bottom, right
    double pitch[2];    // centre-to-centre distance: columns, rows
    double widgets;     // widget scale that keeps neighbours apart
} FacetRCIconPlan;

typedef struct {
    double icon[4], insets[4], list[2];
    double columns, rows;            // current grid
    double stockColumns, stockRows;  // grid the widget sizes were made for
} FacetRCIconStock;

static const double kIconGap = 4;        // least space between two icons
static const double kLabelRoom = 16;     // icon name under each row
static const double kScreenEdge = 4;
static const double kBottomSlack = 20;   // free space above the search button
static const double kTopSlack = 12;      // free space below the status bar

// Largest icon size, as a multiple of stock, that fits the grid.
static double FacetRCMaxIconSize(const FacetRCIconStock *s, BOOL isDock) {
    double limit = 10;
    if (s->columns > 0)
        limit = MIN(limit, (s->list[0] - 2 * kScreenEdge -
                            (s->columns - 1) * kIconGap) /
                               s->columns / s->icon[0]);
    if (!isDock && s->rows > 1) {
        double room = s->list[1] - s->insets[0] - s->insets[2] -
            s->icon[1] / 2 + kBottomSlack + kTopSlack -
            (s->rows - 1) * kLabelRoom;
        limit = MIN(limit, room / (s->rows - 0.5) / s->icon[1]);
    }
    return limit;
}

static FacetRCIconPlan FacetRCPlanIcons(const FacetRCIconStock *s, BOOL isDock,
                                        double size, double spacingX,
                                        double spacingY) {
    FacetRCIconPlan plan = {
        .icon = {s->icon[0] * size, s->icon[1] * size, s->icon[2],
                 s->icon[3] * size},
        .insets = {s->insets[0], s->insets[1], s->insets[2], s->insets[3]},
        .widgets = 1,
    };
    double width = plan.icon[0], height = plan.icon[1];
    double freeX = s->list[0] - s->insets[1] - s->insets[3] - s->icon[0];
    double freeY = s->list[1] - s->insets[0] - s->insets[2] - s->icon[1];
    if (s->columns > 1) {
        double gaps = s->columns - 1;
        double centre = (s->list[0] + s->insets[1] - s->insets[3]) / 2;
        double room =
            2 * (MIN(centre, s->list[0] - centre) - kScreenEdge) - width;
        double pitch = MAX(freeX / gaps * spacingX, width + kIconGap);
        pitch = MIN(pitch, room / gaps);
        double content = pitch * gaps + width;
        plan.insets[1] = centre - content / 2;
        plan.insets[3] = s->list[0] - centre - content / 2;
        if (s->stockColumns > 1)
            plan.widgets = MIN(plan.widgets,
                               pitch / (freeX / (s->stockColumns - 1)));
    }
    // The dock is one row that SpringBoard centres by itself.
    if (!isDock && s->rows > 1) {
        double gaps = s->rows - 1;
        double top = s->insets[0] + (s->icon[1] - height) / 2;
        double room = s->list[1] - top - s->insets[2] + kBottomSlack - height;
        double pitch = MAX(freeY / gaps * spacingY, height + kIconGap);
        double lift = MIN(MAX(pitch * gaps - room, 0), kTopSlack);
        top -= lift;
        pitch = MIN(pitch, (room + lift) / gaps);
        plan.insets[0] = top;
        plan.insets[2] = s->list[1] - top - pitch * gaps - height;
        if (s->stockRows > 1)
            plan.widgets = MIN(plan.widgets,
                               pitch / (freeY / (s->stockRows - 1)));
    }
    return plan;
}

// Applies one page-wide content scale. SpringBoard may round it, so the value
// it really uses is read back into `actual`.
static BOOL FacetRCScalePages(RCDuoRemoteContext *remote, uint64_t manager,
                              const uint64_t *pages, NSUInteger count,
                              double scale, uint64_t buffer, double *actual,
                              NSError **error) {
    uint64_t numberClass = FacetRCClass(remote, "NSDecimalNumber");
    uint64_t text = RCDuoRemoteCreateString(remote,
        [NSString stringWithFormat:@"%.3f", scale].UTF8String, error);
    uint64_t key = RCDuoRemoteCreateString(remote, "iconContentScale", error);
    uint64_t number = 0, metrics = 0;
    if (!count || !numberClass || !text || !key ||
        !FacetRCMsg(remote, numberClass, "decimalNumberWithString:", text, 0,
                    0, 0, &number, error) ||
        !FacetRCRequire(number, "a scale value", error))
        return NO;
    for (NSUInteger i = 0; i < count; ++i) {
        // Without this SpringBoard ignores the content scale.
        if (!FacetRCMsg(remote, pages[i],
                        "setAutomaticallyAdjustsLayoutMetricsToFit:", 1, 0, 0,
                        0, NULL, error) ||
            !FacetRCMsg(remote, pages[i], "setValue:forKey:", number, key, 0,
                        0, NULL, error))
            return NO;
    }
    return FacetRCMsg(remote, manager,
                      "layoutIconListsWithAnimationType:forceRelayout:", 0, 1,
                      0, 0, NULL, error) &&
        FacetRCMsg(remote, pages[0], "layoutMetrics", 0, 0, 0, 0, &metrics,
                   error) &&
        FacetRCRequire(metrics, "page metrics", error) &&
        FacetRCGetDoubles(remote, metrics, "iconContentScale", buffer, actual,
                          1, error);
}

// `size` scales app icons. `spacingX` and `spacingY` scale the stock
// centre-to-centre distance between neighbouring columns and rows, so size and
// spacing are independent. All three are multipliers; 1/1/1 is the stock
// layout. Values that would make icons collide, leave the screen, or run into
// the search button are limited to what fits.
//
// SpringBoard derives the gaps from the list's insets, so spacing is applied
// by moving the insets. -[SBIconListView setIconSpacing:] only affects rows.
//
// Widgets shrink with tighter spacing. Changing a widget's own size does not
// resize its content, but the page's content scale does; it applies to every
// icon on the page, so app icons are enlarged by the inverse to compensate.
BOOL FacetRCActionIconLayout(RCDuoRemoteContext *remote, double size,
                             double spacingX, double spacingY,
                             NSError **error) {
    size = FacetRCClamp(size, 0.4, 1.5);
    spacingX = FacetRCClamp(spacingX, 0.5, 1.5);
    spacingY = FacetRCClamp(spacingY, 0.5, 1.5);

    uint64_t cls = FacetRCClass(remote, "SBIconController");
    uint64_t controller = 0, manager = 0, provider = 0, rootFolder = 0;
    if (!FacetRCRequire(cls, "SBIconController", error) ||
        !FacetRCMsg(remote, cls, "sharedInstance", 0, 0, 0, 0, &controller,
                    error) ||
        !FacetRCRequire(controller, "the icon controller", error) ||
        !FacetRCMsg(remote, controller, "iconManager", 0, 0, 0, 0, &manager,
                    error) ||
        !FacetRCRequire(manager, "the icon manager", error) ||
        !FacetRCMsg(remote, manager, "listLayoutProvider", 0, 0, 0, 0,
                    &provider, error) ||
        !FacetRCRequire(provider, "the icon layout provider", error) ||
        !FacetRCMsg(remote, manager, "rootFolderController", 0, 0, 0, 0,
                    &rootFolder, error) ||
        !FacetRCRequire(rootFolder, "the root folder", error))
        return NO;

    uint64_t buffer = RCDuoRemoteAllocBuffer(remote, 4 * sizeof(double),
                                             error);
    if (!FacetRCRequire(buffer, "a layout buffer", error)) return NO;

    // SpringBoard may move a page that holds widgets to its own layout. The
    // dock comes last so it follows the icon size the pages settled on.
    enum { kPageLayouts = 2, kLayouts = 3 };
    const char *locations[kLayouts] = {
        "SBIconLocationRoot", "SBIconLocationRootWithWidgets",
        "SBIconLocationDock"};
    uint64_t configs[kLayouts] = {0};
    FacetRCIconStock stock[kLayouts] = {0};
    FacetRCIconPlan plans[kLayouts] = {0};
    BOOL ok = YES;
    for (int i = 0; ok && i < kLayouts; ++i) {
        FacetRCIconStock *s = &stock[i];
        uint64_t location = RCDuoRemoteCreateString(remote, locations[i],
                                                    error);
        uint64_t layout = 0, original = 0, grid[4] = {0};
        ok = location &&
            FacetRCMsg(remote, provider, "layoutForIconLocation:", location, 0,
                       0, 0, &layout, error) &&
            FacetRCRequire(layout, locations[i], error) &&
            FacetRCMsg(remote, layout, "layoutConfiguration", 0, 0, 0, 0,
                       &configs[i], error) &&
            FacetRCRequire(configs[i], "an icon layout configuration",
                           error) &&
            (original = FacetRCStockConfig(remote, configs[i], error)) &&
            FacetRCMsg(remote, configs[i], "numberOfPortraitColumns", 0, 0, 0,
                       0, &grid[0], error) &&
            FacetRCMsg(remote, configs[i], "numberOfPortraitRows", 0, 0, 0, 0,
                       &grid[1], error) &&
            FacetRCMsg(remote, original, "numberOfPortraitColumns", 0, 0, 0, 0,
                       &grid[2], error) &&
            FacetRCMsg(remote, original, "numberOfPortraitRows", 0, 0, 0, 0,
                       &grid[3], error) &&
            FacetRCGetDoubles(remote, original, "iconImageInfo", buffer,
                              s->icon, 4, error) &&
            FacetRCGetDoubles(remote, original, "portraitLayoutInsets", buffer,
                              s->insets, 4, error) &&
            FacetRCGetDoubles(remote, original,
                              "portraitListSizeForIconSpacingCalculation",
                              buffer, s->list, 2, error);
        if (!ok) break;
        BOOL metricsFinite = YES;
        for (int k = 0; k < 4; ++k)
            metricsFinite = metricsFinite && isfinite(s->icon[k]) &&
                isfinite(s->insets[k]);
        metricsFinite = metricsFinite && isfinite(s->list[0]) &&
            isfinite(s->list[1]);
        if (!metricsFinite || s->icon[0] < 1 || s->icon[1] < 1 ||
            s->list[0] < 1 || s->list[1] < 1 || !grid[0] || grid[0] > 30 ||
            !grid[1] || grid[1] > 30) {
            if (error) *error = FacetRCActionError(
                @"This iOS version lays the Home Screen out differently");
            ok = NO;
            break;
        }
        s->columns = (double)grid[0];
        s->rows = (double)grid[1];
        s->stockColumns = (double)grid[2];
        s->stockRows = (double)grid[3];
        double maxSize = FacetRCMaxIconSize(s, i >= kPageLayouts);
        if (!isfinite(maxSize) || maxSize < 0.4) {
            if (error) *error = FacetRCActionError(
                @"This iOS version lays the Home Screen out differently");
            ok = NO;
            break;
        }
        size = MIN(size, maxSize);
    }
    for (int i = 0; ok && i < kLayouts; ++i) {
        plans[i] = FacetRCPlanIcons(&stock[i], i >= kPageLayouts, size,
                                    spacingX, spacingY);
        ok = FacetRCSetDoubles(remote, configs[i], "iconImageInfo", buffer,
                               plans[i].icon, 4, error) &&
            FacetRCSetDoubles(remote, configs[i], "portraitLayoutInsets",
                              buffer, plans[i].insets, 4, error);
    }

    uint64_t pages[64] = {0}, viewCount = 0;
    NSUInteger pageCount = 0;
    (void)FacetRCMsg(remote, rootFolder, "iconListViewCount", 0, 0, 0, 0,
                     &viewCount, NULL);
    for (uint64_t index = 0; index < MIN(viewCount, 64ULL); ++index) {
        uint64_t page = 0;
        if (FacetRCMsg(remote, rootFolder, "iconListViewAtIndex:", index, 0, 0,
                       0, &page, NULL) && page)
            pages[pageCount++] = page;
    }
    if (ok && pageCount) {
        double widgets = MIN(plans[0].widgets, plans[1].widgets);
        double actual = 1;
        // Below 1, SpringBoard takes one 0.05 step off the requested scale.
        double request = widgets < 0.995 ? MIN(widgets + 0.05, 0.99) : 1;
        ok = FacetRCScalePages(remote, manager, pages, pageCount, request,
                               buffer, &actual, error);
        if (ok && !(actual > 0.1 && actual <= 1.5)) {
            if (error) *error = FacetRCActionError(
                @"SpringBoard reported an unexpected page scale");
            ok = NO;
        }
        for (int i = 0; ok && actual != 1 && i < kPageLayouts; ++i) {
            double icon[4] = {plans[i].icon[0] / actual,
                              plans[i].icon[1] / actual, plans[i].icon[2],
                              plans[i].icon[3] / actual};
            ok = FacetRCSetDoubles(remote, configs[i], "iconImageInfo", buffer,
                                   icon, 4, error);
        }
        // Five or more columns may still end up a few percent smaller than
        // asked: SpringBoard keeps its own minimum fit for crowded rows.
    }
    (void)FacetRCCall(remote, "free", (uint64_t[]){buffer}, 1, NULL, NULL);

    // Rebuild even after a partial failure so views match the configuration.
    for (NSUInteger i = 0; i < pageCount; ++i)
        FacetRCRebuildIconList(remote, pages[i]);
    uint64_t dock = 0;
    if (FacetRCMsg(remote, manager, "dockListView", 0, 0, 0, 0, &dock, NULL) &&
        dock) {
        FacetRCResetDockSpacing(remote, manager, dock);
        FacetRCRebuildIconList(remote, dock);
    }
    NSError *layoutError = nil;
    BOOL laidOut = FacetRCMsg(remote, manager,
        "layoutIconListsWithAnimationType:forceRelayout:", 0, 1, 0, 0, NULL,
        &layoutError);
    if (ok && !laidOut && error) *error = layoutError;
    return ok && laidOut;
}

// Removes the dock's glass. On iOS 27 the dock's background view also contains
// the dock icons, so hiding it would hide them too; strip only the glass.
// SpringBoard draws it again from two places: -_applyGlass, and
// -_updateBackgroundUserInterfaceStyle whenever the dock turns light or dark
// (Dark Mode, or a dark wallpaper). Both become no-ops first. Reverts on
// respring.
BOOL FacetRCActionHideDockBackground(RCDuoRemoteContext *remote,
                                     NSError **error) {
    uint64_t dockClass = FacetRCClass(remote, "SBDockView");
    uint64_t objectClass = FacetRCClass(remote, "NSObject");
    uint64_t cls = FacetRCClass(remote, "SBIconController");
    uint64_t controller = 0, manager = 0, rootFolder = 0, folderView = 0;
    uint64_t dockView = 0, background = 0;
    if (!FacetRCRequire(dockClass, "SBDockView", error) ||
        !FacetRCRequire(objectClass, "NSObject", error) ||
        !FacetRCRequire(cls, "SBIconController", error) ||
        !FacetRCMsg(remote, cls, "sharedInstance", 0, 0, 0, 0, &controller,
                    error) ||
        !FacetRCRequire(controller, "the icon controller", error) ||
        !FacetRCMsg(remote, controller, "iconManager", 0, 0, 0, 0, &manager,
                    error) ||
        !FacetRCRequire(manager, "the icon manager", error) ||
        !FacetRCMsg(remote, manager, "rootFolderController", 0, 0, 0, 0,
                    &rootFolder, error) ||
        !FacetRCRequire(rootFolder, "the root folder", error) ||
        !FacetRCMsg(remote, rootFolder, "folderView", 0, 0, 0, 0, &folderView,
                    error) ||
        !FacetRCRequire(folderView, "the Home Screen view", error) ||
        !FacetRCMsg(remote, folderView, "dockView", 0, 0, 0, 0, &dockView,
                    error) ||
        !FacetRCRequire(dockView, "the dock", error) ||
        !FacetRCMsg(remote, dockView, "backgroundView", 0, 0, 0, 0,
                    &background, error) ||
        !FacetRCRequire(background, "the dock background", error))
        return NO;

    uint64_t removeGlass = FacetRCSel(remote, "sbh_removeGlass");
    uint64_t selApplyGlass = FacetRCSel(remote, "_applyGlass");
    uint64_t selResty = FacetRCSel(remote,
                                   "_updateBackgroundUserInterfaceStyle");
    uint64_t selSelf = FacetRCSel(remote, "self");
    if (!removeGlass || !selApplyGlass || !selResty || !selSelf) {
        if (error) *error = FacetRCActionError(
            @"SpringBoard dock background selectors were unavailable");
        return NO;
    }
    uint64_t responds = 0;
    if (!FacetRCMsg(remote, background, "respondsToSelector:", removeGlass, 0,
                    0, 0, &responds, error))
        return NO;
    uint64_t apply = 0, restyle = 0, noop = 0, noopIMP = 0;
    if (!FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){dockClass, selApplyGlass},
                     2, &apply, error) ||
        !FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){dockClass, selResty},
                     2, &restyle, error) ||
        !FacetRCCall(remote, "class_getInstanceMethod",
                     (uint64_t[]){objectClass, selSelf}, 2,
                     &noop, error))
        return NO;
    if (!(responds & 0xff) || !apply || !noop) {
        if (error) *error = FacetRCActionError(
            @"This iOS version draws the dock background differently");
        return NO;
    }
    return FacetRCCall(remote, "method_getImplementation",
                       (uint64_t[]){noop}, 1, &noopIMP, error) &&
        FacetRCRequire(noopIMP, "a no-op method", error) &&
        FacetRCCall(remote, "method_setImplementation",
                    (uint64_t[]){apply, noopIMP}, 2, NULL, error) &&
        (!restyle ||
         FacetRCCall(remote, "method_setImplementation",
                     (uint64_t[]){restyle, noopIMP}, 2, NULL, error)) &&
        FacetRCMsg(remote, background, "sbh_removeGlass", 0, 0, 0, 0, NULL,
                   error) &&
        // With Liquid Glass turned off for the dock it is a plain fill.
        FacetRCMsg(remote, background, "setBackgroundColor:", 0, 0, 0, 0, NULL,
                   error);
}
