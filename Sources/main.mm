// SPDX-License-Identifier: GPL-3.0-only
//
//  main.mm
//  Facet
//
//  Facet used to rely on `@main`. The merged Helium widget engine needs the
//  same binary to be spawnable as a HUD overlay (`Facet -hud`), which is only
//  possible from a real `main()`. The HUD flags are handled here; every other
//  launch falls through to the untouched SwiftUI app lifecycle.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#import "Helium/HeliumHUDLauncher.h"

/// Implemented in FacetEntry.swift; calls `FacetApp.main()`.
extern "C" int32_t FacetRunMain(void);

int main(int argc, char *argv[])
{
    @autoreleasepool {
        int hudExitCode = 0;
        if (HeliumRunHUDInvocationIfNeeded(argc, argv, &hudExitCode)) {
            return hudExitCode;
        }
    }

    return (int)FacetRunMain();
}
