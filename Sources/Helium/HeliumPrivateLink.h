// SPDX-License-Identifier: GPL-3.0-only
//
//  HeliumPrivateLink.h
//  Facet · Helium
//
//  Helium linked BackBoardServices / GraphicsServices / SpringBoardServices
//  directly because Theos builds against an SDK that carries the private
//  framework stubs. Facet builds against the public iPhoneOS SDK, where those
//  .tbd files do not exist, so the same C symbols are resolved at runtime with
//  dlopen()/dlsym() and exposed through the small wrappers below.
//

#ifndef HELIUM_PRIVATE_LINK_H
#define HELIUM_PRIVATE_LINK_H

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#import "helpers/private_headers/IOKit+SPI.h"

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

/// Loads the private frameworks and resolves every symbol the HUD needs.
/// Returns YES when all of them were found. Safe to call repeatedly.
BOOL HeliumLoadPrivateFrameworks(void);

/// YES when a given private symbol resolved (used by diagnostics).
BOOL HeliumHasPrivateSymbol(const char *name);

void HeliumBKSDisplayServicesStart(void);
void HeliumGSInitialize(void);
void HeliumGSEventInitialize(Boolean registerPurple);
void HeliumGSEventPushRunLoopMode(CFStringRef mode);
void HeliumUIApplicationInitialize(void);
void HeliumUIApplicationInstantiateSingleton(Class cls);

/// Registers the HID event callback used to forward touches to the HUD window.
/// Mirrors BKSHIDEventRegisterEventCallback().
void HeliumBKSHIDEventRegisterEventCallback(void (*callback)(void *target, void *refcon,
                                                            IOHIDServiceRef service,
                                                            IOHIDEventRef event));

/// SpringBoardServices shims.
mach_port_t HeliumSBSSpringBoardServerPort(void);
BOOL HeliumSBGetScreenLockStatus(mach_port_t port, BOOL *lockStatus, BOOL *passcodeEnabled);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END

#endif /* HELIUM_PRIVATE_LINK_H */
