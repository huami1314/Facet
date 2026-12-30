// SPDX-License-Identifier: GPL-3.0-only
//
//  HeliumPrivateLink.m
//  Facet · Helium
//

#import "HeliumPrefix.h"
#import "HeliumPrivateLink.h"

#import <dlfcn.h>
#import <mach/mach.h>

typedef void (*HeliumVoidFn)(void);
typedef void (*HeliumBoolFn)(Boolean);
typedef void (*HeliumCFStringFn)(CFStringRef);
typedef void (*HeliumClassFn)(Class);
typedef void *(*HeliumHIDRegisterFn)(void (*)(void *, void *, IOHIDServiceRef, IOHIDEventRef));
typedef mach_port_t (*HeliumPortFn)(void);
typedef void (*HeliumLockStatusFn)(mach_port_t, BOOL *, BOOL *);

static HeliumVoidFn gBKSDisplayServicesStart = NULL;
static HeliumVoidFn gGSInitialize = NULL;
static HeliumBoolFn gGSEventInitialize = NULL;
static HeliumCFStringFn gGSEventPushRunLoopMode = NULL;
static HeliumVoidFn gUIApplicationInitialize = NULL;
static HeliumClassFn gUIApplicationInstantiateSingleton = NULL;
static HeliumHIDRegisterFn gBKSHIDEventRegisterEventCallback = NULL;
static HeliumPortFn gSBSSpringBoardServerPort = NULL;
static HeliumLockStatusFn gSBGetScreenLockStatus = NULL;

static void *HeliumOpenFramework(const char *path)
{
    void *handle = dlopen(path, RTLD_LAZY | RTLD_GLOBAL);
    if (!handle) {
        os_log_error(OS_LOG_DEFAULT, "[Helium] dlopen failed: %{public}s (%{public}s)",
                     path, dlerror() ?: "unknown");
    }
    return handle;
}

static void *HeliumSymbol(void *handle, const char *name)
{
    // Try the plain and the underscore-prefixed spelling: dlsym expects the
    // unsuffixed C name, but a few framework builds only export the latter.
    void *symbol = handle ? dlsym(handle, name) : NULL;
    if (!symbol) {
        char underscored[256];
        snprintf(underscored, sizeof(underscored), "_%s", name);
        symbol = handle ? dlsym(handle, underscored) : NULL;
    }
    if (!symbol) {
        os_log_error(OS_LOG_DEFAULT, "[Helium] missing symbol %{public}s", name);
    }
    return symbol;
}

BOOL HeliumLoadPrivateFrameworks(void)
{
    static BOOL resolved = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *backBoard = HeliumOpenFramework(
            "/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices");
        void *graphics = HeliumOpenFramework(
            "/System/Library/PrivateFrameworks/GraphicsServices.framework/GraphicsServices");
        void *springBoard = HeliumOpenFramework(
            "/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices");
        // UIKitCore is already mapped into every app; RTLD_DEFAULT reaches it.
        void *uikit = RTLD_DEFAULT;

        gBKSDisplayServicesStart = (HeliumVoidFn)HeliumSymbol(backBoard, "BKSDisplayServicesStart");
        gBKSHIDEventRegisterEventCallback =
            (HeliumHIDRegisterFn)HeliumSymbol(backBoard, "BKSHIDEventRegisterEventCallback");
        gGSInitialize = (HeliumVoidFn)HeliumSymbol(graphics, "GSInitialize");
        gGSEventInitialize = (HeliumBoolFn)HeliumSymbol(graphics, "GSEventInitialize");
        gGSEventPushRunLoopMode = (HeliumCFStringFn)HeliumSymbol(graphics, "GSEventPushRunLoopMode");
        gUIApplicationInitialize = (HeliumVoidFn)HeliumSymbol(uikit, "UIApplicationInitialize");
        gUIApplicationInstantiateSingleton =
            (HeliumClassFn)HeliumSymbol(uikit, "UIApplicationInstantiateSingleton");
        gSBSSpringBoardServerPort = (HeliumPortFn)HeliumSymbol(springBoard, "SBSSpringBoardServerPort");
        gSBGetScreenLockStatus = (HeliumLockStatusFn)HeliumSymbol(springBoard, "SBGetScreenLockStatus");

        resolved = gBKSDisplayServicesStart && gGSInitialize && gGSEventInitialize &&
                   gGSEventPushRunLoopMode && gUIApplicationInitialize &&
                   gUIApplicationInstantiateSingleton && gBKSHIDEventRegisterEventCallback &&
                   gSBSSpringBoardServerPort && gSBGetScreenLockStatus;
    });
    return resolved;
}

BOOL HeliumHasPrivateSymbol(const char *name)
{
    // Per-symbol probe: callers may ask about symbols other than the HUD set.
    HeliumLoadPrivateFrameworks();
    return dlsym(RTLD_DEFAULT, name) != NULL;
}

void HeliumBKSDisplayServicesStart(void)
{
    HeliumLoadPrivateFrameworks();
    if (gBKSDisplayServicesStart) gBKSDisplayServicesStart();
}

void HeliumGSInitialize(void)
{
    HeliumLoadPrivateFrameworks();
    if (gGSInitialize) gGSInitialize();
}

void HeliumGSEventInitialize(Boolean registerPurple)
{
    HeliumLoadPrivateFrameworks();
    if (gGSEventInitialize) gGSEventInitialize(registerPurple);
}

void HeliumGSEventPushRunLoopMode(CFStringRef mode)
{
    HeliumLoadPrivateFrameworks();
    if (gGSEventPushRunLoopMode) gGSEventPushRunLoopMode(mode);
}

void HeliumUIApplicationInitialize(void)
{
    HeliumLoadPrivateFrameworks();
    if (gUIApplicationInitialize) gUIApplicationInitialize();
}

void HeliumUIApplicationInstantiateSingleton(Class cls)
{
    HeliumLoadPrivateFrameworks();
    if (gUIApplicationInstantiateSingleton) gUIApplicationInstantiateSingleton(cls);
}

void HeliumBKSHIDEventRegisterEventCallback(void (*callback)(void *, void *, IOHIDServiceRef, IOHIDEventRef))
{
    HeliumLoadPrivateFrameworks();
    if (gBKSHIDEventRegisterEventCallback) gBKSHIDEventRegisterEventCallback(callback);
}

mach_port_t HeliumSBSSpringBoardServerPort(void)
{
    HeliumLoadPrivateFrameworks();
    return gSBSSpringBoardServerPort ? gSBSSpringBoardServerPort() : MACH_PORT_NULL;
}

BOOL HeliumSBGetScreenLockStatus(mach_port_t port, BOOL *lockStatus, BOOL *passcodeEnabled)
{
    HeliumLoadPrivateFrameworks();
    if (!gSBGetScreenLockStatus || port == MACH_PORT_NULL) return NO;
    gSBGetScreenLockStatus(port, lockStatus, passcodeEnabled);
    return YES;
}
