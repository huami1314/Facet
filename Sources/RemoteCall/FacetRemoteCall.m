// SPDX-License-Identifier: GPL-3.0-only
#import "FacetRemoteCall.h"
#import "FacetRemoteCallActions.h"
#import "demo_target.h"
#import "krw_private.h"
#import "remotecall/duo_milestone.h"
#import "remotecall/duo_worker_io.h"

#import <dispatch/dispatch.h>

static NSError *FacetRCError(NSInteger code, NSString *message) {
    // Localize the fixed messages through the app's Localizable.strings. A
    // dynamic or already-formatted string simply has no key and falls back to
    // itself (English), which is the desired behavior.
    NSString *localized = NSLocalizedString(message, nil);
    return [NSError errorWithDomain:@"Facet.RemoteCall" code:code
                           userInfo:@{NSLocalizedDescriptionKey: localized}];
}

static BOOL FacetRCWithWorker(krw_log_block_t logger,
                              BOOL (^body)(NSError **error),
                              NSError **error) {
    if (!krw_is_ready()) {
        if (error) *error = FacetRCError(1, @"Terminus KRW is not initialized");
        return NO;
    }
    if (!krw_uses_socket_carrier()) {
        if (error) *error = FacetRCError(2,
            @"SpringBoard RemoteCall requires the verified socket carrier");
        return NO;
    }
    if (!RCDemoCurrentLayout()) {
        NSString *layoutError = nil;
        BOOL held = krw_uses_socket_carrier() &&
            krw_socket_arm_hold_begin() == KRWStatusOK;
        BOOL resolved = RCDemoResolveTarget(&layoutError);
        if (held) (void)krw_socket_arm_hold_end();
        if (!resolved) {
            if (error) *error = FacetRCError(3,
                layoutError ?: @"RemoteCall layout resolution failed");
            return NO;
        }
    }
    if (krw_duo_worker_io_quarantined()) {
        if (error) *error = FacetRCError(4,
            @"a previous RemoteCall retained unsafe kernel state; reboot required");
        return NO;
    }
    RCDuoWorkerIOPrepareLocalToken();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        RCDuoWorkerIOServer();
    });
    RCDuoWorkerIO io = {.fd = -1};
    NSError *operationError = nil;
    BOOL connected = RCDuoWorkerIOConnect(&io, NULL, &operationError);
    BOOL attached = connected &&
        krw_duo_attach_worker_io(&io, &operationError);
    BOOL passed = NO;
    if (attached) passed = body(&operationError);
    if (attached) krw_duo_detach_worker_io();
    if (io.fd >= 0 && !krw_duo_worker_io_quarantined()) {
        RCDuoWorkerIOQuiesce(&io, NULL);
        RCDuoWorkerIOClose(&io);
    }
    if (!passed && error) {
        *error = operationError ?: FacetRCError(5, @"RemoteCall failed");
    }
    return passed;
}

FOUNDATION_EXPORT BOOL FacetRemoteCallAvailable(void) {
    return krw_is_ready() && krw_uses_socket_carrier() &&
        krw_duo_remotecall_milestone_is_supported();
}

FOUNDATION_EXPORT BOOL FacetRemoteCallGetPID(pid_t *remotePID,
                                             FacetRemoteLogBlock logger,
                                             NSError **error) {
    if (!remotePID) {
        if (error) *error = FacetRCError(6, @"missing PID output");
        return NO;
    }
    return FacetRCWithWorker(logger, ^BOOL(NSError **inner) {
        return krw_duo_getpid(remotePID, logger, inner);
    }, error);
}

// Dispatch a single RemoteCall action within an already-attached remote
// context. Shared by the single-action and batch paths.
static BOOL FacetRCDispatchOne(RCDuoRemoteContext *remote, NSString *action,
                               NSDictionary<NSString *, id> *params,
                               FacetRemoteLogBlock logger,
                               NSError **operationError) {
    (void)logger;
    if (![action isKindOfClass:NSString.class] || !action.length) {
        if (operationError) *operationError = FacetRCError(7, @"missing RemoteCall action");
        return NO;
    }
    if (![params isKindOfClass:NSDictionary.class]) params = @{};
        if ([action isEqualToString:@"statusBarTimeFormat"]) {
            NSString *format = [params[@"format"] isKindOfClass:NSString.class]
                ? params[@"format"] : @"HH:mm";
            BOOL liveSeconds = [params[@"liveSeconds"] boolValue];
            return FacetRCActionStatusBarTimeFormat(remote, format,
                                                   liveSeconds,
                                                   operationError);
        }
        if ([action isEqualToString:@"hideIconLabels"]) {
            return FacetRCActionHideIconLabels(remote, operationError);
        }
        if ([action isEqualToString:@"dockColumns"]) {
            return FacetRCActionDockColumns(
                remote, [params[@"count"] intValue], operationError);
        }
        if ([action isEqualToString:@"upsideDown"]) {
            return FacetRCActionUpsideDown(remote, operationError);
        }
        if ([action isEqualToString:@"floatingDock"]) {
            return FacetRCActionFloatingDock(remote, operationError);
        }
        if ([action isEqualToString:@"gridAppSwitcher"]) {
            return FacetRCActionGridAppSwitcher(remote, operationError);
        }
        if ([action isEqualToString:@"debugOverlay"]) {
            return FacetRCActionDebugOverlay(remote, operationError);
        }
        if ([action isEqualToString:@"performanceHUD"]) {
            return FacetRCActionPerformanceHUD(
                remote, [params[@"mode"] intValue], operationError);
        }
        if ([action isEqualToString:@"homeScreenGrid"]) {
            return FacetRCActionHomeScreenGrid(
                remote, [params[@"columns"] intValue],
                [params[@"rows"] intValue], operationError);
        }
        if ([action isEqualToString:@"pageFlip"]) {
            return FacetRCActionPageFlip(remote, operationError);
        }
        if ([action isEqualToString:@"pageFlipReset"]) {
            return FacetRCActionPageFlipReset(remote, operationError);
        }
        if ([action isEqualToString:@"iconLayout"]) {
            return FacetRCActionIconLayout(
                remote, [params[@"size"] doubleValue],
                [params[@"spacingX"] doubleValue],
                [params[@"spacingY"] doubleValue], operationError);
        }
        if ([action isEqualToString:@"hideDockBackground"]) {
            return FacetRCActionHideDockBackground(remote, operationError);
        }
        if ([action isEqualToString:@"animationSpeed"]) {
            NSString *coeff = [params[@"coefficient"] isKindOfClass:NSString.class]
                ? params[@"coefficient"] : @"1";
            return FacetRCActionAnimationSpeed(remote, coeff, operationError);
        }
        if (operationError) {
            *operationError = FacetRCError(8,
                [NSString stringWithFormat:
                    NSLocalizedString(@"unknown action %@", nil), action]);
        }
        return NO;
}

FOUNDATION_EXPORT BOOL FacetRemoteCallExecute(NSString *action,
                                              NSDictionary<NSString *, id> *params,
                                              FacetRemoteLogBlock logger,
                                              NSError **error) {
    if (![action isKindOfClass:NSString.class] || !action.length) {
        if (error) *error = FacetRCError(7, @"missing RemoteCall action");
        return NO;
    }
    if (![params isKindOfClass:NSDictionary.class]) params = @{};
    return FacetRCWithWorker(logger, ^BOOL(NSError **inner) {
        return krw_duo_perform_operation(
            ^BOOL(RCDuoRemoteContext *remote, NSError **operationError) {
                if ([action isEqualToString:@"batch"]) {
                    NSArray *items = [params[@"actions"] isKindOfClass:NSArray.class]
                        ? params[@"actions"] : @[];
                    BOOL allOK = YES;
                    for (id entry in items) {
                        if (![entry isKindOfClass:NSDictionary.class]) continue;
                        NSString *name = [entry[@"name"] isKindOfClass:NSString.class]
                            ? entry[@"name"] : nil;
                        if (!name.length) continue;
                        NSDictionary *sub = [entry[@"params"] isKindOfClass:NSDictionary.class]
                            ? entry[@"params"] : @{};
                        NSError *subError = nil;
                        BOOL ok = FacetRCDispatchOne(remote, name, sub, logger, &subError);
                        if (logger) logger([NSString stringWithFormat:@"batch %@: %@",
                            name, ok ? @"ok" : (subError.localizedDescription ?: @"failed")]);
                        if (!ok) {
                            allOK = NO;
                            if (operationError && !*operationError) *operationError = subError;
                        }
                    }
                    return allOK;
                }
                return FacetRCDispatchOne(remote, action, params, logger, operationError);
            }, logger, inner);
    }, error);
}
