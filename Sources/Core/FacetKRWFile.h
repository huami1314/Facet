// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^FacetKRWFileLogBlock)(NSString *message);

FOUNDATION_EXPORT void FacetKRWFileSetLogHandler(FacetKRWFileLogBlock _Nullable handler);

/// Durable step log that survives kernel panics (fsync after every line).
FOUNDATION_EXPORT void FacetKRWFileSetDurableLog(const char * _Nullable path);

/// Runs a real reversible kernel read/write/restore proof in Terminus's
/// runtime scratch span. Requires an initialized Terminus KRW session.
FOUNDATION_EXPORT int FacetKRWRunProbe(void);

/// Finds this process and task through Terminus's derived PID-hash descriptor
/// and the live proc_ro/task relationship. Opens a bulk read session only when
/// the active Terminus carrier is ANE-direct; the persistent socket carrier is
/// used directly without reactivating ANE.
FOUNDATION_EXPORT int FacetKRWFilePrepare(void);

/// Reads the APFS inode owner fields through the live vnode -> apfs_fsnode
/// chain. The kernel values are cross-checked against lstat() before they are
/// reported. Returns 0 on success.
FOUNDATION_EXPORT int FacetKRWFileOwnRead(NSString *path,
                                          uid_t * _Nullable uidOut,
                                          gid_t * _Nullable gidOut,
                                          uint16_t * _Nullable modeOut,
                                          NSString * _Nullable * _Nullable failure);

/// Changes the APFS inode uid/gid directly (the lara apfs_own primitive).
/// Validates inode/uid/gid/mode against lstat before writing, then verifies
/// via lstat after the write. Never touches `_CodeSignature` or `SC_Info`, and
/// refuses symlinks/non-APFS/read-only volumes. Returns 0 on success.
FOUNDATION_EXPORT int FacetKRWFileOwnPath(NSString *path, uid_t uid, gid_t gid,
                                          NSString * _Nullable * _Nullable failure);

/// Recursively applies FacetKRWFileOwnPath under `root`, skipping symlinks and
/// the `_CodeSignature` / `SC_Info` subtrees. Returns the number of changed or
/// already-owned entries, or -1 if the root could not be reached.
FOUNDATION_EXPORT long FacetKRWFileOwnTree(NSString *root, uid_t uid,
                                           gid_t gid,
                                           NSString * _Nullable * _Nullable failure);

/// Deletes orphan `.hwx` files under the aned cache directories
/// (`/private/var/mobile/Library/Caches/com.apple.aned` and
/// `/private/var/tmp/com.apple.aned`) using the APFS ownership primitive for
/// directory write access followed by unlink. Files newer than five minutes
/// are skipped so an active lookup cannot be disturbed. Requires an escaped
/// sandbox and a prepared KRW session. Returns counts or nil on fatal failure.
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable
FacetKRWFileCleanAnedOrphanCache(NSString * _Nullable * _Nullable failure);

/// Attempts a SpringBoard restart via SBSRelaunchAction/FBSSystemService
/// without the WebKit memory-pressure technique. Returns 0 if the action was
/// submitted; callers must fall back if non-zero.
FOUNDATION_EXPORT int FacetTryPrivateRespring(long long options);

/// Patches the current process's sandbox extension tokens so the app's sandbox
/// allows the paths used by the system tools. Requires FacetKRWFilePrepare().
FOUNDATION_EXPORT int FacetKRWFileEscapeSandbox(void);

/// Issues read-write sandbox extension tokens for `paths` using the Terminus
/// zero-write extension-length technique. The caller must consume the returned
/// tokens and may cache them for the current boot. The Terminus KRW session
/// must already be ready; FacetKRWFilePrepare() is called internally.
FOUNDATION_EXPORT NSDictionary<NSString *, NSString *> * _Nullable
FacetKRWIssueSandboxTokens(NSArray<NSString *> *paths,
                           NSString * _Nullable * _Nullable failure);

/// Diagnostic: writes the first vm_map entry's 8-byte flags word back to the
/// same address using Terminus's non-zero store. Used to validate whether the
/// VFS protection patch is possible on MTE-tagged kernel heap objects.
/// Read-only diagnostic: dumps the bytes around this process's ucred.
/// Grants FWRITE to an already-open read-only descriptor by setting the bit in
/// its fileglob with the max carrier. Returns 0 on success.
FOUNDATION_EXPORT int FacetKRWFileMakeDescriptorWritable(int fd);

/// Clears FWRITE again so the descriptor can be closed without tripping the
/// kernel's v_writecount underflow panic. Returns 0 on success.
FOUNDATION_EXPORT int FacetKRWFileRestoreDescriptor(int fd);

/// Sealed /System files: clears MNT_RDONLY on the file's mount, bumps the
/// vnode writecount and grants FWRITE so mmap(PROT_WRITE|MAP_SHARED) can
/// modify the page cache. Returns 0 on success.
FOUNDATION_EXPORT int FacetKRWFileUnlockSystemDescriptor(int fd);

/// Undoes FacetKRWFileUnlockSystemDescriptor (FWRITE and MNT_RDONLY).
FOUNDATION_EXPORT int FacetKRWFileRestoreSystemDescriptor(int fd);


/// Releases the bulk-read session and all process state.
FOUNDATION_EXPORT int FacetKRWFileEnd(void);

FOUNDATION_EXPORT BOOL FacetKRWFileIsPrepared(void);
FOUNDATION_EXPORT BOOL FacetKRWFileIsSandboxEscaped(void);
FOUNDATION_EXPORT uint64_t FacetKRWFileOurProc(void);
FOUNDATION_EXPORT uint64_t FacetKRWFileOurTask(void);
FOUNDATION_EXPORT NSString *FacetKRWFileLastError(void);

NS_ASSUME_NONNULL_END
