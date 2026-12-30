//
//  SwiftObjCPPBridger.h
//  Facet · Helium
//
//  Kept under the upstream name so WidgetManager.swift needs no edits.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

BOOL IsHUDEnabledBridger(void);
void SetHUDEnabledBridger(BOOL isEnabled);
void waitForNotificationBridger(void (^onFinish)(void), BOOL isEnabled);

NS_ASSUME_NONNULL_END
