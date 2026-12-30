// SPDX-License-Identifier: GPL-3.0-only
//
//  CarIconTool.swift
//  真·改应用图标：直接重编目标 app 的 Assets.car（CoreUI 写入器）+ apfs 写回 + 清缓存。
//  列表（左图标右名字）→ 选 app → 选新图（浅色/暗色）→ 应用。
//
//  写入链路按 iOS 27.2.1 CoreUI 真实 selector 实现，真机行为以 Facet 日志为准。
//  暗色（UIAppearanceDark）写入待浅色跑通后接 key 层。
//

import SwiftUI
import PhotosUI
import UIKit

struct CarIconTool: View {
    @ObservedObject private var krwAccess = KRWAccessManager.shared
    @EnvironmentObject private var model: AppModel
    // Set whenever an icon is applied/restored without respringing, so the user
    // can change several icons and reload them all with a single respring.
    @AppStorage("facet.caricon.pendingRespring") private var pendingRespring = false

    struct CarApp: Identifiable {
        let bundleID: String, name: String, hasCar: Bool
        var id: String { bundleID }
    }
    @State private var apps: [CarApp] = []
    @State private var appsLoaded = false
    @State private var search = ""

    private var filteredApps: [CarApp] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let base = q.isEmpty ? apps
            : apps.filter { $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q) }
        return base.sorted {
            $0.hasCar != $1.hasCar ? $0.hasCar
                : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    var body: some View {
        KRWAccessGate {
            List {
                if pendingRespring {
                    Section {
                        Button {
                            pendingRespring = false
                            model.respring()
                        } label: {
                            Label(L("Refresh Home Screen now (one respring)"),
                                  systemImage: "arrow.clockwise.circle.fill")
                                .font(.headline)
                        }
                    } footer: {
                        Text(L("You changed one or more icons. They are already saved — refresh once to reload them all at the same time."))
                    }
                }
                Section {
                    if !appsLoaded {
                        HStack { ProgressView(); Text(L("Loading installed apps…")).foregroundStyle(.secondary) }
                    } else if filteredApps.isEmpty {
                        Text(L("No installed apps found.")).foregroundStyle(.secondary)
                    } else {
                        ForEach(filteredApps) { app in
                            NavigationLink {
                                CarIconDetailView(bundleID: app.bundleID, appName: app.name)
                            } label: {
                                HStack(spacing: 12) {
                                    CarAppIcon(bundleID: app.bundleID).frame(width: 44, height: 44)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(app.name.isEmpty ? app.bundleID : app.name)
                                        Text(app.bundleID).font(.caption.monospaced())
                                            .foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    if !app.hasCar {
                                        Text(L("no CAR")).font(.caption2).foregroundStyle(.tertiary)
                                    }
                                }
                            }
                            .disabled(!app.hasCar)
                        }
                    }
                } footer: {
                    Text(L("Pick an app, then replace its real icon by rebuilding its Assets.car. Apps without an Assets.car are not supported."))
                }
            }
            .searchable(text: $search, prompt: L("Search apps"))
            .task { await loadApps() }
        }
        .navigationTitle(L("Modify App Icon"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func loadApps() async {
        guard !appsLoaded else { return }
        let list = await Task.detached(priority: .userInitiated) { () -> [CarApp] in
            FacetCarIconListApps().compactMap { d in
                guard let bid = d["bundleID"] as? String else { return nil }
                return CarApp(bundleID: bid,
                              name: (d["name"] as? String) ?? bid,
                              hasCar: (d["hasCar"] as? NSNumber)?.boolValue ?? false)
            }
        }.value
        apps = list
        appsLoaded = true
    }
}

// MARK: - Detail / apply

struct CarIconDetailView: View {
    let bundleID: String
    let appName: String

    @EnvironmentObject private var model: AppModel
    @AppStorage("facet.caricon.pendingRespring") private var pendingRespring = false
    @State private var lightItem: PhotosPickerItem?
    @State private var lightImage: UIImage?
    @State private var darkItem: PhotosPickerItem?
    @State private var darkImage: UIImage?
    @State private var busy = false
    @State private var feedback: ToolOperationFeedback?
    @State private var iconInfo: [[AnyHashable: Any]]?   // nil = not inspected yet
    @State private var layered = false                   // iOS 26 Liquid Glass layered icon

    var body: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    CarAppIcon(bundleID: bundleID).frame(width: 60, height: 60)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appName).font(.headline)
                        Text(bundleID).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }

            if let iconInfo, iconInfo.isEmpty {
                Section {
                    Label(L("This app's icon is not inside its Assets.car (likely a loose PNG). Editing the car cannot change it."),
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
            } else if layered {
                Section {
                    Label(L("This app uses an iOS 26 layered (Liquid Glass) icon. Replacing it may not fully take effect — support is not guaranteed."),
                          systemImage: "square.3.layers.3d")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }

            Section {
                iconSlot(title: L("Light icon"), image: lightImage, item: $lightItem)
                iconSlot(title: L("Dark icon"), image: darkImage, item: $darkItem)
                Button { apply() } label: {
                    Label(L("Apply icon"), systemImage: "checkmark.circle")
                }
                .disabled(busy || (lightImage == nil && darkImage == nil) || (iconInfo?.isEmpty ?? false))
            } footer: {
                Text(L("Set a light and/or dark icon, then tap Apply — it saves to this app without respringing. Change as many apps as you want, then refresh once from the list to reload them all. A backup is saved first; use Restore to revert."))
            }

            Section {
                Button { refresh() } label: {
                    Label(L("Refresh icon cache (respring)"), systemImage: "arrow.clockwise")
                }.disabled(busy)
                Button(role: .destructive) { restore() } label: {
                    Label(L("Restore original icon"), systemImage: "arrow.uturn.backward")
                }.disabled(busy)
            } footer: {
                Text(L("If the home screen still shows the old icon, tap Refresh to invalidate the icon cache and respring."))
            }

            if let feedback {
                Section { ToolFeedbackRow(feedback: feedback) }
            }
        }
        .navigationTitle(appName)
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if busy { ProgressView().controlSize(.large) } }
        .task(id: bundleID) {
            let bid = bundleID
            // Restore previously-applied icons into the slots so the page reflects
            // what is currently on this app (persisted across launches).
            if lightImage == nil { lightImage = CarIconApply.loadApplied(bid, dark: false) }
            if darkImage == nil { darkImage = CarIconApply.loadApplied(bid, dark: true) }
            let result = await Task.detached(priority: .userInitiated) {
                CarIconApply.inspect(bundleID: bid)
            }.value
            iconInfo = result.icons
            layered = result.layered
        }
        .onChange(of: lightItem) { item in load(item) { lightImage = $0 } }
        .onChange(of: darkItem) { item in load(item) { darkImage = $0 } }
    }

    @ViewBuilder
    private func iconSlot(title: String, image: UIImage?, item: Binding<PhotosPickerItem?>) -> some View {
        PhotosPicker(selection: item, matching: .images) {
            HStack(spacing: 12) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.92))
                        .frame(width: 44, height: 44)
                        .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
                }
                Text(title)
                Spacer()
                Text(image == nil ? L("Choose") : L("Change")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func load(_ item: PhotosPickerItem?, into set: @escaping (UIImage) -> Void) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self),
               let img = UIImage(data: data) { set(img) }
        }
    }

    private func apply() {
        busy = true; feedback = nil
        let bid = bundleID
        let lightUI = lightImage, darkUI = darkImage
        let light = lightImage?.cgImage
        let dark = darkImage?.cgImage
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) {
                CarIconApply.apply(bundleID: bid, light: light, dark: dark)
            }.value
            busy = false
            if result.kind == .success || result.kind == .warning {
                // Persist the chosen images so the slots still show them next time.
                CarIconApply.saveApplied(bid, light: lightUI, dark: darkUI)
            }
            // The car is already written to disk here. Don't respring per icon —
            // flag a pending refresh so the user can change several icons and
            // reload them all with a single respring from the list page.
            if result.kind == .success {
                pendingRespring = true
                feedback = ToolOperationFeedback(
                    kind: .success,
                    title: L("Icon saved"),
                    detail: L("Change more icons if you like, then go back and tap “Refresh Home Screen” to apply them all with a single respring."))
            } else {
                feedback = result
            }
        }
    }

    private func refresh() {
        busy = true; feedback = nil
        let bid = bundleID
        Task { @MainActor in
            await Task.detached(priority: .userInitiated) {
                FacetCarIconInvalidateIconCache(bid)
            }.value
            busy = false
            pendingRespring = false   // this respring reloads every pending change
            model.respring()   // same respring as the home page
        }
    }

    private func restore() {
        busy = true; feedback = nil
        let bid = bundleID
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) {
                CarIconApply.restore(bundleID: bid)
            }.value
            feedback = result
            busy = false
            if result.kind == .success {
                lightImage = nil; darkImage = nil   // slots reflect the reverted state
                pendingRespring = true              // batch with other changes
            }
        }
    }
}

// MARK: - Apply orchestration (locate → rebuild car → apfs write-back → bust cache)

enum CarIconApply {
    private static var backupDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CarIconOriginals", isDirectory: true)
    }
    private static func backupURL(_ bundleID: String) -> URL {
        backupDir.appendingPathComponent(bundleID + ".car")
    }

    // Persisted copies of the images the user applied, so the detail page can
    // re-show them next launch (otherwise the slots look empty / unchanged).
    private static var appliedDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CarIconApplied", isDirectory: true)
    }
    private static func appliedURL(_ bundleID: String, dark: Bool) -> URL {
        appliedDir.appendingPathComponent("\(bundleID).\(dark ? "dark" : "light").png")
    }
    static func saveApplied(_ bundleID: String, light: UIImage?, dark: UIImage?) {
        try? FileManager.default.createDirectory(at: appliedDir, withIntermediateDirectories: true)
        if let light, let d = light.pngData() { try? d.write(to: appliedURL(bundleID, dark: false), options: .atomic) }
        if let dark, let d = dark.pngData() { try? d.write(to: appliedURL(bundleID, dark: true), options: .atomic) }
    }
    static func loadApplied(_ bundleID: String, dark: Bool) -> UIImage? {
        guard let d = try? Data(contentsOf: appliedURL(bundleID, dark: dark)) else { return nil }
        return UIImage(data: d)
    }
    private static func clearApplied(_ bundleID: String) {
        try? FileManager.default.removeItem(at: appliedURL(bundleID, dark: false))
        try? FileManager.default.removeItem(at: appliedURL(bundleID, dark: true))
    }

    /// Reports the app's AppIcon renditions inside its Assets.car (empty = icon is
    /// not in the car, e.g. a loose PNG, so car editing cannot change it).
    static func inspect(bundleID: String) -> (icons: [[AnyHashable: Any]], layered: Bool) {
        var iconName: NSString?, failure: NSString?
        guard let car = FacetCarIconLocate(bundleID, &iconName, &failure) else { return ([], false) }
        let icons = (FacetCarIconInspectIcons(car, nil) ?? []).map { $0 }
        return (icons, FacetCarIconHasLayeredIcon(car))
    }

    static func apply(bundleID: String, light: CGImage?, dark: CGImage?) -> ToolOperationFeedback {
        guard light != nil || dark != nil else { return err(L("No icon selected"), nil) }
        var iconName: NSString?, failure: NSString?
        guard let car = FacetCarIconLocate(bundleID, &iconName, &failure) else {
            return err(L("Could not locate the app's Assets.car"), failure)
        }
        if !FileManager.default.fileExists(atPath: backupURL(bundleID).path) {
            try? FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
            if let data = ToolBackendRegistry.shared.readFile(at: car) ?? FileManager.default.contents(atPath: car) {
                try? data.write(to: backupURL(bundleID), options: .atomic)
            }
        }
        var replaced: Int = 0, createdDark: ObjCBool = false, f2: NSString?
        // Key-preserving CoreUI re-encode of the AppIcon renditions (AssetCatalogWrapper
        // recipe): reuses each rendition's key, rebuilds its CSI from the new image,
        // compacts the car. Dark variant synthesized when the app ships none.
        guard let tempCar = FacetCarIconBuildPatched2(car, light, dark, &replaced, &createdDark, &f2) else {
            return err(L("Could not rebuild the Assets.car"), f2)
        }
        defer { try? FileManager.default.removeItem(atPath: tempCar) }
        guard let newBytes = FileManager.default.contents(atPath: tempCar) else {
            return err(L("Could not read the rebuilt Assets.car"), nil)
        }
        // The write-back (apfs chown) and cache bust are several KRW ops; hold the
        // socket carrier armed once around them so they share a single arm/park
        // (one ANE load) instead of one per op.
        krw_socket_arm_hold_begin()
        let (writeErr, writeInfo) = writeBack(newBytes, to: car)
        krw_socket_arm_hold_end()
        if let e = writeErr { return err(L("Could not write the Assets.car back"), e as NSString) }
        // Tell iconservicesagent to drop this app's rendered icon so it re-renders
        // from the changed CAR; respring alone does not invalidate the cache.
        FacetCarIconInvalidateIconCache(bundleID)
        var detail = "\(L("Replaced renditions")): \(replaced)"
        if createdDark.boolValue { detail += " · " + L("dark icon synthesized") }
        detail += " · " + writeInfo
        let persisted = writeInfo.contains("✓")
        return ToolOperationFeedback(kind: persisted ? .success : .warning,
                                     title: persisted ? L("Icon applied") : L("Written but not verified on disk"),
                                     detail: detail)
    }

    static func restore(bundleID: String) -> ToolOperationFeedback {
        guard let data = try? Data(contentsOf: backupURL(bundleID)) else {
            return ToolOperationFeedback(kind: .warning, title: L("No backup to restore"))
        }
        var iconName: NSString?, failure: NSString?
        guard let car = FacetCarIconLocate(bundleID, &iconName, &failure) else {
            return err(L("Could not locate the app's Assets.car"), failure)
        }
        krw_socket_arm_hold_begin()
        let (writeErr, writeInfo) = writeBack(data, to: car)
        krw_socket_arm_hold_end()
        if let e = writeErr { return err(L("Could not write the Assets.car back"), e as NSString) }
        FacetCarIconInvalidateIconCache(bundleID)
        clearApplied(bundleID)
        return ToolOperationFeedback(kind: .success, title: L("Original icon restored"), detail: writeInfo)
    }

    /// Writes `data` (any size) back over the root-owned car in another app's
    /// bundle. The container sandbox denies a fresh write-open on another bundle
    /// even after an apfs chown, so:
    ///   1. issue a read-write sandbox extension for this exact path (forged via
    ///      KRW, the same mechanism as activation) + apfs-chown the inode to us,
    ///      then try a real open — this is the only route that can GROW the file;
    ///   2. if that still fails (open EPERM), fall back to the FWRITE-flip writer
    ///      (writeDirectly), which sidesteps the sandbox but cannot grow a file,
    ///      so it only succeeds when the new car is <= the original size.
    /// Returns (error, info). `info` names the path taken and the verified
    /// on-disk size, surfaced in the UI so persistence can be judged without logs.
    private static func writeBack(_ data: Data, to path: String) -> (err: String?, info: String) {
        var f0: NSString?
        _ = FacetKRWIssueSandboxTokens([path], &f0)   // best-effort RW extension for this path
        var f2: NSString?
        _ = FacetKRWFileOwnPath(path, getuid(), getgid(), &f2)   // POSIX: become owner
        let fd = open(path, O_WRONLY | O_TRUNC | O_NOFOLLOW)
        if fd >= 0 {
            let ok = data.withUnsafeBytes { raw -> Bool in
                guard let base = raw.baseAddress else { return true }
                var off = 0
                while off < raw.count {
                    let n = write(fd, base + off, raw.count - off)
                    if n <= 0 { return false }
                    off += n
                }
                return true
            }
            fsync(fd)
            _ = fcntl(fd, F_FULLFSYNC)   // force the blocks to the device, not just UBC
            close(fd)
            if !ok { return ("write failed", "real-open") }
            return (nil, "real-open · " + diskCheck(data, at: path))
        }
        let openErr = errno
        // Middle path: FWRITE-flip descriptor + explicit ftruncate. The fresh
        // write-open above is sandbox-blocked, but flipping FWRITE on an
        // already-open read fd sidesteps the sandbox, and because we chowned the
        // inode to ourselves ftruncate now authorizes — so this can GROW another
        // app's file (which plain writeDirectly cannot).
        let (handle, _) = KRWUnlockedDescriptor.open(path)
        if let handle {
            let gfd = handle.fd
            var ok = false
            if ftruncate(gfd, off_t(data.count)) == 0 {
                lseek(gfd, 0, SEEK_SET)
                ok = data.withUnsafeBytes { raw -> Bool in
                    guard let base = raw.baseAddress else { return true }
                    var off = 0
                    while off < raw.count {
                        let n = write(gfd, base + off, raw.count - off)
                        if n <= 0 { return false }
                        off += n
                    }
                    return true
                }
                fsync(gfd); _ = fcntl(gfd, F_FULLFSYNC)
            }
            handle.closeAll()
            if ok { return (nil, "ftruncate-grow · " + diskCheck(data, at: path)) }
        }
        // Last resort: writeDirectly (pads for <= original; cannot grow).
        let r = KRWSystemToolBackend.writeDirectly(data, to: path)
        let origSize = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int
        if !r.ok {
            if let origSize, data.count > origSize {
                return ("open EPERM(\(openErr)); new car \(data.count)B > original \(origSize)B — cannot grow another app's file. Use a simpler/smaller icon.", "")
            }
            return ("open EPERM(\(openErr)); fallback: \(r.message)", "")
        }
        return (nil, "fileglob-fallback · " + diskCheck(data, at: path))
    }

    /// Re-reads the file bypassing the buffer cache (F_NOCACHE) and compares size
    /// + head/tail samples to what we wrote — tells us whether the bytes really
    /// hit disk (vs a buffer-cache-only write that a reboot would discard).
    private static func diskCheck(_ expected: Data, at path: String) -> String {
        let fd = open(path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return "verify?: reopen errno \(errno)" }
        defer { close(fd) }
        _ = fcntl(fd, F_NOCACHE, 1)
        var st = stat()
        guard fstat(fd, &st) == 0 else { return "verify?: fstat errno \(errno)" }
        let sz = Int(st.st_size)
        if sz != expected.count { return "on-disk \(sz)B≠\(expected.count)B NOT-persisted" }
        let chunk = min(65536, expected.count)
        if chunk > 0 {
            var head = [UInt8](repeating: 0, count: chunk)
            lseek(fd, 0, SEEK_SET)
            let rh = read(fd, &head, chunk)
            var tail = [UInt8](repeating: 0, count: chunk)
            lseek(fd, off_t(expected.count - chunk), SEEK_SET)
            let rt = read(fd, &tail, chunk)
            let eHead = Array(expected.prefix(chunk))
            let eTail = Array(expected.suffix(chunk))
            if rh != chunk || rt != chunk || head != eHead || tail != eTail {
                return "bytes-differ NOT-persisted"
            }
        }
        return "persisted \(ByteCountFormatter.string(fromByteCount: Int64(sz), countStyle: .file)) ✓"
    }

    private static func err(_ title: String, _ detail: NSString?) -> ToolOperationFeedback {
        ToolOperationFeedback(kind: .error, title: title, detail: detail as String?)
    }
}

// MARK: - App icon thumbnail

/// Serializes + caches app-icon lookups. The private icon API talks to
/// iconservicesagent over XPC; firing it per-row concurrently is slow and
/// hammers the daemon, so loads run one at a time through this actor and the
/// result is cached.
actor CarIconLoader {
    static let shared = CarIconLoader()
    private let cache = NSCache<NSString, UIImage>()
    func icon(_ bundleID: String) -> UIImage? {
        if let c = cache.object(forKey: bundleID as NSString) { return c }
        guard let img = FacetCarIconAppIcon(bundleID) else { return nil }
        cache.setObject(img, forKey: bundleID as NSString)
        return img
    }
}

struct CarAppIcon: View {
    let bundleID: String
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 9))
            } else {
                RoundedRectangle(cornerRadius: 9).fill(Color(white: 0.9))
                    .overlay(Image(systemName: "app.dashed").foregroundStyle(.secondary))
            }
        }
        .task(id: bundleID) {
            let img = await CarIconLoader.shared.icon(bundleID)
            if !Task.isCancelled { image = img }
        }
    }
}
