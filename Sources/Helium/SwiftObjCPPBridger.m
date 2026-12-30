//
//  SwiftObjCPPBridger.m
//  Facet · Helium
//
//  Bridges to HeliumHUDLauncher instead of upstream's standalone app helpers.
//

#import "SwiftObjCPPBridger.h"
#import "HeliumHUDLauncher.h"

BOOL IsHUDEnabledBridger(void)
{
    return HeliumIsHUDEnabled();
}

void SetHUDEnabledBridger(BOOL isEnabled)
{
    HeliumSetHUDEnabled(isEnabled);
}

void waitForNotificationBridger(void (^onFinish)(void), BOOL isEnabled)
{
    HeliumWaitForHUDNotification(onFinish ?: ^{}, isEnabled);
}
