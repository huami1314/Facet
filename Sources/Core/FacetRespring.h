// SPDX-License-Identifier: GPL-3.0-only
//
//  FacetRespring.h
//  Relaunch SpringBoard by sending it SIGKILL directly. SpringBoard runs as
//  the same user (mobile) as Facet, so once Facet is unsandboxed (TrollStore /
//  kernel-backed context) a plain kill(2) restarts it cleanly — no WebKit
//  crash loop. Falls back to NeoSpring when the kill is not permitted.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Finds SpringBoard and sends it SIGKILL. Returns 0 on success, or an errno /
/// -1 when SpringBoard was not found or the signal was refused (e.g. still
/// sandboxed), so the caller can fall back to the WebKit respring.
FOUNDATION_EXPORT int FacetRespringViaKill(void);

NS_ASSUME_NONNULL_END
