// SPDX-License-Identifier: GPL-3.0-only
//
//  WeTypeSkinTool.swift
//  微信输入法键盘皮肤：实时预览 + 原地覆盖 wxkb_plugin.appex 的配色 / 图标 / 主题包。
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct WeTypeSkinTool: View {
    @ObservedObject private var krwAccess = KRWAccessManager.shared
    @EnvironmentObject private var model: AppModel
    /// The phone's current light/dark mode, used as the default editing
    /// appearance on first open.
    @Environment(\.colorScheme) private var systemScheme

    private let store = WeTypeSkinStore.shared

    @State private var snapshot: WeTypeSkinStore.Snapshot?
    @State private var proposed = WeTypeStyleColors()
    @State private var editingDark = false
    @State private var didSyncScheme = false
    @State private var busy = false
    @State private var feedback: ToolOperationFeedback?

    // Pending file imports.
    @State private var iconTarget: WeTypeSkinFile?
    @State private var importingIcon = false
    @State private var importingPackage = false
    @State private var confirmRestore = false
    @State private var savedThemes: [WeTypeSkinStore.SavedTheme] = []

    var body: some View {
        KRWAccessGate {
            List {
                statusSection
                if let snapshot, snapshot.located {
                    appearanceSection
                    previewSection
                    if snapshot.colors != nil { colorSection }
                    packageSection
                    themesSection
                    iconSection(snapshot)
                    backupSection(snapshot)
                }
                if let feedback {
                    Section { ToolFeedbackRow(feedback: feedback) }
                }
            }
        }
        .navigationTitle(L("WeType Input Method Skin"))
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .overlay { if busy { ProgressView().controlSize(.large) } }
        .task { await refresh() }
        .onAppear {
            // Default the editor/preview to the phone's current appearance.
            if !didSyncScheme { editingDark = (systemScheme == .dark); didSyncScheme = true }
        }
        .onChange(of: krwAccess.isActive) { active in
            if active { Task { await refresh() } }
        }
        // asCopy copies the chosen file into a container Facet owns, so the bytes
        // are readable without a security-scoped bookmark — the plain .fileImporter
        // leaves non-copied files unselectable/greyed out.
        .sheet(isPresented: $importingIcon) {
            CopyDocumentPicker(types: [.png]) { handleIconPick($0) }
                .ignoresSafeArea()
        }
        .sheet(isPresented: $importingPackage) {
            CopyDocumentPicker(types: [.zip]) { handlePackagePick($0) }
                .ignoresSafeArea()
        }
        // .alert (not .confirmationDialog): on larger iPhones the dialog renders
        // as a popover and its anchor drifts onto a random list row. An alert is
        // always centered.
        .alert(L("Restore original skin"), isPresented: $confirmRestore) {
            Button(L("Restore original skin"), role: .destructive) { restore() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Write the backed-up original files back into the plug-in."))
        }
    }

    // MARK: Sections

    @ViewBuilder private var statusSection: some View {
        Section {
            if let snapshot, snapshot.located {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("WeType input method plug-in located"))
                        if let v = snapshot.version {
                            Text("WeType \(v)").font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                } icon: { Image(systemName: "keyboard").foregroundStyle(.green) }
            } else {
                Label(L("WeType input method plug-in was not found. Open the WeType keyboard once, then check again."),
                      systemImage: "questionmark.folder")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(L("Only existing files inside the plug-in are overwritten in place. Originals are backed up before the first change."))
        }
    }

    /// Top light/dark switcher. WeType stores both appearances as paired
    /// `light,dark` values in style.ini, so this drives both the editor and the
    /// preview; applying always writes both halves of each pair.
    @ViewBuilder private var appearanceSection: some View {
        Section {
            Picker(L("Appearance"), selection: $editingDark) {
                Text(L("Light")).tag(false)
                Text(L("Dark")).tag(true)
            }
            .pickerStyle(.segmented)
        } footer: {
            Text(L("Switch which appearance the editor and preview show."))
        }
    }

    @ViewBuilder private var previewSection: some View {
        Section(L("Preview")) {
            WeTypeKeyboardPreview(colors: proposed, dark: editingDark)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
        }
    }

    @ViewBuilder private var colorSection: some View {
        Section {
            colorRow(L("Key background"), pair: $proposed.normalBG)
            colorRow(L("Text color"), pair: $proposed.normalText)
            colorRow(L("Function key"), pair: $proposed.functionBG)
            accentRow(L("Send key"))
            Button {
                applyColors()
            } label: {
                Label(L("Apply colors"), systemImage: "paintpalette")
            }
            .disabled(!krwAccess.isActive)
        } header: {
            Text(L("Colors"))
        } footer: {
            Text(L("Light and dark values are edited separately. Edits are length-preserving so the file is never enlarged."))
        }
    }

    @ViewBuilder private func iconSection(_ snapshot: WeTypeSkinStore.Snapshot) -> some View {
        if !snapshot.icons.isEmpty {
            Section {
                ForEach(snapshot.icons) { icon in
                    HStack(spacing: 12) {
                        WeTypeIconThumb(path: icon.path)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(displayName(icon.name)).font(.body)
                            Text("\(icon.size) B").font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button(L("Replace")) {
                            iconTarget = icon
                            importingIcon = true
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                        .disabled(!krwAccess.isActive)
                    }
                }
            } header: {
                Text(L("Icons"))
            } footer: {
                Text(L("The replacement PNG must be the same size or smaller than the original. Keep the same pixel dimensions for best results."))
            }
        }
    }

    @ViewBuilder private var packageSection: some View {
        Section {
            Button {
                importingPackage = true
            } label: {
                Label(L("Import skin package (.zip)"), systemImage: "shippingbox")
            }
            .disabled(!krwAccess.isActive)
        } header: {
            Text(L("Theme package"))
        } footer: {
            Text(L("Each file in the archive whose name matches an existing plug-in file is overwritten. Nothing new is created."))
        }
    }

    @ViewBuilder private func backupSection(_ snapshot: WeTypeSkinStore.Snapshot) -> some View {
        Section {
            Button {
                model.respring()
            } label: {
                Label(L("Reload keyboard (respring)"), systemImage: "arrow.clockwise")
            }
            if snapshot.hasBackup {
                Button(role: .destructive) {
                    confirmRestore = true
                } label: {
                    Label(L("Restore original skin"), systemImage: "arrow.uturn.backward")
                }
                .disabled(!krwAccess.isActive)
            }
        } footer: {
            Text(L("After applying a skin, switch keyboards or respring so the WeType keyboard extension reloads."))
        }
    }

    // MARK: Color rows

    private func colorRow(_ title: String, pair: Binding<WeTypeStyleColors.Pair?>) -> some View {
        let dark = editingDark
        return ColorPicker(title, selection: Binding(
            get: { Color(hex: dark ? pair.wrappedValue?.dark : pair.wrappedValue?.light) ?? .gray },
            set: { newColor in
                let hex = newColor.hexRGB
                guard var p = pair.wrappedValue else { return }
                if dark { p.dark = hex } else { p.light = hex }
                pair.wrappedValue = p
            }), supportsOpacity: false)
    }

    private func accentRow(_ title: String) -> some View {
        ColorPicker(title, selection: Binding(
            get: { Color(hex: proposed.accent) ?? .green },
            set: { proposed.accent = $0.hexRGB }), supportsOpacity: false)
    }

    // MARK: Actions

    private func refresh() async {
        let snap = await Task.detached { WeTypeSkinStore.shared.inspect() }.value
        await MainActor.run {
            snapshot = snap
            if let colors = snap.colors { proposed = colors }
            savedThemes = store.savedThemes()
        }
    }

    private func applyColors() {
        perform(L("Colors applied")) { try store.applyColors(proposed) }
    }

    private func handleIconPick(_ url: URL?) {
        importingIcon = false
        guard let target = iconTarget else { return }
        iconTarget = nil
        guard let url else { return }
        perform(L("Icon replaced")) {
            let data = try Data(contentsOf: url)
            return try store.applyIcon(pngData: data, to: target.path)
        }
    }

    private func handlePackagePick(_ url: URL?) {
        importingPackage = false
        guard let url else { return }
        // Keep a copy in the theme library so it can be switched back to later.
        store.saveThemeCopy(of: url)
        savedThemes = store.savedThemes()
        applyPackage(at: url)
    }

    private func applyPackage(at url: URL) {
        perform(L("Skin package applied")) {
            let (applied, skipped) = try store.importPackage(at: url)
            if !skipped.isEmpty {
                throw WeTypeSkinInfo.partial(applied: applied, skipped: skipped)
            }
            return applied
        }
    }

    @ViewBuilder private var themesSection: some View {
        if !savedThemes.isEmpty {
            Section {
                ForEach(savedThemes) { theme in
                    Button {
                        applyPackage(at: theme.url)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "paintpalette")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(theme.name).foregroundStyle(.primary).lineLimit(1)
                                Text(ByteCountFormatter.string(fromByteCount: Int64(theme.size), countStyle: .file))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.down.circle").foregroundStyle(.tint)
                        }
                    }
                    .disabled(busy || !krwAccess.isActive)
                    .swipeActions {
                        Button(role: .destructive) {
                            store.deleteSavedTheme(theme)
                            savedThemes = store.savedThemes()
                        } label: { Label(L("Delete"), systemImage: "trash") }
                    }
                }
            } header: {
                Text(L("Saved themes"))
            } footer: {
                Text(L("Imported theme packages are kept here. Tap one to re-apply it; swipe left to delete."))
            }
        }
    }

    private func restore() {
        perform(L("Original skin restored")) { try store.restore() }
    }

    /// Runs `work` off the main thread, then refreshes and shows feedback.
    private func perform(_ successTitle: String, _ work: @escaping () throws -> Int) {
        busy = true
        feedback = nil
        Task { @MainActor in
            let outcome: Result<Int, Error> = await Task.detached(priority: .userInitiated) {
                do { return .success(try work()) } catch { return .failure(error) }
            }.value
            switch outcome {
            case .success(let count):
                feedback = ToolOperationFeedback(kind: .success, title: successTitle,
                                                 detail: L("Files written") + ": \(count)")
            case .failure(let info as WeTypeSkinInfo):
                feedback = info.feedback(successTitle)
            case .failure(let error):
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                feedback = ToolOperationFeedback(kind: .error, title: L("Keyboard skin operation failed."),
                                                 detail: message)
            }
            busy = false
            await refresh()
        }
    }

    private func displayName(_ file: String) -> String {
        file.replacingOccurrences(of: "@2x.png", with: "")
            .replacingOccurrences(of: "icon_keys_", with: "")
            .replacingOccurrences(of: "icon_", with: "")
    }
}

/// Carries a partial-success outcome through the throwing `perform` closure.
private enum WeTypeSkinInfo: Error {
    case partial(applied: Int, skipped: [String])

    func feedback(_ title: String) -> ToolOperationFeedback {
        switch self {
        case let .partial(applied, skipped):
            return ToolOperationFeedback(
                kind: .warning, title: title,
                detail: L("Applied") + ": \(applied) · " + L("Skipped") + ": \(skipped.count)",
                technicalDetails: skipped.joined(separator: "\n"))
        }
    }
}

// MARK: - Live keyboard preview

/// A compact mock of the real WeType (微信输入法) keyboard: toolbar row with the
/// logo + clipboard/handwriting/AI/繁/collapse buttons, three letter rows with
/// number and symbol sub-labels, and the WeType function row (123, comma,
/// space+mic, 中/英, 换行) over a globe/mic accessory row.
private struct WeTypeKeyboardPreview: View {
    let colors: WeTypeStyleColors
    var dark: Bool = false

    private func val(_ pair: WeTypeStyleColors.Pair?) -> String? { dark ? pair?.dark : pair?.light }
    private var keyBG: Color { Color(hex: val(colors.normalBG)) ?? Color(white: dark ? 0.26 : 1.0) }
    private var textColor: Color { Color(hex: val(colors.normalText)) ?? (dark ? .white : .black) }
    private var funcBG: Color { Color(hex: val(colors.functionBG)) ?? Color(white: dark ? 0.16 : 0.78) }
    private var accent: Color { Color(hex: colors.accent) ?? Color(red: 0.03, green: 0.76, blue: 0.38) }
    private var panelBG: Color { Color(white: dark ? 0.09 : 0.85) }
    private var subColor: Color { textColor.opacity(0.5) }

    private let letters = ["QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM"]
    private let subs = ["1234567890", "-/:;()~\u{201C}\u{201D}", "@.#`?!\u{2026}"]

    var body: some View {
        VStack(spacing: 6) {
            toolbar
            ForEach(Array(letters.enumerated()), id: \.offset) { idx, row in
                HStack(spacing: 4) {
                    if idx == 2 { funcKey("shift", image: "shift.fill") }
                    ForEach(Array(row.enumerated()), id: \.offset) { i, ch in
                        letterKey(String(ch), sub: subLabel(idx, i))
                    }
                    if idx == 2 { funcKey("del", image: "delete.left.fill") }
                }
            }
            HStack(spacing: 4) {
                funcKey("123", text: "123")
                letterKey("，", sub: "。")
                spaceKey
                funcKey("zhen", text: "中/英")
                RoundedRectangle(cornerRadius: 5).fill(accent)
                    .overlay(Text(L("return")).font(.system(size: 11)).foregroundStyle(.white))
                    .frame(width: 50, height: 32)
            }
            HStack {
                Image(systemName: "globe").font(.system(size: 13)).foregroundStyle(textColor)
                Spacer()
                Image(systemName: "mic").font(.system(size: 13)).foregroundStyle(textColor)
            }
            .padding(.horizontal, 6)
        }
        .padding(8)
        .background(panelBG)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // Toolbar circles follow the key background so they are white in light mode
    // and dark in dark mode, instead of a hardcoded white that looks wrong on
    // the dark keyboard.
    private var toolBG: Color { keyBG }

    private var toolbar: some View {
        HStack(spacing: 6) {
            Circle().fill(toolBG)
                .overlay(Image(systemName: "p.circle.fill").font(.system(size: 15)).foregroundStyle(accent))
                .frame(width: 26, height: 26)
            Spacer()
            ForEach(["doc.on.clipboard", "hand.draw", "sparkles"], id: \.self) { toolCircle($0) }
            Circle().fill(toolBG)
                .overlay(Text("繁").font(.system(size: 12)).foregroundStyle(textColor))
                .frame(width: 26, height: 26)
            toolCircle("chevron.down")
        }
    }

    private func toolCircle(_ image: String) -> some View {
        Circle().fill(toolBG)
            .overlay(Image(systemName: image).font(.system(size: 12)).foregroundStyle(textColor.opacity(0.8)))
            .frame(width: 26, height: 26)
    }

    private func subLabel(_ row: Int, _ i: Int) -> String {
        let s = Array(subs[row])
        return i < s.count ? String(s[i]) : ""
    }

    private func letterKey(_ label: String, sub: String) -> some View {
        RoundedRectangle(cornerRadius: 5).fill(keyBG)
            .overlay(alignment: .top) {
                if !sub.isEmpty {
                    Text(sub).font(.system(size: 7)).foregroundStyle(subColor).padding(.top, 2)
                }
            }
            .overlay(Text(label).font(.system(size: 13)).foregroundStyle(textColor))
            .frame(maxWidth: .infinity)
            .frame(height: 34)
    }

    private var spaceKey: some View {
        RoundedRectangle(cornerRadius: 5).fill(keyBG)
            .overlay(Image(systemName: "mic").font(.system(size: 11)).foregroundStyle(textColor.opacity(0.6)))
            .frame(maxWidth: .infinity).frame(height: 32)
    }

    private func funcKey(_ id: String, image: String) -> some View {
        RoundedRectangle(cornerRadius: 5).fill(funcBG)
            .overlay(Image(systemName: image).font(.system(size: 12)).foregroundStyle(textColor))
            .frame(width: 30, height: 34)
    }
    private func funcKey(_ id: String, text: String) -> some View {
        RoundedRectangle(cornerRadius: 5).fill(funcBG)
            .overlay(Text(text).font(.system(size: 11)).foregroundStyle(textColor))
            .frame(width: 40, height: 32)
    }
}

private struct WeTypeIconThumb: View {
    let path: String
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.9))
                    .overlay(Image(systemName: "photo").foregroundStyle(.secondary).font(.caption))
            }
        }
        .frame(width: 34, height: 34)
        .background(Color(white: 0.85))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .task {
            let data = await Task.detached { ToolBackendRegistry.shared.readFile(at: path) }.value
            if let data, let img = UIImage(data: data) { await MainActor.run { image = img } }
        }
    }
}

// MARK: - Color <-> hex

extension Color {
    /// Parses `#RRGGBB` or `#RRGGBBAA`.
    init?(hex: String?) {
        guard var hex, hex.hasPrefix("#") else { return nil }
        hex.removeFirst()
        guard hex.count == 6 || hex.count == 8, let value = UInt64(hex, radix: 16) else { return nil }
        let r, g, b, a: Double
        if hex.count == 8 {
            r = Double((value >> 24) & 0xFF) / 255
            g = Double((value >> 16) & 0xFF) / 255
            b = Double((value >> 8) & 0xFF) / 255
            a = Double(value & 0xFF) / 255
        } else {
            r = Double((value >> 16) & 0xFF) / 255
            g = Double((value >> 8) & 0xFF) / 255
            b = Double(value & 0xFF) / 255
            a = 1
        }
        self = Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    /// Serializes to `#RRGGBB` (opaque).
    var hexRGB: String {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        func c(_ v: CGFloat) -> Int { max(0, min(255, Int((v * 255).rounded()))) }
        return String(format: "#%02X%02X%02X", c(r), c(g), c(b))
    }
}

// MARK: - asCopy document picker

/// Wraps `UIDocumentPickerViewController` in copy mode. `asCopy: true` copies the
/// chosen file into a container Facet owns, so its bytes are readable without a
/// security-scoped bookmark — the plain SwiftUI `.fileImporter` leaves
/// non-owned files unselectable (greyed out) on iOS.
private struct CopyDocumentPicker: UIViewControllerRepresentable {
    let types: [UTType]
    let onPick: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: (URL?) -> Void
        private var done = false
        init(onPick: @escaping (URL?) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !done else { return }
            done = true
            onPick(urls.first)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            guard !done else { return }
            done = true
            onPick(nil)
        }
    }
}
