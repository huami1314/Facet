// SPDX-License-Identifier: GPL-3.0-only
//
//  HeliumHUDLauncher.mm
//  Facet · Helium
//
//  Ported from Helium (leminlimez / AsakuraFuuko) `src/hud/HUDHelper.mm` and
//  `src/hud/HUDApp.mm`. The process entry point moved to Facet's `main.mm`;
//  everything below is unchanged in behaviour.
//

#import "HeliumPrefix.h"
#import "HeliumHUDLauncher.h"
#import "HeliumPrivateLink.h"

#import <notify.h>
#import <spawn.h>
#import <signal.h>
#import <unistd.h>
#import <sys/wait.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>

#import "helpers/ts/TSEventFetcher.h"
#import "helpers/private_headers/AXEventRepresentation.h"
#import "helpers/private_headers/UIApplication+Private.h"

extern "C" char **environ;

#define POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE 1
extern "C" int posix_spawnattr_set_persona_np(const posix_spawnattr_t *__restrict, uid_t, uint32_t);
extern "C" int posix_spawnattr_set_persona_uid_np(const posix_spawnattr_t *__restrict, uid_t);
extern "C" int posix_spawnattr_set_persona_gid_np(const posix_spawnattr_t *__restrict, uid_t);

#pragma mark - Current executable path

static const char *HeliumExecutablePath(void)
{
    static char *executablePath = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        uint32_t size = 0;
        _NSGetExecutablePath(NULL, &size);
        executablePath = (char *)calloc(1, size);
        _NSGetExecutablePath(executablePath, &size);
    });
    return executablePath;
}

static void HeliumConfigureRootPersona(posix_spawnattr_t *attr)
{
    posix_spawnattr_init(attr);
    posix_spawnattr_set_persona_np(attr, 99, POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE);
    posix_spawnattr_set_persona_uid_np(attr, 0);
    posix_spawnattr_set_persona_gid_np(attr, 0);
}

static int HeliumWaitForChild(pid_t pid)
{
    int status = 0;
    do {
        if (waitpid(pid, &status, 0) != -1) {
            // Keep looping until the child actually exits.
        }
    } while (!WIFEXITED(status) && !WIFSIGNALED(status));
    return status;
}

#pragma mark - APP side (was HUDHelper.mm)

BOOL HeliumIsHUDEnabled(void)
{
    const char *executablePath = HeliumExecutablePath();

    posix_spawnattr_t attr;
    HeliumConfigureRootPersona(&attr);

    pid_t taskPid = 0;
    const char *args[] = { executablePath, "-check", NULL };
    posix_spawn(&taskPid, executablePath, NULL, &attr, (char **)args, environ);
    posix_spawnattr_destroy(&attr);

    int status = HeliumWaitForChild(taskPid);
    return WEXITSTATUS(status) != 0;
}

void HeliumSetHUDEnabled(BOOL isEnabled)
{
#ifdef NOTIFY_DISMISSAL_HUD
    notify_post(NOTIFY_DISMISSAL_HUD);
#endif

    const char *executablePath = HeliumExecutablePath();

    posix_spawnattr_t attr;
    HeliumConfigureRootPersona(&attr);

    if (isEnabled) {
        posix_spawnattr_setpgroup(&attr, 0);
        posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP);

        pid_t taskPid = 0;
        const char *args[] = { executablePath, "-hud", NULL };
        posix_spawn(&taskPid, executablePath, NULL, &attr, (char **)args, environ);
        posix_spawnattr_destroy(&attr);
    } else {
        [NSThread sleepForTimeInterval:0.25];

        pid_t taskPid = 0;
        const char *args[] = { executablePath, "-exit", NULL };
        posix_spawn(&taskPid, executablePath, NULL, &attr, (char **)args, environ);
        posix_spawnattr_destroy(&attr);

        HeliumWaitForChild(taskPid);
    }
}

void HeliumWaitForHUDNotification(void (^onFinish)(void), BOOL isEnabled)
{
    if (isEnabled) {
        dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);

        int token = 0;
        notify_register_dispatch(NOTIFY_LAUNCHED_HUD, &token, dispatch_get_main_queue(), ^(int innerToken) {
            notify_cancel(innerToken);
            dispatch_semaphore_signal(semaphore);
        });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                       dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            int timedOut = dispatch_semaphore_wait(
                semaphore, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.0 * NSEC_PER_SEC)));
            dispatch_async(dispatch_get_main_queue(), ^{
                if (timedOut) {
                    os_log_error(OS_LOG_DEFAULT, "[Helium] timed out waiting for the HUD to launch");
                }
                onFinish();
            });
        });
    } else {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            onFinish();
        });
    }
}

#pragma mark - HUD side (was HUDApp.mm)

static void HeliumHUDEventCallback(void *target, void *refcon, IOHIDServiceRef service, IOHIDEventRef event)
{
    static UIApplication *app = [UIApplication sharedApplication];

    // iOS 15.1+ has a new API for handling HID events.
    if (@available(iOS 15.1, *)) {
    } else {
        [app _enqueueHIDEvent:event];
    }

    BOOL shouldUseAXEvent = YES;
    BOOL isExactly15 = NO;
    static NSOperatingSystemVersion version = [[NSProcessInfo processInfo] operatingSystemVersion];
    if (version.majorVersion == 15 && version.minorVersion == 0 && version.patchVersion == 0) {
        isExactly15 = YES;
    }
    if (@available(iOS 15.0, *)) {
        shouldUseAXEvent = !isExactly15;
    } else {
        shouldUseAXEvent = NO;
    }

    if (!shouldUseAXEvent) return;

    static Class AXEventRepresentationCls = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [[NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/AccessibilityUtilities.framework"] load];
        AXEventRepresentationCls = objc_getClass("AXEventRepresentation");
    });

    AXEventRepresentation *rep =
        [AXEventRepresentationCls representationWithHIDEvent:event hidStreamIdentifier:@"UIApplicationEvents"];

    dispatch_async(dispatch_get_main_queue(), ^{
        static UIWindow *keyWindow = nil;
        static dispatch_once_t windowOnceToken;
        dispatch_once(&windowOnceToken, ^{
            keyWindow = [[app windows] firstObject];
        });

        UIView *keyView = [keyWindow hitTest:[rep location] withEvent:nil];

        UITouchPhase phase = UITouchPhaseEnded;
        if ([rep isTouchDown])
            phase = UITouchPhaseBegan;
        else if ([rep isMove])
            phase = UITouchPhaseMoved;
        else if ([rep isCancel])
            phase = UITouchPhaseCancelled;
        else if ([rep isLift] || [rep isInRange] || [rep isInRangeLift])
            phase = UITouchPhaseEnded;

        NSInteger pointerId = [[[[rep handInfo] paths] firstObject] pathIdentity];
        if (pointerId > 0) {
            [TSEventFetcher receiveAXEventID:MIN(MAX(pointerId, 1), 98)
                          atGlobalCoordinate:[rep location]
                              withTouchPhase:phase
                                    inWindow:keyWindow
                                      onView:keyView];
        }
    });
}

static NSString *HeliumHUDPIDFilePath(void)
{
    static NSString *pidPath = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *caches = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES)
            firstObject];
        pidPath = [caches stringByAppendingPathComponent:@"hud.pid"];
    });
    return pidPath;
}

static int HeliumRunHUD(void)
{
    pid_t pid = getpid();
    NSString *pidString = [NSString stringWithFormat:@"%d", pid];
    [pidString writeToFile:HeliumHUDPIDFilePath()
                atomically:YES
                  encoding:NSUTF8StringEncoding
                     error:nil];

    if (!HeliumLoadPrivateFrameworks()) {
        os_log_error(OS_LOG_DEFAULT, "[Helium] HUD cannot start: private symbols unavailable");
        return EXIT_FAILURE;
    }

    [UIScreen initialize];
    CFRunLoopGetCurrent();

    HeliumGSInitialize();
    HeliumBKSDisplayServicesStart();
    HeliumUIApplicationInitialize();

    HeliumUIApplicationInstantiateSingleton(objc_getClass("HUDMainApplication"));
    static id<UIApplicationDelegate> appDelegate = [[objc_getClass("HUDMainApplicationDelegate") alloc] init];
    [UIApplication.sharedApplication setDelegate:appDelegate];
    [UIApplication.sharedApplication _accessibilityInit];

    [NSRunLoop currentRunLoop];
    HeliumBKSHIDEventRegisterEventCallback(HeliumHUDEventCallback);

    if (@available(iOS 15.0, *)) {
        HeliumGSEventInitialize(0);
        HeliumGSEventPushRunLoopMode(kCFRunLoopDefaultMode);
    }

    [UIApplication.sharedApplication __completeAndRunAsPlugin];

    // Re-arm the HUD after SpringBoard restarts, then get out of the way.
    static int springBoardBootToken = 0;
    notify_register_dispatch(
        "SBSpringBoardDidLaunchNotification", &springBoardBootToken,
        dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0l), ^(int token) {
            notify_cancel(token);
            HeliumSetHUDEnabled(YES);
            kill(pid, SIGKILL);
        });

    CFRunLoopRun();
    return EXIT_SUCCESS;
}

static int HeliumCheckHUD(void)
{
    NSString *pidString = [NSString stringWithContentsOfFile:HeliumHUDPIDFilePath()
                                                   encoding:NSUTF8StringEncoding
                                                      error:nil];
    if (!pidString) {
        return EXIT_SUCCESS; // No PID file, so the HUD is not running.
    }
    pid_t pid = (pid_t)[pidString intValue];
    int killed = kill(pid, 0);
    return (killed == 0 ? EXIT_FAILURE : EXIT_SUCCESS);
}

static int HeliumExitHUD(void)
{
    NSString *pidString = [NSString stringWithContentsOfFile:HeliumHUDPIDFilePath()
                                                   encoding:NSUTF8StringEncoding
                                                      error:nil];
    if (pidString) {
        pid_t pid = (pid_t)[pidString intValue];
        kill(pid, SIGKILL);
        unlink(HeliumHUDPIDFilePath().UTF8String);
    }
    return EXIT_SUCCESS;
}

BOOL HeliumRunHUDInvocationIfNeeded(int argc, char *argv[], int *exitCode)
{
    if (argc <= 1) return NO;

    if (strcmp(argv[1], "-hud") == 0) {
        int code = HeliumRunHUD();
        if (exitCode) *exitCode = code;
        return YES;
    }
    if (strcmp(argv[1], "-exit") == 0) {
        if (exitCode) *exitCode = HeliumExitHUD();
        return YES;
    }
    if (strcmp(argv[1], "-check") == 0) {
        if (exitCode) *exitCode = HeliumCheckHUD();
        return YES;
    }
    return NO;
}
