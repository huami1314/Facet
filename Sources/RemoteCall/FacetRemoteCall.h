// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^FacetRemoteLogBlock)(NSString *line);

/// True only when Terminus has an active socket carrier and resolved a
/// 42-bit RemoteCall layout for this boot.
FOUNDATION_EXPORT BOOL FacetRemoteCallAvailable(void);

/// Runs the cross-process SpringBoard getpid self-test and restores it.
FOUNDATION_EXPORT BOOL FacetRemoteCallGetPID(pid_t *remotePID,
                                             FacetRemoteLogBlock _Nullable logger,
                                             NSError **error);

/// Runs one SpringBoard action through Terminus's verified Duo RemoteCall
/// session. Supported actions: statusBarTimeFormat, hideIconLabels,
/// disableNotificationDimming, dimOnlyWithNotifications,
/// dockColumns, upsideDown, floatingDock, gridAppSwitcher, debugOverlay,
/// performanceHUD, homeScreenGrid.
FOUNDATION_EXPORT BOOL FacetRemoteCallExecute(
    NSString *action,
    NSDictionary<NSString *, id> *params,
    FacetRemoteLogBlock _Nullable logger,
    NSError **error);

NS_ASSUME_NONNULL_END
