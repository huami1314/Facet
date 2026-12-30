// SPDX-License-Identifier: GPL-3.0-only
//
//  ClockFontTool.swift
//  Replace the Lock Screen clock font with any font you import. Facet reads the
//  device's real clock font and swaps the digit/colon outlines for the chosen
//  font's, keeping every clock style working. Size and spacing are adjustable;
//  a live preview shows the result. See FacetClockFont / FacetClockFontEngine.
//

import SwiftUI
import CoreText

struct ClockFontTool: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var krwAccess = KRWAccessManager.shared

    @State private var available = false
    @State private var loaded = false
    @State private var busy = false
    @State private var showPicker = false
    @State private var feedback: ToolOperationFeedback?

    // Imported font + tuning
    @State private var fontData: Data?
    @State private var fontName: String = ""
    @State private var scale: Double = 1.0
    @State private var spacing: Double = 1.0
    @State private var previewImage: UIImage?

    @AppStorage("facet.clockfont.pendingRespring") private var pendingRespring = false
    // Apply the same font to the status-bar battery numbers too, so the Lock
    // Screen clock and the battery percentage match in one step.
    @AppStorage("facet.clockfont.alsoBattery") private var alsoBattery = true

    private static let fontTypes = SystemFontTool.fontTypes

    var body: some View {
        KRWAccessGate {
            List {
                Section {
                    Text(L("Replaces the Lock Screen clock digits with a font you import, keeping every clock style working. It does not change the system UI font. The original is backed up; use Restore to revert."))
                        .font(.footnote).foregroundStyle(.secondary)
                }

                if let feedback {
                    Section { ToolFeedbackRow(feedback: feedback) }
                }

                if pendingRespring {
                    Section {
                        Button {
                            pendingRespring = false
                            model.respring()          // same respring as the home page
                        } label: {
                            Label(L("Refresh Lock Screen now (respring)"), systemImage: "arrow.clockwise")
                        }
                        .disabled(busy)
                    }
                }

                if !loaded {
                    Section { HStack { ProgressView(); Text(L("Checking…")).foregroundStyle(.secondary) } }
                } else if !available {
                    Section {
                        Text(L("Could not find the Lock Screen clock font on this device."))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    // Preview
                    Section {
                        ClockPreview(image: previewImage)
                    } header: {
                        Text(L("Preview"))
                    }

                    // Import
                    Section {
                        Button { showPicker = true } label: {
                            Label(fontData == nil ? L("Import a font") : L("Choose a different font"),
                                  systemImage: "textformat")
                        }
                        .disabled(busy)
                        if !fontName.isEmpty {
                            LabeledContent(L("Font"), value: fontName).font(.caption)
                        }
                    }

                    // Tuning
                    if fontData != nil {
                        Section {
                            VStack(alignment: .leading) {
                                HStack { Text(L("Size")); Spacer(); Text(String(format: "%.0f%%", scale * 100)).foregroundStyle(.secondary).font(.caption.monospacedDigit()) }
                                Slider(value: $scale, in: 0.5...1.3, step: 0.01)
                            }
                            VStack(alignment: .leading) {
                                HStack { Text(L("Spacing")); Spacer(); Text(String(format: "%.0f%%", spacing * 100)).foregroundStyle(.secondary).font(.caption.monospacedDigit()) }
                                Slider(value: $spacing, in: 0.6...1.8, step: 0.01)
                            }
                        } header: {
                            Text(L("Adjust"))
                        } footer: {
                            Text(L("Drag to fit. If the clock looks too wide on the Lock Screen, lower Size or Spacing."))
                        }

                        Section {
                            Toggle(L("Also apply to Battery / Status Bar"), isOn: $alsoBattery)
                            Button { apply() } label: {
                                Label(alsoBattery ? L("Apply to Clock & Battery") : L("Apply"),
                                      systemImage: "checkmark.circle")
                            }
                            .disabled(busy)
                        } footer: {
                            Text(L("With this on, the same font is also used for the status-bar battery numbers (its digits are extracted automatically)."))
                        }
                    }

                    if FacetClockFont.hasBackup() {
                        Section {
                            Button(role: .destructive) { restore() } label: {
                                Label(L("Restore original"), systemImage: "arrow.uturn.backward")
                            }
                            .disabled(busy)
                        }
                    }
                }
            }
            .task { await load() }
        }
        .navigationTitle(L("Lock Screen Clock Font"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if busy { ProgressView().controlSize(.large) } }
        .sheet(isPresented: $showPicker) {
            FontCopyDocumentPicker(types: Self.fontTypes) { urls in
                showPicker = false
                guard let url = urls.first else { return }
                importFont(url)
            }
            .ignoresSafeArea()
        }
        .onChange(of: scale) { _ in refreshPreview() }
        .onChange(of: spacing) { _ in refreshPreview() }
    }

    private func load() async {
        guard !loaded else { return }
        let found = await Task.detached(priority: .userInitiated) { FacetClockFont.locate() }.value
        available = (found != nil)
        loaded = true
    }

    private func importFont(_ url: URL) {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            feedback = ToolOperationFeedback(kind: .error, title: L("Could not read the font"))
            return
        }
        fontData = data
        fontName = url.deletingPathExtension().lastPathComponent
        feedback = nil
        refreshPreview()
    }

    private func refreshPreview() {
        guard let data = fontData else { previewImage = nil; return }
        let sc = scale, sp = spacing
        Task { @MainActor in
            let img = await Task.detached(priority: .userInitiated) {
                ClockPreview.render(fontData: data, scale: sc, spacing: sp)
            }.value
            previewImage = img
        }
    }

    private func apply() {
        guard !busy, let data = fontData else { return }
        guard krwAccess.isActive else {
            krwAccess.activate()
            feedback = ToolOperationFeedback(
                kind: .warning,
                title: L("System access is still starting"),
                detail: L("Activating system file access; try again when it is active."))
            return
        }
        busy = true; feedback = nil
        let sc = scale, sp = spacing
        let doBattery = alsoBattery
        Task { @MainActor in
            let outcome = await Task.detached(priority: .userInitiated) {
                () -> (clock: FacetClockFont.ApplyResult, batteryTried: Bool, batteryOK: Bool, batteryMsg: String?) in
                let clock = FacetClockFont.apply(fontData: data, scale: sc, spacing: sp)
                guard doBattery, clock.ok else { return (clock, false, true, nil) }
                // Reuse the system-font pipeline: subset the font to Latin and
                // patch it onto the original status-bar font, then write it.
                guard let battery = try? SystemFontTool.prepareFontData(raw: data, for: .battery).get() else {
                    return (clock, true, false, "could not build the battery font")
                }
                let w = ToolBackendRegistry.shared.stageOrWrite(
                    data: battery, targetPath: SystemFontTarget.battery.systemPath,
                    label: "clock-battery")
                return (clock, true, w.ok, w.ok ? nil : w.message)
            }.value
            busy = false
            if !outcome.clock.ok {
                feedback = ToolOperationFeedback(
                    kind: .error,
                    title: L("Could not apply clock font"),
                    technicalDetails: outcome.clock.message)
            } else if outcome.batteryTried && !outcome.batteryOK {
                pendingRespring = true
                feedback = ToolOperationFeedback(
                    kind: .warning,
                    title: L("Clock font applied; battery font failed"),
                    detail: L("The Lock Screen clock was updated, but the battery font could not be applied."),
                    technicalDetails: outcome.batteryMsg)
            } else {
                pendingRespring = true
                feedback = ToolOperationFeedback(
                    kind: .success,
                    title: outcome.batteryTried ? L("Clock & battery font applied") : L("Clock font applied"),
                    detail: L("Tap Refresh Lock Screen to see it. If it does not update, reboot."))
            }
        }
    }

    private func restore() {
        guard !busy else { return }
        busy = true; feedback = nil
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) { FacetClockFont.restore() }.value
            busy = false
            if result.ok { pendingRespring = true }
            feedback = ToolOperationFeedback(
                kind: result.ok ? .success : .error,
                title: result.ok ? L("Clock font restored") : L("Could not restore clock font"),
                technicalDetails: result.ok ? nil : result.message)
        }
    }
}

/// Lock-screen-style time preview rendered from the imported font.
private struct ClockPreview: View {
    let image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16)
                .fill(LinearGradient(colors: [Color(white: 0.22), Color(white: 0.10)],
                                     startPoint: .top, endPoint: .bottom))
            if let image {
                Image(uiImage: image).resizable().scaledToFit().padding(12)
            } else {
                Text(L("Import a font to preview")).foregroundStyle(.secondary).font(.footnote)
            }
        }
        .frame(height: 120)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    /// Renders "HH:mm" with the imported font. Size scales with `scale`; `spacing`
    /// adds tracking — a close proxy of the on-clock result.
    static func render(fontData: Data, scale: Double, spacing: Double) -> UIImage? {
        guard let descs = CTFontManagerCreateFontDescriptorsFromData(fontData as CFData) as? [CTFontDescriptor],
              let d0 = descs.first else { return nil }
        let base: CGFloat = 92
        let font = CTFontCreateWithFontDescriptor(d0, base * CGFloat(scale), nil)
        let fmt = DateFormatter(); fmt.dateFormat = "HH:mm"
        let text = fmt.string(from: Date())
        let kern = (spacing - 1.0) * 16
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: UIColor.white,
            .kern: kern,
        ]
        let ns = NSAttributedString(string: text, attributes: attrs)
        let ts = ns.size()
        let size = CGSize(width: max(ts.width + 40, 240), height: max(ts.height + 24, 120))
        let r = UIGraphicsImageRenderer(size: size)
        return r.image { _ in
            ns.draw(at: CGPoint(x: (size.width - ts.width) / 2, y: (size.height - ts.height) / 2))
        }
    }
}
