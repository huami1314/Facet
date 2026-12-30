// SPDX-License-Identifier: GPL-3.0-only
//
//  HeliumPrefix.h
//  Facet · Helium
//
//  Shared prelude for the Objective-C/C++ side of the merged Helium widget
//  engine. Helium was a Theos project built with `hud-prefix.pch`; Facet is an
//  XcodeGen target without a prefix header, so every Helium translation unit
//  imports this file explicitly instead of relying on a global PCH.
//

#ifndef HELIUM_PREFIX_H
#define HELIUM_PREFIX_H

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <os/log.h>

#import "helpers/private_headers/NSUserDefaults+Private.h"

// Helium keeps its own preference file (and therefore its own schema) so the
// HUD process, the settings UI and any existing Helium installs keep reading
// and writing the same plist. Facet's own @AppStorage keys are untouched.
#define USER_DEFAULTS_PATH @"/var/mobile/Library/Preferences/com.leemin.helium.plist"

// HUD -> APP: notify the settings UI that the HUD's view appeared.
#define NOTIFY_LAUNCHED_HUD "com.leemin.notification.hud.launched"

// APP -> HUD: ask the HUD to dismiss itself.
#define NOTIFY_DISMISSAL_HUD "com.leemin.notification.hud.dismissal"

// APP -> HUD: the preference file changed, reload the widgets.
#define NOTIFY_RELOAD_HUD "com.leemin.notification.hud.reload"

#endif /* HELIUM_PREFIX_H */
