// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>

#import "remotecall/duo_milestone.h"

NS_ASSUME_NONNULL_BEGIN

BOOL FacetRCActionStatusBarTimeFormat(RCDuoRemoteContext *remote,
                                      NSString *format,
                                      BOOL liveSeconds,
                                      NSError **error);
BOOL FacetRCActionHideIconLabels(RCDuoRemoteContext *remote, NSError **error);
BOOL FacetRCActionDisableNotificationDimming(RCDuoRemoteContext *remote,
                                             NSError **error);
BOOL FacetRCActionDimOnlyWithNotifications(RCDuoRemoteContext *remote,
                                           NSError **error);
BOOL FacetRCActionDockColumns(RCDuoRemoteContext *remote, int count,
                              NSError **error);
BOOL FacetRCActionUpsideDown(RCDuoRemoteContext *remote, NSError **error);
BOOL FacetRCActionFloatingDock(RCDuoRemoteContext *remote, NSError **error);
BOOL FacetRCActionGridAppSwitcher(RCDuoRemoteContext *remote, NSError **error);
BOOL FacetRCActionDebugOverlay(RCDuoRemoteContext *remote, NSError **error);
BOOL FacetRCActionPerformanceHUD(RCDuoRemoteContext *remote, int mode,
                                 NSError **error);
BOOL FacetRCActionHomeScreenGrid(RCDuoRemoteContext *remote, int columns,
                                 int rows, NSError **error);
BOOL FacetRCActionPageFlip(RCDuoRemoteContext *remote, NSError **error);
BOOL FacetRCActionPageFlipReset(RCDuoRemoteContext *remote, NSError **error);

NS_ASSUME_NONNULL_END
