// SPDX-License-Identifier: GPL-3.0-only
import Combine
import CoreText
import Darwin
import Foundation
import UIKit

/// Read-only bring-up probe for the Terminus-backed VFS layer.
/// Launch with `--krw-file-selftest`. Every line is flushed to
/// `Documents/KRWFile-progress.log` before the next kernel read so a fault can
/// still be attributed after a reboot.
final class KRWFileSelfTest {
    static let shared = KRWFileSelfTest()

    private var cancellables = Set<AnyCancellable>()
    private var started = false
    private var testStarted = false
    private var finished = false
    private var sandboxMode = false
    private var fgMode = false
    private var managerMode = false
    private var readCarMode = false
    private var growMode = false
    private var otaMode = false
    private var fontProbeMode = false
    private var fontDiagMode = false
    private var fontApplyMode = false
    private var fontDaemonMode = false
    private var materialStateMode = false
    private var materialApplyMode = false
    private var materialResumeMode = false
    private var sysMode = false
    private var managerWriteStarted = false
    private let queue = DispatchQueue(label: "com.huami.facet.krwfile.selftest")
    private let logLock = NSLock()
    private var output = ""
    private var progressHandle: FileHandle?
    private var progressURL: URL?

    func startIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--direct-metrics") {
            var lines: [String] = []
            let uf = UIFont.systemFont(ofSize: 17)
            lines.append("UIFont name=\(uf.fontName) family=\(uf.familyName) asc=\(uf.ascender) desc=\(uf.descender) lead=\(uf.leading) lineHeight=\(uf.lineHeight)")
            func report(_ label: String, _ font: CTFont) {
                let chars = Array("ABCabc123中文".utf16)
                var glyphs = [CGGlyph](repeating: 0, count: chars.count)
                let ok = CTFontGetGlyphsForCharacters(font, chars, &glyphs, chars.count)
                var adv = [CGSize](repeating: .zero, count: chars.count)
                _ = CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &adv, chars.count)
                lines.append("\(label) ps=\(CTFontCopyPostScriptName(font) as String) ok=\(ok) asc=\(CTFontGetAscent(font)) desc=\(CTFontGetDescent(font)) adv=\(adv.map { String(format: "%.1f", $0.width) }.joined(separator: ","))")
            }
            if let f = CTFontCreateUIFontForLanguage(.system, 17, nil) { report("ui-en", f) }
            if let f = CTFontCreateUIFontForLanguage(.system, 17, "zh-Hans" as CFString) { report("ui-zh", f) }
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let rawURL = docs.appendingPathComponent("CustomFonts/raw-pinyin.ttf")
            let rawDescs = (CTFontManagerCreateFontDescriptorsFromURL(rawURL as CFURL) as? [CTFontDescriptor]) ?? []
            lines.append("descs raw-pinyin=\(rawDescs.count)")
            if let d = rawDescs.first { report("rawdesc", CTFontCreateWithFontDescriptor(d, 17, nil)) }
            if let data = try? Data(contentsOf: rawURL) {
                let off = SystemFontPorter.firstFaceOffset(data)
                if let m = SystemFontPorter.verticalMetrics(data, sfntOffset: off) {
                    lines.append("file raw-pinyin bytes=\(data.count) upm=\(m.unitsPerEm) hhea=\(m.ascent)/\(m.descent)")
                }
            }
            for path in ["/System/Library/Fonts/Core/SFUI.ttf",
                         "/System/Library/PrivateFrameworks/FontServices.framework/CorePrivate/PingFangUI.ttc"] {
                let ds = (CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: path) as CFURL) as? [CTFontDescriptor]) ?? []
                lines.append("descs \((path as NSString).lastPathComponent)=\(ds.count)")
                if let d = ds.first { report("desc", CTFontCreateWithFontDescriptor(d, 17, nil)) }
                if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                    let off = SystemFontPorter.firstFaceOffset(data)
                    if let m = SystemFontPorter.verticalMetrics(data, sfntOffset: off) {
                        lines.append("file \((path as NSString).lastPathComponent) bytes=\(data.count) upm=\(m.unitsPerEm) hhea=\(m.ascent)/\(m.descent)")
                    }
                } else { lines.append("file read blocked \((path as NSString).lastPathComponent)") }
            }
            let msg = lines.joined(separator: "\n")
            try? msg.write(to: docs.appendingPathComponent("direct-metrics.log"), atomically: true, encoding: .utf8)
            return
        }
        if arguments.contains("--private-respring-selftest") {
            var options: Int64 = 1
            if let arg = arguments.first(where: { $0.hasPrefix("--options=") }) {
                options = Int64(arg.dropFirst("--options=".count)) ?? 1
            }
            let rc = FacetTryPrivateRespring(options)
            let message = "private-respring rc=\(rc) options=\(options)\n"
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            try? message.write(to: docs.appendingPathComponent("private-respring.log"), atomically: true, encoding: .utf8)
            return
        }
        if arguments.contains("--direct-kill") {
            let raw = ProcessInfo.processInfo.environment["FACET_KILL_PIDS"] ?? ""
            let pids = raw.split(separator: ",").compactMap { pid_t($0.trimmingCharacters(in: .whitespaces)) }
            var lines: [String] = ["env=\(raw)", "pids=\(pids)"]
            for pid in pids {
                errno = 0
                let rc = kill(pid, SIGTERM)
                lines.append("kill \(pid) rc=\(rc) errno=\(errno)")
            }
            let msg = lines.joined(separator: "\n")
            NSLog("[Facet] directkill %@", msg)
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            try? msg.write(to: docs.appendingPathComponent("direct-kill.log"), atomically: true, encoding: .utf8)
            return
        }
        let fileMode = arguments.contains("--krw-file-selftest")
        let fg = arguments.contains("--krw-fg-selftest")
        let manager = arguments.contains("--krw-manager-selftest")
        let readCar = arguments.contains("--krw-readcar-selftest")
        let grow = arguments.contains("--krw-grow-selftest")
        let ota = arguments.contains("--krw-ota-selftest")
        let fontProbe = arguments.contains("--krw-fontprobe-selftest")
        let fontDiag = arguments.contains("--krw-fontdiag-selftest")
        let fontApply = arguments.contains("--krw-fontapply-selftest")
        let fontDaemon = arguments.contains("--krw-fontdaemon-selftest")
        let materialState = arguments.contains("--krw-materialstate-selftest")
        let materialApply = arguments.contains("--krw-materialapply-selftest")
        let materialResume = arguments.contains("--krw-materialresume-selftest")
        let sys = arguments.contains("--krw-sys-selftest")
        let sandboxMode = arguments.contains("--krw-sandbox-selftest") || fg || sys
        guard fileMode || sandboxMode || manager || readCar || grow || ota || fontProbe || fontDiag || fontApply || fontDaemon || materialState || materialApply || materialResume else {
            return
        }
        self.fontProbeMode = fontProbe
        self.fontDiagMode = fontDiag
        self.fontApplyMode = fontApply
        self.fontDaemonMode = fontDaemon
        self.materialStateMode = materialState
        self.materialApplyMode = materialApply
        self.materialResumeMode = materialResume
        self.growMode = grow
        self.otaMode = ota
        self.readCarMode = readCar
        self.sandboxMode = sandboxMode
        self.fgMode = fg
        self.sysMode = sys
        self.managerMode = manager
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.start()
        }
    }

    private func start() {
        guard !started else { return }
        started = true
        beginProgressLog()
        if managerMode {
            startManagerTest()
            return
        }
        if readCarMode {
            startReadCarTest()
            return
        }
        if growMode {
            startGrowTest()
            return
        }
        if otaMode {
            startActivationProbe { probe in probe.otaProbe() }
            return
        }
        if fontProbeMode {
            startActivationProbe { probe in probe.fontProbe() }
            return
        }
        if fontDiagMode {
            startActivationProbe { probe in probe.fontDiag() }
            return
        }
        if fontApplyMode {
            startActivationProbe { probe in probe.fontApply() }
            return
        }
        if fontDaemonMode {
            startActivationProbe { probe in probe.fontDaemonKill() }
            return
        }
        if materialStateMode {
            startActivationProbe { probe in probe.materialStateProbe() }
            return
        }
        if materialApplyMode {
            startActivationProbe { probe in probe.materialApplyProbe() }
            return
        }
        if materialResumeMode {
            startActivationProbe { probe in probe.materialResumeProbe() }
            return
        }
        append("Terminus init requested")
        let controller = TerminusController.shared
        // carrierName resolves asynchronously in initialize(); a nil value at
        // launch is not an unsupported target.
        controller.$phase
            .receive(on: RunLoop.main)
            .sink { [weak self] phase in
                guard let self = self else { return }
                switch phase {
                case .ready:
                    guard !self.testStarted else { return }
                    self.testStarted = true
                    self.runProbe(controller: controller)
                case .failed(let message):
                    self.finish("Terminus init failed: \(message)", controller: controller)
                default:
                    break
                }
            }
            .store(in: &cancellables)
        controller.initialize()
    }

    private func runProbe(controller: TerminusController) {
        append("Terminus ready; starting read-only vm_map probe")
        queue.async { [weak self] in
            guard let self = self else { return }
            FacetKRWFileSetLogHandler { message in
                self.append("C: " + message)
            }
            let durable = NSTemporaryDirectory() + "KRWFile-c.log"
            unlink(durable)
            FacetKRWFileSetDurableLog(durable)

            var lines: [String] = []
            lines.append("target=\(controller.targetLine)")
            lines.append("carrier=\(controller.carrierName ?? "none")")

            if self.sandboxMode {
                var failure: NSString?
                let tokens = FacetKRWIssueSandboxTokens(["/", "/private/var"], &failure)
                if let failure {
                    lines.append("tokenFailure=\(failure)")
                }
                lines.append("tokenCount=\(tokens?.count ?? 0)")
                var consumed = 0
                if let tokens {
                    for path in tokens.keys.sorted() {
                        if let token = tokens[path], hd_consume_token(token) >= 0 {
                            consumed += 1
                            lines.append("consumed=\(path)")
                        } else {
                            lines.append("consumeFailed=\(path)")
                        }
                    }
                }
                let rootFD = open("/", O_RDONLY | O_DIRECTORY)
                lines.append("rootOpen=\(rootFD >= 0 ? "ok" : "errno \(errno)")")
                if rootFD >= 0 { close(rootFD) }
                let mobileFD = open("/private/var/mobile", O_RDONLY | O_DIRECTORY)
                lines.append("mobileOpen=\(mobileFD >= 0 ? "ok" : "errno \(errno)")")
                if mobileFD >= 0 { close(mobileFD) }
                if self.fgMode, consumed > 0 {
                    self.testDescriptorWritable { line in
                        lines.append(line)
                        self.append(line)
                    }
                }
                if self.sysMode, consumed > 0 {
                    self.testSystemOverwrite { line in
                        lines.append(line)
                        self.append(line)
                    }
                }
                let rootNames = (try? FileManager.default.contentsOfDirectory(atPath: "/"))?.count ?? -1
                lines.append("rootEntries=\(rootNames)")
                let targets = [
                    "/System/Library/Fonts/Core/SFUI.ttf",
                    "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist",
                    "/private/var/db/com.apple.xpc.launchd/disabled.plist",
                    "/private/var/mobile/Library/Preferences"
                ]
                for target in targets {
                    let rfd = open(target, O_RDONLY)
                    let rdesc = rfd >= 0 ? "ok" : "errno \(errno)"
                    if rfd >= 0 { close(rfd) }
                    let wfd = open(target, O_WRONLY)
                    let wdesc = wfd >= 0 ? "ok" : "errno \(errno)"
                    if wfd >= 0 { close(wfd) }
                    lines.append("path=\(target) read=\(rdesc) write=\(wdesc)")
                }
                let probePath = "/private/var/mobile/.facet_sbx_probe"
                let pfd = open(probePath, O_WRONLY | O_CREAT | O_TRUNC, 0644)
                let pdesc = pfd >= 0 ? "ok" : "errno \(errno)"
                if pfd >= 0 { close(pfd); unlink(probePath) }
                lines.append("mobileWrite=\(pdesc)")

                lines.append("end=\(FacetKRWFileEnd())")
                lines.append("sandboxConsumed=\(consumed)")
                for line in lines { self.append(line) }
                self.finish(lines.joined(separator: "\n"), controller: controller)
                return
            }

            let prepare = FacetKRWFilePrepare()
            lines.append(String(format: "prepare=%d proc=0x%016llx task=0x%016llx",
                                prepare,
                                FacetKRWFileOurProc(),
                                FacetKRWFileOurTask()))
            if prepare != 0 {
                lines.append("error=" + FacetKRWFileLastError())
            } else {
                lines.append("fileEnd=\(FacetKRWFileEnd())")
            }
            for line in lines { self.append(line) }
            self.finish(lines.joined(separator: "\n"), controller: controller)
        }
    }

    private func beginProgressLog() {
        let url = FileManager.default.urls(for: .documentDirectory,
                                          in: .userDomainMask)[0]
            .appendingPathComponent("KRWFile-progress.log")
        progressURL = url
        FileManager.default.createFile(atPath: url.path, contents: nil)
        progressHandle = try? FileHandle(forWritingTo: url)
        _ = try? progressHandle?.seekToEnd()
    }

    /// Opens a root-owned system file read-only, flips FWRITE on its fileglob and
    /// writes the identical bytes back, so the file is unchanged on success.
    private func testDescriptorWritable(report: (String) -> Void) {
        let path = "/private/var/db/com.apple.xpc.launchd/disabled.plist"
        // fd+5 is dereferenced by the read carrier, so keep 8 live copies.
        var copies: [Int32] = []
        for _ in 0..<8 { let f = open(path, O_RDONLY); if f >= 0 { copies.append(f) } }
        var base: Int32 = -1
        if let lowest = copies.min() {
            if (lowest..<lowest + Int32(6)).allSatisfy({ copies.contains($0) }) { base = lowest }
        }
        report("fgOpen=\(copies) base=\(base)")
        guard base >= 0 else { copies.forEach { close($0) }; return }
        let fd = base
        var closeAll = true
        defer { if closeAll { copies.forEach { close($0) } } }
        var st = stat()
        fstat(fd, &st)
        report("fgOwner=\(st.st_uid) mode=\(String(st.st_mode & 0o777, radix: 8)) size=\(st.st_size)")
        guard st.st_uid == 0 else { report("fgSkip=not root owned"); return }
        guard let original = Self.readAll(fd: fd, size: Int(st.st_size)) else {
            report("fgSkip=read failed"); return
        }
        let rc = FacetKRWFileMakeDescriptorWritable(Int32(fd))
        report("fgMakeWritable=\(rc) error=\(FacetKRWFileLastError())")
        guard rc == 0 else { return }
        report("fgStep=writing \(original.count) bytes")
        lseek(fd, 0, SEEK_SET)
        var written = 0
        let ok = original.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            while written < original.count {
                let n = write(fd, base + written, original.count - written)
                if n <= 0 { return false }
                written += n
            }
            return true
        }
        report("fgStep=write returned \(ok) errno \(errno) bytes \(written)")
        fsync(fd)
        report("fgWrite=\(ok ? "ok" : "errno \(errno)") bytes=\(written)")
        let checkFD = open(path, O_RDONLY)
        if checkFD >= 0 {
            let check = Self.readAll(fd: checkFD, size: Int(st.st_size))
            report("fgVerify=\(check == original ? "unchanged" : "DIFFERENT")")
            close(checkFD)
        }
        report("fgStep=restoring FREAD-only before close")
        let restoreRC = FacetKRWFileRestoreDescriptor(Int32(fd))
        report("fgRestore=\(restoreRC) error=\(FacetKRWFileLastError())")
        if restoreRC != 0 {
            // Closing with FWRITE still set would panic on v_writecount.
            report("fgStep=keeping descriptors open (restore failed)")
            closeAll = false
        }
    }

    private static func readAll(fd: Int32, size: Int) -> Data? {
        lseek(fd, 0, SEEK_SET)
        var buffer = [UInt8](repeating: 0, count: size)
        var offset = 0
        while offset < size {
            let n = buffer.withUnsafeMutableBytes { raw in read(fd, raw.baseAddress! + offset, size - offset) }
            if n <= 0 { return nil }
            offset += n
        }
        return Data(buffer)
    }

    private static let durablePath = NSTemporaryDirectory() + "KRWFile-c.log"
    private static var durableFD: Int32 = -1

    /// Written synchronously with fsync so the line survives a kernel panic.
    private func appendDurable(_ line: String) {
        if Self.durableFD < 0 {
            Self.durableFD = open(Self.durablePath, O_WRONLY | O_CREAT | O_APPEND, 0644)
        }
        guard Self.durableFD >= 0, let data = ("swift: " + line + "\n").data(using: .utf8) else { return }
        data.withUnsafeBytes { raw in _ = write(Self.durableFD, raw.baseAddress, raw.count) }
        fsync(Self.durableFD)
    }

    /// End-to-end: the production activation path (KRWAccessManager) and the
    /// real tool backend, writing a root-owned system file with identical bytes.
    /// Read-only: what do the accent .car files really contain right now?
    private func startReadCarTest() {
        KRWAccessManager.shared.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] state in
                guard let self else { return }
                self.append("state=\(state)")
                if state == .sandboxEscaped, !self.managerWriteStarted {
                    self.managerWriteStarted = true
                    for appearance in [CarColorParser.Appearance.dark, .light] {
                        let path = appearance.systemPath
                        if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                           let entries = try? CarColorParser.parse(data) {
                            let line = entries.map { "\($0.name)=\($0.hexString)" }.joined(separator: " ")
                            self.append("\(appearance.rawValue): \(line)")
                        } else {
                            self.append("\(appearance.rawValue): unreadable")
                        }
                    }
                    self.finish("readcar done", controller: TerminusController.shared)
                } else if case .failed = state {
                    self.finish("activation failed", controller: TerminusController.shared)
                }
            }
            .store(in: &cancellables)
        KRWAccessManager.shared.activate()
    }

    /// Does a replaced system font stay in the page cache after the write?
    private func fontProbe() {
        let registry = ToolBackendRegistry.shared
        let target = "/System/Library/Fonts/Core/SFUI.ttf"
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = docs.appendingPathComponent("CustomFonts", isDirectory: true)
        let candidates = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        guard let fontURL = candidates.first(where: { ["ttf", "ttc", "otf"].contains($0.pathExtension.lowercased()) }) else {
            append("no local font imported in Documents"); self.finish("no font", controller: TerminusController.shared); return
        }
        guard let payload = try? Data(contentsOf: fontURL) else {
            self.finish("font unreadable", controller: TerminusController.shared); return
        }
        let magic = payload.prefix(4)
        append("writing \(fontURL.lastPathComponent) \(payload.count) bytes, magic=\(magic.map { String(format: "%02x", $0) }.joined())")
        let result = KRWSystemToolBackend.writeDirectly(payload, to: target)
        append("write=\(result.ok) \(result.message)")
        for dir in ["/private/var/mobile/Library/Caches", "/private/var/mobile/Library", "/private/var/db", "/private/var/Library/Caches", "/System/Library/Fonts", "/System/Library/Fonts/Core"] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
            let hits = names.filter { $0.lowercased().contains("font") || $0.lowercased().contains("coretext") || $0.lowercased().contains("ctfont") }
            append("dir \(dir): \(hits)")
        }
        let f = FileManager.default
        for dir in ["/System/Cryptexes/OS/System/Library/Fonts", "/System/Cryptexes/OS/System/Library/Fonts/Core", "/System/Cryptexes/OS/System/Library/Fonts/CoreAddition"] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
            append("cryptex \(dir): \(names.prefix(12))")
        }
        for dir in ["/System/Library/Fonts/CoreUI", "/System/Library/PrivateFrameworks/FontServices.framework/CorePrivate"] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
            append("fonts \(dir): \(names.filter { $0.lowercased().contains("pingfang") })")
        }
        for p in ["/System/Library/Fonts/CoreUI/PingFang.ttc", "/System/Library/PrivateFrameworks/FontServices.framework/CorePrivate/PingFangUI.ttc", "/System/Library/PrivateFrameworks/FontServices.framework/CorePrivate/PingFang.ttc", "/System/Cryptexes/OS/System/Library/Fonts/Core/SFUI.ttf", "/System/Library/Fonts/Core/SFUI.ttf", "/private/var/mobile/Library/Caches/com.apple.FontRegistry", "/private/var/mobile/Library/Caches/com.apple.CoreText", "/private/var/db/com.apple.FontRegistry", "/System/Library/Fonts/FontRanges.plist", "/System/Library/Fonts/Core/SFUI.ttf"] {
            var st = stat()
            append("stat \(p): \(stat(p, &st) == 0 ? "size=\(st.st_size) uid=\(st.st_uid)" : "none")")
        }
        for delay in [0, 5, 20] {
            if delay > 0 { sleep(UInt32(delay)) }
            let handle = FileHandle(forReadingAtPath: target)
            let head = (try? handle?.read(upToCount: 16)) ?? Data() ?? Data()
            handle?.closeFile()
            append("t+\(delay)s head=\(head.map { String(format: "%02x", $0) }.joined()) matches=\(head.starts(with: magic))")
        }
        self.finish("fontprobe done", controller: TerminusController.shared)
    }

    private func materialResumeProbe() {
        DispatchQueue.main.async {
            let tool = DesktopMaterialTool()
            tool.loadPresetStates {
                let active = MaterialPresetState.activePresetIDs().sorted()
                let summary = "resume completed; activePresetIDs=\(active.joined(separator: ","))"
                self.append(summary)
                self.finish(summary, controller: TerminusController.shared)
            }
        }
    }

    private func materialApplyProbe() {
        let args = ProcessInfo.processInfo.arguments
        var presetID = "clear_switcher_bg"
        if let arg = args.first(where: { $0.hasPrefix("--preset=") }) {
            presetID = String(arg.dropFirst("--preset=".count))
        }
        let wantsRespring = args.contains("--material-respring")
        let wantsPrivateRespring = args.contains("--material-private-respring")
        let allPresets = UIMaterialPresetCatalog.sections.flatMap(\.presets)
        guard let preset = allPresets.first(where: { $0.id == presetID }) else {
            finish("preset \(presetID) not found", controller: TerminusController.shared)
            return
        }
        let registry = ToolBackendRegistry.shared
        var lines: [String] = ["probe start preset=\(preset.id) respring=\(wantsRespring) privateRespring=\(wantsPrivateRespring)"]
        for path in preset.paths {
            guard let current = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                lines.append("\(path): before read failed"); continue
            }
            let beforeDisabled = MaterialPresetState.isDisabled(data: current, path: path, surface: preset.surface)
            lines.append("\(path): before size=\(current.count) disabled=\(beforeDisabled)")
            if !MaterialBackupStore.hasBackup(for: path), !beforeDisabled {
                MaterialBackupStore.saveOriginalIfNeeded(path: path, data: current)
            }
            var replacement: Data?
            if let surface = preset.surface, path.hasSuffix(".materialrecipe") {
                replacement = try? MaterialRecipeBuilder.buildRecipe(
                    for: surface, color: .clear, blurRadius: 0, matchingSize: current.count)
            }
            let data = replacement ?? Data(count: current.count)
            let result = registry.stageOrWrite(data: data, targetPath: path, label: "material-probe-\(preset.id)")
            usleep(200_000)
            let after = (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data()
            let afterDisabled = MaterialPresetState.isDisabled(data: after, path: path, surface: preset.surface)
            lines.append("\(path): write ok=\(result.ok) msg=\(result.message) afterSize=\(after.count) afterDisabled=\(afterDisabled)")
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let childFile = docs.appendingPathComponent("material-child-read.bin")
            try? FileManager.default.removeItem(at: childFile)
            let cmd = "cat '\(path)' > '\(childFile.path)'"
            let childRC = SystemOTATool.runCommand("/bin/sh", ["-c", cmd])
            let childData = (try? Data(contentsOf: childFile)) ?? Data()
            let childDisabled = MaterialPresetState.isDisabled(data: childData, path: path, surface: preset.surface)
            lines.append("\(path): childRead rc=\(childRC) size=\(childData.count) disabled=\(childDisabled)")
        }
        lines.append("activePresetIDs=\(MaterialPresetState.activePresetIDs().sorted().joined(separator: ","))")
        MaterialOperationLog.append("hidden material apply \(preset.id)")
        finish(lines.joined(separator: "\n"), controller: TerminusController.shared)
        if wantsPrivateRespring {
            let rc = FacetTryPrivateRespring(1)
            MaterialOperationLog.append("hidden material probe private respring rc=\(rc)")
            if rc != 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    MaterialOperationLog.append("private respring failed, falling back to NeoSpring")
                    RespringBridge.request()
                }
            }
        } else if wantsRespring {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                MaterialOperationLog.append("hidden material probe requesting respring")
                RespringBridge.request()
            }
        }
    }

    private func materialStateProbe() {
        var lines: [String] = []
        let active = MaterialPresetState.activePresetIDs().sorted()
        lines.append("activePresetIDs=\(active.joined(separator: ","))")
        lines.append("storedMode=\(UserDefaults.standard.string(forKey: "Facet.DesktopMaterial.mode.v2") ?? "(unset)")")
        for section in UIMaterialPresetCatalog.sections {
            for preset in section.presets {
                for path in preset.paths {
                    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                        lines.append("\(preset.id) MISSING \(path)")
                        continue
                    }
                    let zero = data.allSatisfy { $0 == 0 }
                    let transparent = path.hasSuffix(".materialrecipe") && MaterialRecipeBuilder.isTransparentRecipe(data)
                    let disabled = MaterialPresetState.isDisabled(data: data, path: path, surface: preset.surface)
                    lines.append("\(preset.id) size=\(data.count) zero=\(zero) transparent=\(transparent) disabled=\(disabled) path=\(path)")
                }
            }
        }
        let summary = lines.joined(separator: "\n")
        append(summary)
        finish(summary, controller: TerminusController.shared)
    }

    private func fontDaemonKill() {
        let raw = ProcessInfo.processInfo.environment["FACET_KILL_PIDS"] ?? ""
        let pids = raw.split(separator: ",").compactMap { pid_t($0.trimmingCharacters(in: .whitespaces)) }
        append("fontdaemon kill list env=\(raw) parsed=\(pids)")
        for pid in pids {
            let rc = kill(pid, SIGTERM)
            append("fontdaemon kill \(pid) rc=\(rc) errno=\(errno)")
        }
        usleep(2_000_000)
        let check = ProcessInfo.processInfo.environment["FACET_FONTDIAG_AFTER"] == "1"
        if check {
            self.fontDiag()
            return
        }
        self.finish("fontdaemon done", controller: TerminusController.shared)
    }

    private func fontApply() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = docs.appendingPathComponent("CustomFonts", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        guard let fontURL = files.first(where: { $0.lastPathComponent.contains("拼音") })
                ?? files.first(where: { ["ttf", "ttc", "otf"].contains($0.pathExtension.lowercased()) }) else {
            self.finish("fontapply: no font", controller: TerminusController.shared); return
        }
        guard let raw = try? Data(contentsOf: fontURL) else {
            self.finish("fontapply: unreadable", controller: TerminusController.shared); return
        }
        append("fontapply source=\(fontURL.lastPathComponent) bytes=\(raw.count)")
        let sourceUPM = Double(SystemFontPorter.verticalMetrics(raw, sfntOffset: SystemFontPorter.firstFaceOffset(raw))?.unitsPerEm ?? 0)
        for t in [SystemFontTarget.regular, SystemFontTarget.chinese] {
            let boxAscent = sourceUPM > 0 ? t.cachedAscent * sourceUPM / t.originalUPM : 0
            let boxDescent = sourceUPM > 0 ? t.cachedDescent * sourceUPM / t.originalUPM : 0
            var ported: Data?
            if t == .chinese {
                ported = SystemFontPorter.pingFangCollection(
                    from: raw, advanceScale: sourceUPM > 0 ? t.originalUPM / sourceUPM : 1,
                    reflowBox: (boxAscent, boxDescent))
            } else if var p = SystemFontPorter.port(raw, options: t.portOptions(for: raw)) {
                if let laid = SystemFontPorter.layoutPinyinFace(p, boxAscent: boxAscent, boxDescent: boxDescent) { p = laid }
                if sourceUPM > 0 { _ = SystemFontPorter.scaleAdvances(&p, factor: t.originalUPM / sourceUPM) }
                ported = p
            } else { ported = nil }
            guard let ported else {
                append("fontapply \(t.rawValue): port failed"); continue
            }
            let result = KRWSystemToolBackend.writeDirectly(ported, to: t.systemPath)
            append("fontapply \(t.rawValue) ported=\(ported.count) ok=\(result.ok) msg=\(result.message)")
        }
        append("fontapply requesting NeoSpring respring")
        DispatchQueue.main.async { RespringBridge.request() }
        usleep(1_500_000)
        self.finish("fontapply done", controller: TerminusController.shared)
    }

    private func fontDiag() {
        let paths = ["/System/Library/Fonts/Core/SFUI.ttf",
                     "/System/Library/PrivateFrameworks/FontServices.framework/CorePrivate/PingFangUI.ttc"]
        for path in paths {
            let data = try? Data(contentsOf: URL(fileURLWithPath: path))
            var maybeCov = "none"
            if let data, let cov = SystemFontPorter.coverage(data) {
                maybeCov = "latinMissing=\(cov.latinMissing.count) cjkSampleMissing=\(cov.cjkSampleMissing)"
            }
            var metricText = "none"
            if let data {
                let off = SystemFontPorter.firstFaceOffset(data)
                if let m = SystemFontPorter.verticalMetrics(data, sfntOffset: off) {
                    metricText = "upm=\(m.unitsPerEm) hhea=\(m.ascent)/\(m.descent)/\(m.lineGap)"
                }
            }
            append("diag file \(path) bytes=\(data?.count ?? -1) magic=\(data.map { fntMagic($0) } ?? "?") \(maybeCov) \(metricText)")
            let descs = (CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: path) as CFURL) as? [CTFontDescriptor]) ?? []
            append("diag descriptors \(descs.count)")
            for (i, d) in descs.prefix(10).enumerated() {
                let ps = CTFontDescriptorCopyAttribute(d, kCTFontNameAttribute) as? String ?? "?"
                let fam = CTFontDescriptorCopyAttribute(d, kCTFontFamilyNameAttribute) as? String ?? "?"
                append("diag face \(i) ps=\(ps) family=\(fam)")
            }
        }
        for name in [".SFUI-Regular", ".SFUI-Semibold", ".PingFangSC-Regular", ".PingFangSC-Semibold", "PingFangSC-Regular"] {
            let font = CTFontCreateWithName(name as CFString, 17, nil)
            let ps = CTFontCopyPostScriptName(font) as String
            let chars = Array("ABCabc123中文".utf16)
            var glyphs = [CGGlyph](repeating: 0, count: chars.count)
            let ok = CTFontGetGlyphsForCharacters(font, chars, &glyphs, chars.count)
            var advances = [CGSize](repeating: .zero, count: chars.count)
            _ = CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, chars.count)
            let list = zip(chars, advances).map { String(format: "%@:%.1f", String(UnicodeScalar($0.0)!), $0.1.width) }.joined(separator: ",")
            append("diag ctfont request=\(name) resolved=\(ps) ok=\(ok) adv=\(list)")
        }
        func describe(_ label: String, _ font: CTFont) {
            let ps = CTFontCopyPostScriptName(font) as String
            let fam = CTFontCopyFamilyName(font) as String
            let chars = Array("ABCabc123中文".utf16)
            var glyphs = [CGGlyph](repeating: 0, count: chars.count)
            let ok = CTFontGetGlyphsForCharacters(font, chars, &glyphs, chars.count)
            var adv = [CGSize](repeating: .zero, count: chars.count)
            _ = CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &adv, chars.count)
            let list = adv.map { String(format: "%.1f", $0.width) }.joined(separator: ",")
            append("diag \(label) ps=\(ps) family=\(fam) ok=\(ok) asc=\(CTFontGetAscent(font)) desc=\(CTFontGetDescent(font)) adv=\(list)")
        }
        if let f = CTFontCreateUIFontForLanguage(.system, 17, nil) { describe("ui-type-en", f) }
        if let f = CTFontCreateUIFontForLanguage(.system, 17, "zh-Hans" as CFString) { describe("ui-type-zh", f) }
        for path in ["/System/Library/Fonts/Core/SFUI.ttf",
                     "/System/Library/PrivateFrameworks/FontServices.framework/CorePrivate/PingFangUI.ttc"] {
            let ds = (CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: path) as CFURL) as? [CTFontDescriptor]) ?? []
            if let d = ds.first { describe("descriptor \((path as NSString).lastPathComponent)", CTFontCreateWithFontDescriptor(d, 17, nil)) }
        }
        let uf = UIFont.systemFont(ofSize: 17)
        append("diag UIFont name=\(uf.fontName) family=\(uf.familyName) asc=\(uf.ascender) desc=\(uf.descender) lead=\(uf.leading) lineHeight=\(uf.lineHeight)")
        let dirs = ["/private/var/root/Library/Caches", "/private/var/root/Library",
                    "/private/var/root/Library/Preferences", "/private/var/mobile/Library/Caches",
                    "/private/var/mobile/Library/Preferences", "/private/var/db",
                    "/private/var/mobile/Library/Fonts", "/private/var/run"]
        for dir in dirs {
            if let names = try? FileManager.default.contentsOfDirectory(atPath: dir) {
                let hits = names.filter { $0.lowercased().contains("font") || $0.lowercased().contains("gsfont") || $0.contains("CoreText") || $0.contains("Text") }
                append("diag ls \(dir): \(hits.prefix(20)) total=\(names.count)")
            } else {
                append("diag ls \(dir): unreadable")
            }
        }
        for p in ["/private/var/root/Library/Caches/GSFontCache.plist",
                  "/private/var/root/Library/Caches/com.apple.FontRegistry/GSFontCache.plist",
                  "/private/var/mobile/Library/Caches/GSFontCache.plist",
                  "/private/var/mobile/Library/Caches/com.apple.FontRegistry/GSFontCache.plist",
                  "/private/var/db/GSFontCache.plist"] {
            var st = stat()
            append("diag stat \(p): \(stat(p, &st) == 0 ? "size=\(st.st_size)" : "none")")
        }
        for dir in ["/System/Library/LaunchDaemons", "/System/Library/LaunchAgents"] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
            append("diag launchd \(dir): \(names.filter { $0.lowercased().contains("font") })")
        }
        for p in ["/System/Library/LaunchDaemons/com.apple.fontservicesd.plist",
                  "/System/Library/LaunchDaemons/com.apple.fontd.plist",
                  "/System/Library/LaunchAgents/com.apple.fontservicesd.plist",
                  "/private/var/mobile/Library/Preferences/com.apple.fontservicesd.plist"] {
            if let data = try? Data(contentsOf: URL(fileURLWithPath: p)),
               let pl = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                append("diag plist \(p): label=\(pl["Label"] ?? "?") user=\(pl["UserName"] ?? "?") args=\(pl["ProgramArguments"] ?? "?") keys=\(pl.keys.prefix(12))")
            } else { append("diag plist \(p): unreadable") }
        }
        append("diag procs: " + runningProcessList().filter { $0.1.lowercased().contains("font") || $0.1.contains("SpringBoard") || $0.1.contains("Facet") }.map { "\($0.1):\($0.0)/uid\($0.2)" }.joined(separator: " "))
        self.finish("fontdiag done", controller: TerminusController.shared)
    }

    private func runningProcessList() -> [(pid_t, String, uid_t)] {
        typealias ListPids = @convention(c) (UnsafeMutablePointer<pid_t>?, Int32) -> Int32
        typealias ProcName = @convention(c) (pid_t, UnsafeMutablePointer<CChar>?, Int32) -> Int32
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2)
        var handle = defaultHandle
        var listSym = dlsym(defaultHandle, "proc_listallpids")
        var nameSym = dlsym(defaultHandle, "proc_name")
        if listSym == nil || nameSym == nil {
            if let h = dlopen("/usr/lib/libproc.dylib", RTLD_NOW) {
                handle = h
                listSym = dlsym(h, "proc_listallpids")
                nameSym = dlsym(h, "proc_name")
            }
        }
        guard let listSym, let nameSym else {
            append("diag libproc unavailable: \(String(cString: dlerror()))")
            return []
        }
        let list = unsafeBitCast(listSym, to: ListPids.self)
        let nameFn = unsafeBitCast(nameSym, to: ProcName.self)
        var pids = [pid_t](repeating: 0, count: 4096)
        let n = list(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        append("diag proc_listallpids n=\(n) errno=\(errno)")
        guard n > 0 else { return [] }
        var out: [(pid_t, String, uid_t)] = []
        for pid in pids.prefix(Int(n)) where pid > 0 {
            var buf = [CChar](repeating: 0, count: 128)
            let r = nameFn(pid, &buf, 128)
            if r > 0 { out.append((pid, String(cString: buf), 0)) }
        }
        return out
    }

    private func fntMagic(_ data: Data) -> String {
        data.prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    private func startActivationProbe(_ body: @escaping (KRWFileSelfTest) -> Void) {
        KRWAccessManager.shared.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] state in
                guard let self else { return }
                if state == .sandboxEscaped, !self.managerWriteStarted {
                    self.managerWriteStarted = true
                    self.queue.async { body(self) }
                } else if case .failed = state {
                    self.finish("activation failed", controller: TerminusController.shared)
                }
            }
            .store(in: &cancellables)
        KRWAccessManager.shared.activate()
    }

    /// Does an edit of launchd's disabled.plist land, and does it survive?
    private func otaProbe() {
        let registry = ToolBackendRegistry.shared
        let path = SystemOTATool.disabledPlistPath
        var lines: [String] = []
        let wfd = open(path, O_WRONLY)
        lines.append("openW=\(wfd >= 0 ? "ok" : "errno \(errno)")")
        if wfd >= 0 { close(wfd) }
        guard let original = registry.readFile(at: path),
              var plist = try? PropertyListSerialization.propertyList(from: original, options: [], format: nil) as? [String: Any],
              let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0) else {
            self.append("ota: read failed"); self.finish(lines.joined(separator: " | "), controller: TerminusController.shared); return
        }
        let key = "com.huami.facet.probe"
        plist[key] = true
        guard let modified = try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0) else { return }
        let r = registry.stageOrWrite(data: modified, targetPath: path, label: "probe")
        lines.append("write=\(r.ok) \(r.message)")
        for delay in [1, 3, 8, 20] {
            sleep(UInt32(delay))
            let now = registry.readFile(at: path) ?? Data()
            let parsed = (try? PropertyListSerialization.propertyList(from: now, options: [], format: nil)) as? [String: Any]
            lines.append("t+\(delay)s probe=\(parsed?[key] as? Bool ?? false) size=\(now.count)")
        }
        let restore = registry.stageOrWrite(data: original, targetPath: path, label: "restore")
        lines.append("restore=\(restore.ok)")
        self.finish(lines.joined(separator: " | "), controller: TerminusController.shared)
    }

    /// Can a sealed-volume file be extended through an unlocked descriptor,
    /// and shrunk back again? Uses a font nothing renders.
    private func startGrowTest() {
        KRWAccessManager.shared.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] state in
                guard let self else { return }
                if state == .sandboxEscaped, !self.managerWriteStarted {
                    self.managerWriteStarted = true
                    self.growTest()
                } else if case .failed = state {
                    self.finish("activation failed", controller: TerminusController.shared)
                }
            }
            .store(in: &cancellables)
        KRWAccessManager.shared.activate()
    }

    private func growTest() {
        queue.async { [weak self] in
            guard let self else { return }
            let path = "/System/Library/Fonts/Core/SFUIMono.ttf"
            let (handle, err) = KRWUnlockedDescriptor.open(path, system: true)
            guard let handle else {
                self.finish("grow open failed: \(err ?? "")", controller: TerminusController.shared); return
            }
            var lines: [String] = []
            let fd = handle.fd
            var st = stat(); fstat(fd, &st)
            let size = Int(st.st_size)
            lines.append("size=\(size)")
            var byte: UInt8 = 0x42
            let w = pwrite(fd, &byte, 1, off_t(Int64(size + 1)))
            fstat(fd, &st)
            lines.append("pwrite@size+1=\(w) errno=\(w < 0 ? errno : 0) newSize=\(st.st_size)")
            let t = ftruncate(fd, off_t(Int64(size)))
            fstat(fd, &st)
            lines.append("ftruncateBack=\(t) errno=\(t != 0 ? errno : 0) newSize=\(st.st_size)")
            handle.closeAll()
            self.finish(lines.joined(separator: " | "), controller: TerminusController.shared)
        }
    }

    private func startManagerTest() {
        append("manager test: activating KRWAccessManager")
        let durable = NSTemporaryDirectory() + "KRWFile-c.log"
        unlink(durable)
        KRWAccessManager.shared.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] state in
                guard let self else { return }
                self.append("state=\(state) msg=\(KRWAccessManager.shared.lastMessage)")
                if state == .sandboxEscaped, !self.managerWriteStarted {
                    self.managerWriteStarted = true
                    self.managerWriteTest()
                } else if case .failed = state {
                    self.finish("manager failed: \(KRWAccessManager.shared.lastMessage)", controller: TerminusController.shared)
                }
            }
            .store(in: &cancellables)
        KRWAccessManager.shared.activate()
    }

    private func managerWriteTest() {
        queue.async { [weak self] in
            guard let self else { return }
            let registry = ToolBackendRegistry.shared
            let path = "/private/var/db/com.apple.xpc.launchd/disabled.plist"
            guard let original = registry.readFile(at: path) else {
                self.finish("manager read failed (backend=\(registry.displayName))", controller: TerminusController.shared)
                return
            }
            var paddingOK = false
            let grown = KRWSystemToolBackend.padded(original, toSize: original.count + 48)
            paddingOK = (try? PropertyListSerialization.propertyList(from: grown, format: nil)) != nil
            let result = registry.stageOrWrite(data: original, targetPath: path, label: "manager-selftest")
            // Sealed root volume through the production backend as well.
            let fontPath = "/System/Library/Fonts/Core/SFUI.ttf"
            var sealed = "skipped"
            if let font = registry.readFile(at: fontPath) {
                let r = registry.stageOrWrite(data: font, targetPath: fontPath, label: "manager-sealed-selftest")
                sealed = "\(r.ok) \(r.message)"
            }
            self.finish("managerRead=\(original.count) paddingOK=\(paddingOK) managerWrite=\(result.ok) \(result.message) | sealed=\(sealed)", controller: TerminusController.shared)
        }
    }

    /// Sealed /System volume: unlock a system font, map it shared-writable,
    /// write the identical bytes back through the page cache, then restore.
    private func testSystemOverwrite(report: (String) -> Void) {
        let path = "/System/Library/Fonts/Core/SFUI.ttf"
        var copies: [Int32] = []
        for _ in 0..<8 { let f = open(path, O_RDONLY); if f >= 0 { copies.append(f) } }
        guard let lowest = copies.min(),
              (lowest..<lowest + Int32(6)).allSatisfy({ copies.contains($0) }) else {
            report("sysOpen=failed copies=\(copies) errno=\(errno)")
            copies.forEach { close($0) }
            return
        }
        var closeAll = true
        defer { if closeAll { copies.forEach { close($0) } } }
        let fd = lowest
        var st = stat()
        fstat(fd, &st)
        report("sysOpen=\(copies) size=\(st.st_size)")
        let unlockRC = FacetKRWFileUnlockSystemDescriptor(Int32(fd))
        report("sysUnlock=\(unlockRC) error=\(FacetKRWFileLastError())")
        guard unlockRC == 0 else { closeAll = false; return }
        guard let map = mmap(nil, Int(st.st_size), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0),
              map != MAP_FAILED else {
            report("sysMmap=failed errno=\(errno)")
            let rc = FacetKRWFileRestoreSystemDescriptor(Int32(fd))
            report("sysRestore=\(rc)")
            closeAll = rc == 0
            return
        }
        let page = UnsafeRawPointer(map).assumingMemoryBound(to: UInt8.self)
        let before = Data(bytes: page, count: 4096)
        report("sysStep=memcpy identical first page")
        let copy = [UInt8](before)
        copy.withUnsafeBufferPointer { src in _ = memcpy(UnsafeMutableRawPointer(mutating: page), src.baseAddress!, copy.count) }
        let msyncRC = msync(map, Int(st.st_size), MS_SYNC)
        report("sysStep=msync returned \(msyncRC) errno=\(errno)")
        munmap(map, Int(st.st_size))
        let checkFD = open(path, O_RDONLY)
        var verify = "n/a"
        if checkFD >= 0 {
            var buffer = [UInt8](repeating: 0, count: 4096)
            _ = buffer.withUnsafeMutableBytes { raw in read(checkFD, raw.baseAddress!, 4096) }
            verify = Data(buffer) == before ? "unchanged" : "DIFFERENT"
            close(checkFD)
        }
        report("sysVerify=\(verify)")
        let restoreRC = FacetKRWFileRestoreSystemDescriptor(Int32(fd))
        report("sysRestore=\(restoreRC) error=\(FacetKRWFileLastError())")
        if restoreRC != 0 { closeAll = false }
    }

    private func append(_ line: String) {
        logLock.lock()
        defer { logLock.unlock() }
        appendDurable(line)
        output += line + "\n"
        guard let data = (line + "\n").data(using: .utf8) else { return }
        if #available(iOS 13.4, *) {
            try? progressHandle?.write(contentsOf: data)
            try? progressHandle?.synchronize()
        } else {
            progressHandle?.write(data)
        }
        FileHandle.standardError.write(data)
        try? FileHandle.standardError.synchronize()
        NSLog("KRWFileSelfTest: %@", line)
    }

    private func finish(_ status: String, controller: TerminusController) {
        guard !finished else { return }
        finished = true
        append("\n--- status ---\n" + status)
        append("--- terminus logs ---\n" + controller.lines.joined(separator: "\n"))
        logLock.lock()
        let data = Data(output.utf8)
        let finalURL = (progressURL?.deletingLastPathComponent()
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0])
            .appendingPathComponent("KRWFile-selftest.log")
        try? data.write(to: finalURL, options: .atomic)
        try? progressHandle?.close()
        progressHandle = nil
        logLock.unlock()
    }
}
