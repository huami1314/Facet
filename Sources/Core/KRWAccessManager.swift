// SPDX-License-Identifier: GPL-3.0-only
//
//  KRWAccessManager.swift
//  Orchestrates the Terminus-backed file access: sandbox token escape and
//  root credential elevation. The kernel session is owned by TerminusController.
//

import Combine
import Foundation
import UIKit

enum KRWAccessState: Equatable {
    case inactive
    case initializing
    /// Sandbox tokens are consumed: every path is readable and descriptors can
    /// be made writable through their fileglob.
    case sandboxEscaped
    case failed(String)

    var isActive: Bool { self == .sandboxEscaped }

    var label: String {
        switch self {
        case .inactive: return L("Inactive")
        case .initializing: return L("Activating…")
        case .sandboxEscaped: return L("System file access active")
        case .failed(let message): return message
        }
    }
}

final class KRWAccessManager: ObservableObject {
    static let shared = KRWAccessManager()

    /// Tokens are only valid for the process that issued them, so the state is
    /// never restored across launches; the user opt-in is.
    static let autoActivateKey = "Facet.KRWAccess.autoActivate"

    @Published private(set) var state: KRWAccessState = .inactive
    @Published private(set) var lastMessage = ""
    /// True while a kernel-backed write is in flight; tools disable their
    /// apply controls so two KRW flows can never interleave.
    @Published private(set) var busy = false

    /// Every KRW unlock/write/close sequence runs here, one at a time.
    private let serialQueue = DispatchQueue(label: "com.huami.facet.krw.serial", qos: .userInitiated)

    func performWrite(_ work: @escaping () -> ToolOperationResult,
                      completion: @escaping @MainActor (ToolOperationResult) -> Void) {
        DispatchQueue.main.async { self.busy = true }
        serialQueue.async {
            let result = work()
            DispatchQueue.main.async {
                self.busy = false
                completion(result)
            }
        }
    }

    private let queue = DispatchQueue(label: "com.huami.facet.krwaccess", qos: .userInitiated)
    private var cancellables = Set<AnyCancellable>()
    private var waitingForTerminus = false

    private var backgroundCleanupInProgress = false
    private var backgroundEpoch = 0

    /// Opt-in. When on, the kernel session is left fully open while the app
    /// is in the background, so returning never has to re-initialize it — the
    /// same thing Filza does. Off by default: the original comment warned that
    /// a suspended process killed with the socket still armed would panic the
    /// kernel's soclose -> sbflush, and force-killing from the background was
    /// only tested clean on iOS 27.3. With the default (off), the session is
    /// torn down on every background transition (the always-safe behavior).
    static let keepSessionInBackgroundKey = "Facet.KRWAccess.keepInBackground"

    private var keepSessionInBackground: Bool {
        UserDefaults.standard.object(forKey: Self.keepSessionInBackgroundKey) as? Bool ?? false
    }

    private init() {}

    private var hasLiveSession: Bool {
        state != .inactive || FacetKRWFileIsPrepared()
            || TerminusController.shared.phase != .idle
    }

    /// Park every kernel-backed user before iOS suspends the process, unless
    /// the user opted to keep the session open in the background.
    func prepareForBackground(completion: (() -> Void)? = nil) {
        guard !backgroundCleanupInProgress else { completion?(); return }
        backgroundEpoch += 1
        guard hasLiveSession else {
            completion?()
            return
        }
        if keepSessionInBackground {
            // Leave the live session untouched; nothing to do on background.
            FacetLog.shared.append("[krw] keeping kernel session alive in background")
            completion?()
            return
        }
        performBackgroundTeardown(completion: completion)
    }

    /// Kept for the foreground transition; the session is never torn down in the
    /// background now, so there is nothing to cancel.
    func cancelBackgroundHold() {}

    /// Runs the carrier's restore path so the socket is kernel-safe, then drops
    /// the session. Used only when "keep session in background" is off.
    private func performBackgroundTeardown(completion: (() -> Void)? = nil) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !backgroundCleanupInProgress else { completion?(); return }
        guard hasLiveSession else {
            completion?()
            return
        }
        backgroundCleanupInProgress = true
        busy = true
        let backgroundTask = UIApplication.shared.beginBackgroundTask(
            withName: "Facet.KRW.Park"
        ) { [weak self] in
            self?.backgroundCleanupInProgress = false
        }
        let endTask = {
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
            }
        }
        serialQueue.async { [weak self] in
            guard let self else { endTask(); return }
            if FacetKRWFileIsPrepared() {
                _ = FacetKRWFileEnd()
            }
            self.queue.async {
                TerminusController.shared.shutdownForBackground {
                    self.cancellables.removeAll()
                    self.waitingForTerminus = false
                    self.set(.inactive, L("System file access parked for background"))
                    self.runPending(false)
                    self.busy = false
                    self.backgroundCleanupInProgress = false
                    endTask()
                    completion?()
                }
            }
        }
    }

    var isActive: Bool { state.isActive }

    var canActivate: Bool {
        switch state {
        case .inactive, .failed: return true
        default: return false
        }
    }

    func activate() {
        // A failed attempt must be retryable. The old one-shot `started` flag
        // left the UI permanently disabled after a single failure.
        guard !state.isActive, state != .initializing else { return }
        cancellables.removeAll()
        waitingForTerminus = false
        let epoch = backgroundEpoch
        set(.initializing, L("Waiting for Terminus"))
        let controller = TerminusController.shared
        controller.$phase
            .receive(on: RunLoop.main)
            .sink { [weak self] phase in
                guard let self, self.waitingForTerminus else { return }
                switch phase {
                case .ready:
                    self.waitingForTerminus = false
                    self.runEscape(epoch)
                case .failed(let message):
                    self.waitingForTerminus = false
                    self.fail(L("Terminus init failed") + ": " + message)
                default:
                    break
                }
            }
            .store(in: &cancellables)
        if controller.phase == .ready {
            runEscape(epoch)
        } else {
            waitingForTerminus = true
            controller.initialize()
        }
    }

    /// Opt-in: do not touch ANE merely because the user opened Facet.
    /// KRW initializes when a system-file page is opened (or from Kernel
    /// Console), avoiding an unexpected Terminus panic on an idle app launch.
    func launchIfEnabled() {
        let defaults = UserDefaults.standard
        // Older builds behaved as if auto-activation were enabled even before
        // the preference existed. Migrate that implicit true once, while still
        // allowing an explicit user opt-in from Kernel Console afterwards.
        let defaultOffMigrationKey = "Facet.KRWAccess.autoActivate.defaultOff.v1"
        if !defaults.bool(forKey: defaultOffMigrationKey) {
            defaults.set(false, forKey: Self.autoActivateKey)
            defaults.set(true, forKey: defaultOffMigrationKey)
        }
        let enabled = defaults.object(forKey: Self.autoActivateKey) as? Bool ?? false
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard enabled, self?.state == .inactive else { return }
            self?.activate()
        }
    }

    private var pending: [(Bool) -> Void] = []

    /// Runs `work(active:)` once activation succeeded (or failed). Starts
    /// activation when needed. Never falls back to local staging.
    func whenActive(_ work: @escaping (Bool) -> Void) {
        if state.isActive {
            work(true)
            return
        }
        pending.append(work)
        activate()
    }

    private func runPending(_ ok: Bool) {
        let jobs = pending
        pending.removeAll()
        jobs.forEach { $0(ok) }
    }

    private func set(_ newState: KRWAccessState, _ message: String) {
        dispatchPrecondition(condition: .onQueue(.main))
        state = newState
        lastMessage = message
        Task { @MainActor in
            FacetLog.shared.append("[krw] \(newState.label): \(message)")
        }
    }

    private func fail(_ message: String) {
        set(.failed(message), message)
        runPending(false)
    }

    private func runEscape(_ epoch: Int) {
        // Use the same queue as background parking and descriptor writes, so
        // FacetKRWFile state cannot transition between park's prepared check
        // and its bulk-session close.
        serialQueue.async { [weak self] in
            FacetKRWFileSetLogHandler { message in
                Task { @MainActor in FacetLog.shared.append("[krw] " + message) }
            }
            FacetCarIconWriterSetLog { message in
                Task { @MainActor in FacetLog.shared.append("[caricon] " + message) }
            }
            FacetKRWFileSetDurableLog((NSTemporaryDirectory() + "KRWFile-c.log"))
            guard FacetKRWFilePrepare() == 0 else {
                DispatchQueue.main.async { self?.fail(FacetKRWFileLastError()) }
                return
            }
            var failure: NSString?
            guard let tokens = FacetKRWIssueSandboxTokens(["/", "/private/var"], &failure),
                  !tokens.isEmpty else {
                DispatchQueue.main.async {
                    self?.fail((failure as String?) ?? FacetKRWFileLastError())
                }
                return
            }
            var consumed = 0
            for path in tokens.keys.sorted() {
                if let token = tokens[path], hd_consume_token(token) >= 0 { consumed += 1 }
            }
            guard consumed > 0 else {
                DispatchQueue.main.async {
                    self?.fail(L("sandbox tokens were issued but none could be consumed"))
                }
                return
            }
            let mobileFD = open("/private/var/mobile", O_RDONLY | O_DIRECTORY)
            guard mobileFD >= 0 else {
                DispatchQueue.main.async {
                    self?.fail("open /private/var/mobile: errno \(errno)")
                }
                return
            }
            close(mobileFD)
            DispatchQueue.main.async {
                guard let self else { return }
                guard self.backgroundEpoch == epoch else {
                    self.runPending(false)
                    return
                }
                self.set(.sandboxEscaped, L("Tokens consumed") + ": \(consumed)")
                ToolBackendRegistry.shared.backend = KRWSystemToolBackend.shared
                self.runPending(true)
                AnedCacheCleaner.shared.scheduleIfNeeded()
            }
        }
    }
}

/// A read-only descriptor whose fileglob was given FWRITE, together with the
/// sibling copies that must stay open while the KRW read carrier walks the fd
/// table (it dereferences the qword 0x28 past every address, i.e. fd+5).
final class KRWUnlockedDescriptor {
    private var copies: [Int32] = []
    let fd: Int32

    /// `system` targets live on the sealed root volume and additionally need
    /// the mount made writable and the vnode writecount bumped.
    private let system: Bool

    private init(fd: Int32, copies: [Int32], system: Bool) {
        self.fd = fd
        self.copies = copies
        self.system = system
    }

    /// Returns the unlocked descriptor, or nil and a user-facing reason.
    static func open(_ path: String, system: Bool = false) -> (handle: KRWUnlockedDescriptor?, error: String?) {
        var copies: [Int32] = []
        for _ in 0..<16 {
            let f = Darwin.open(path, O_RDONLY)
            if f >= 0 { copies.append(f) }
        }
        // The read carrier dereferences array[fd+5] while resolving fd, so
        // that slot must hold one of our live descriptors too. Descriptor
        // numbers are handed out scattered in a busy process, so look for
        // any pair (fd, fd+5) instead of demanding a consecutive run.
        let open = Set(copies)
        guard let base = copies.filter({ open.contains($0 + 5) }).min() else {
            copies.forEach { Darwin.close($0) }
            return (nil, "\(path): could not get a descriptor whose +5 slot is also open (\(copies.count) open)")
        }
        // Keep every copy open: closing any of them frees a fileproc that a
        // later resolution might land on.
        copies.sort()
        _ = base
        let rc = system ? FacetKRWFileUnlockSystemDescriptor(base) : FacetKRWFileMakeDescriptorWritable(base)
        guard rc == 0 else {
            copies.forEach { Darwin.close($0) }
            return (nil, FacetKRWFileLastError())
        }
        return (KRWUnlockedDescriptor(fd: base, copies: copies, system: system), nil)
    }

    private var restored = false

    /// Must run before the descriptors are closed: closing with FWRITE still
    /// set panics on the kernel's v_writecount underflow check. If the
    /// restore fails the descriptors are deliberately kept open.
    func closeAll() {
        if !copies.isEmpty {
            if !restored {
                _ = system ? FacetKRWFileRestoreSystemDescriptor(fd) : FacetKRWFileRestoreDescriptor(fd)
                restored = true
            }
        }
        copies.forEach { Darwin.close($0) }
        copies = []
    }

    deinit { closeAll() }
}

/// Real file backend backed by the Terminus KRW session. Reads work once the
/// sandbox is escaped; root-owned files on the writable data volume are
/// written in place by granting FWRITE to a read-only descriptor's fileglob.
/// Sealed /System volumes stay read-only.
final class KRWSystemToolBackend: SystemToolBackend {
    static let shared = KRWSystemToolBackend()

    var displayName: String { L("KRW (Terminus)") + " — " + KRWAccessManager.shared.state.label }

    var isSystemWriteAvailable: Bool { KRWAccessManager.shared.isActive }

    func readFile(at path: String) -> Data? {
        guard KRWAccessManager.shared.isActive else { return nil }
        return try? Data(contentsOf: URL(fileURLWithPath: path))
    }

    func stageOrWrite(data: Data, targetPath: String, label: String) -> ToolOperationResult {
        guard KRWAccessManager.shared.isActive else {
            KRWAccessManager.shared.activate()
            return ToolOperationResult(ok: false, message: L("System file access is not active yet; activating now"))
        }
        return Self.writeDirectly(data, to: targetPath)
    }

    /// Waits for activation (starting it if needed) and then writes for real.
    func stageOrWriteWhenActive(data: Data, targetPath: String, label: String,
                                completion: @escaping @MainActor (ToolOperationResult) -> Void) {
        KRWAccessManager.shared.whenActive { ok in
            guard ok else {
                Task { @MainActor in
                    completion(ToolOperationResult(ok: false, message: L("System file access could not be activated")))
                }
                return
            }
            KRWAccessManager.shared.performWrite({
                Self.writeDirectly(data, to: targetPath)
            }, completion: completion)
        }
    }

    func stageOrWriteFile(sourceURL: URL, targetPath: String, label: String) -> ToolOperationResult {
        guard let data = try? Data(contentsOf: sourceURL) else {
            return ToolOperationResult(ok: false, message: L("Could not read") + " " + sourceURL.path)
        }
        return stageOrWrite(data: data, targetPath: targetPath, label: label)
    }

    /// Paths on the sealed root volume (read-only mount, SSV).
    static func isSealedSystemPath(_ path: String) -> Bool {
        ["/System/", "/usr/", "/Library/", "/Developer/"].contains { path.hasPrefix($0) }
    }

    /// Sealed-volume overwrite through the page cache (Filza's recipe): the
    /// payload cannot exceed the file's size because the file cannot be
    /// truncated or extended without a write-permission credential.
    static func overwriteSealed(_ data: Data, to path: String) -> ToolOperationResult {
        let (handle, unlockError) = KRWUnlockedDescriptor.open(path, system: true)
        guard let handle else {
            return ToolOperationResult(ok: false, message: unlockError ?? "unlock failed")
        }
        defer { handle.closeAll() }
        let fd = handle.fd
        var st = stat()
        guard fstat(fd, &st) == 0 else {
            return ToolOperationResult(ok: false, message: "\(path): fstat errno \(errno)") }
        let size = Int(st.st_size)
        guard data.count <= size else {
            return ToolOperationResult(ok: false, message: "\(path): payload \(data.count) bytes exceeds file size \(size)")
        }
        let payload = padded(data, toSize: size)
        guard let map = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0),
              map != MAP_FAILED else {
            return ToolOperationResult(ok: false, message: "\(path): mmap errno \(errno) (\(String(cString: strerror(errno))))")
        }
        payload.withUnsafeBytes { raw in
            _ = memcpy(map, raw.baseAddress!, payload.count)
        }
        // Leave the mapped pages dirty and simply unmap them. Do not msync
        // here: on the sealed volume the sync can make the modified
        // page-cache pages clean and reclaimable.
        munmap(map, size)
        return ToolOperationResult(ok: true, message: "\(path): \(payload.count) bytes via dirty page cache")
    }

    /// Writes in place without recreating the file so owner, mode and xattrs
    /// of the system file are preserved. Owned files go straight through
    /// open(O_WRONLY); everything else gets FWRITE on its fileglob.
    static func writeDirectly(_ data: Data, to path: String) -> ToolOperationResult {
        if data.isEmpty {
            return ToolOperationResult(ok: false, message: "\(path): empty payload")
        }
        if isSealedSystemPath(path) {
            return overwriteSealed(data, to: path)
        }
        var payload = data
        var fd = open(path, O_WRONLY | O_TRUNC)
        var unlocked: KRWUnlockedDescriptor?
        if fd < 0 && (errno == EACCES || errno == EPERM) {
            let (handle, unlockError) = KRWUnlockedDescriptor.open(path)
            if let handle {
                unlocked = handle
                fd = handle.fd
                lseek(fd, 0, SEEK_SET)
                // ftruncate authorizes against the descriptor's mobile
                // credential, so a root-owned file keeps its size: pad the
                // payload out to the existing length instead.
                var st = stat()
                if fstat(fd, &st) == 0, data.count < Int(st.st_size) {
                    payload = Self.padded(data, toSize: Int(st.st_size))
                }
            } else {
                return ToolOperationResult(ok: false, message: unlockError ?? "unlock failed")
            }
        }
        guard fd >= 0 else {
            return ToolOperationResult(ok: false, message: "\(path): errno \(errno) (\(String(cString: strerror(errno))))")
        }
        defer {
            if let unlocked { unlocked.closeAll() } else { close(fd) }
        }
        var offset = 0
        let ok = payload.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            while offset < payload.count {
                let n = write(fd, base + offset, payload.count - offset)
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
        guard ok else {
            return ToolOperationResult(ok: false, message: "\(path): write errno \(errno) (\(String(cString: strerror(errno))))")
        }
        fsync(fd)
        return ToolOperationResult(ok: true, message: "\(path): \(payload.count) bytes" + (unlocked != nil ? " (fileglob)" : ""))
    }

    /// Writes `data` to `path`, creating the file when it does not exist yet.
    /// Creation only succeeds in a writable (mobile-owned) directory such as
    /// /var/mobile/Library/Preferences; root-owned directories still require an
    /// existing file (handled by writeDirectly's fileglob path). Newly created
    /// files have no size ceiling, so the payload is written verbatim.
    static func createOrWrite(_ data: Data, to path: String) -> ToolOperationResult {
        if data.isEmpty {
            return ToolOperationResult(ok: false, message: "\(path): empty payload")
        }
        // Atomic replace: write a sibling temp file, fsync it, then rename(2)
        // over the target. rename is atomic on the same filesystem, so a crash
        // or a forced respring mid-write can NEVER leave a half-written (and
        // therefore unparseable) preference file — which, for a daemon like
        // SpringBoard, is exactly what turns into a white-Apple boot loop. This
        // works whenever the parent directory is writable by us (mobile-owned,
        // e.g. /var/mobile/Library/Preferences), replacing a file regardless of
        // the old file's own owner. Root-owned directories fall through to the
        // in-place fileglob writer below.
        let tmp = path + ".facet-tmp"
        _ = unlink(tmp)
        let tfd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        if tfd >= 0 {
            var off = 0
            let wrote = data.withUnsafeBytes { raw -> Bool in
                guard let base = raw.baseAddress else { return true }
                while off < data.count {
                    let n = write(tfd, base + off, data.count - off)
                    if n <= 0 { return false }
                    off += n
                }
                return true
            }
            fsync(tfd)
            close(tfd)
            if wrote && rename(tmp, path) == 0 {
                return ToolOperationResult(ok: true, message: "\(path): \(data.count) bytes (atomic)")
            }
            _ = unlink(tmp)
        }
        // Could not create/rename a temp sibling (root-owned directory). Fall
        // back to the in-place writer, which handles root-owned existing files
        // through the fileglob FWRITE path.
        if FileManager.default.fileExists(atPath: path) {
            return writeDirectly(data, to: path)
        }
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else {
            return ToolOperationResult(ok: false,
                message: "\(path): create errno \(errno) (\(String(cString: strerror(errno))))")
        }
        defer { close(fd) }
        var offset = 0
        let ok = data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            while offset < data.count {
                let n = write(fd, base + offset, data.count - offset)
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
        guard ok else {
            return ToolOperationResult(ok: false,
                message: "\(path): write errno \(errno) (\(String(cString: strerror(errno))))")
        }
        fsync(fd)
        return ToolOperationResult(ok: true, message: "\(path): created \(data.count) bytes")
    }

    /// Grows a plist to at least `toSize` bytes without changing its meaning,
    /// so root-owned targets that cannot be truncated stay valid.
    static func padded(_ data: Data, toSize to: Int) -> Data {
        guard data.count < to else { return data }
        let gap = to - data.count
        if data.count >= 32, data.prefix(8) == Data("bplist00".utf8) {
            // Binary plist: trailer is the last 32 bytes; the offset table
            // starts at the big-endian offset in trailer+16. Insert a gap
            // before the offset table and move that offset.
            var out = data
            let trailerStart = out.count - 32
            var tableOffset: UInt64 = 0
            for i in 0..<8 { tableOffset = (tableOffset << 8) | UInt64(out[trailerStart + 16 + i]) }
            // A damaged trailer can point the offset table outside the plist;
            // never slice out of bounds — fall back to plain zero padding.
            guard tableOffset <= UInt64(trailerStart) else {
                return data + Data(repeating: 0, count: gap)
            }
            let table = out.subdata(in: (Int(tableOffset)..<trailerStart))
            var trailer = out.subdata(in: trailerStart..<out.count)
            let newOffset = tableOffset + UInt64(gap)
            for i in 0..<8 { trailer[16 + i] = UInt8((newOffset >> (8 * (7 - i))) & 0xff) }
            out.removeSubrange(Int(tableOffset)..<out.count)
            out.append(Data(repeating: 0, count: gap))
            out.append(table)
            out.append(trailer)
            return out
        }
        if let text = String(data: data, encoding: .utf8),
           let range = text.range(of: "</plist>", options: .backwards) {
            // XML plist: whitespace between the last element and the root's
            // closing tag is insignificant.
            var out = text
            out.insert(contentsOf: String(repeating: " ", count: gap), at: range.lowerBound)
            return Data(out.utf8)
        }
        return data + Data(repeating: 0, count: gap)
    }
}
