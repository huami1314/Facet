// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>

#import "remotecall/duo_milestone.h"

NS_ASSUME_NONNULL_BEGIN

BOOL FacetRCActionStatusBarTimeFormat(RCDuoRemoteContext *remote,
                                      NSString *format,
                                      NSError **error);
BOOL FacetRCActionHideIconLabels(RCDuoRemoteContext *remote, NSError **error);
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

// Applies a slice of the SpringBoard SBFluidSwitcherAnimationSettings KVC
// values (the same mechanism as Fluidity). group: 0=open, 1=close, 2=home.
BOOL FacetRCActionAnimationSpeedBatch(
    RCDuoRemoteContext *remote, double openSpeed, double closeSpeed,
    BOOL syncHome, NSInteger group, NSUInteger start, NSUInteger end,
    unsigned * _Nullable applied, unsigned * _Nullable skipped,
    NSError **error);


NS_ASSUME_NONNULL_END
