// SPDX-License-Identifier: GPL-3.0-only
//
//  HeliumHUDLauncher.h
//  Facet · Helium
//
//  Replaces Helium's HUDHelper (APP side) and the `-hud`/`-check`/`-exit`
//  branches of Helium's main() (HUD side). Facet keeps a single executable, so
//  the HUD is the same Facet binary spawned with `-hud`, exactly like upstream.
//

#ifndef HELIUM_HUD_LAUNCHER_H
#define HELIUM_HUD_LAUNCHER_H

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

NS_ASSUME_NONNULL_BEGIN

/// YES when a HUD instance is alive (spawns `<Facet> -check`).
BOOL HeliumIsHUDEnabled(void);

/// Starts (`YES`) or stops (`NO`) the HUD via posix_spawn with the root persona.
void HeliumSetHUDEnabled(BOOL isEnabled);

/// Waits for the freshly launched HUD to report NOTIFY_LAUNCHED_HUD (or times
/// out), then calls `onFinish` on the main queue.
void HeliumWaitForHUDNotification(void (^onFinish)(void), BOOL isEnabled);

/// Handles `-hud`, `-check` and `-exit`. Returns YES when the process was a HUD
/// invocation; `exitCode` then holds the status the process should exit with.
/// `-hud` never returns (it runs the HUD run loop).
BOOL HeliumRunHUDInvocationIfNeeded(int argc, char *argv[], int *exitCode);

NS_ASSUME_NONNULL_END

#ifdef __cplusplus
}
#endif

#endif /* HELIUM_HUD_LAUNCHER_H */
