// SPDX-License-Identifier: GPL-3.0-only
//
//  ToolsView.swift
//  The Tools home: one row per tool.
//

import SwiftUI

struct ToolsView: View {
    @EnvironmentObject private var model: AppModel
    /// The kernel-dependent tools stay locked until Terminus kernel read/write
    /// is ready, so entering them never triggers a cold, memory-heavy init
    /// (KASLR) on page appearance — the user initializes deliberately from the
    /// Kernel console first.
    @ObservedObject private var terminus = TerminusController.shared

    private var krwReady: Bool { terminus.phase == .ready }

    // Each section's rows, sorted by localized title length (short → long) at render time.
    private var systemTools: [ToolEntry] {
        var entries: [ToolEntry] = [
            ToolEntry(icon: "dot.radiowaves.left.and.right",
                      title: L("AirDrop"),
                      detail: L("Keep “Everyone” permanently without 10-min limit"),
                      destination: AnyView(AirDropTool())),
            ToolEntry(icon: "applewatch.radiowaves.left.and.right",
                      title: L("Watch Pairing"),
                      detail: L("Unlock cross-version watchOS & legacy Watch pairing"),
                      destination: AnyView(WatchPairingTool())),
            ToolEntry(icon: "drop.halffull",
                      title: L("Liquid Glass"),
                      detail: L("Per-surface rim highlights, glass Dock & legacy apps"),
                      destination: AnyView(LiquidGlassTool())),
            ToolEntry(icon: "car.fill",
                      title: L("CarPlay Wallpaper"),
                      detail: L("Replace CarPlay Dark & Light wallpapers"),
                      destination: AnyView(CarPlayWallpaperTool())),
            ToolEntry(icon: "circle.grid.3x3.fill",
                      title: L("Passcode Theme"),
                      detail: L("Customize system passcode key artwork"),
                      destination: AnyView(LockScreenTool(refreshSpringBoard: { model.respring() }))),
            ToolEntry(icon: "square.grid.2x2",
                      title: L("Custom App Icons"),
                      detail: L("Replace icons & auto-hide originals"),
                      destination: AnyView(IconThemeTool())),
            ToolEntry(icon: "sparkles",
                      title: L("AI Home Organizer"),
                      detail: L("AI grouping, sorting & layout snapshots"),
                      destination: AnyView(HomeOrganizerTool())),
            ToolEntry(icon: "app.badge",
                      title: L("App Badges"),
                      detail: L("Customize or clear Home Screen red badges"),
                      destination: AnyView(BadgeTool())),
            ToolEntry(icon: "cellularbars",
                      title: L("Status Bar"),
                      detail: L("Carrier, battery and bars (dual-SIM)"),
                      destination: AnyView(StatusBarTool())),
            ToolEntry(icon: "speedometer",
                      title: L("Status Bar Widgets"),
                      detail: L("Helium overlay: time, network, battery, weather"),
                      destination: AnyView(HeliumToolView())),
            ToolEntry(icon: "camera.aperture",
                      title: L("Camera"),
                      detail: L("Hidden camera switches"),
                      destination: AnyView(SpringBoardTool(domains: [.camera], titleKey: "Camera"))),
            ToolEntry(icon: "slider.horizontal.3",
                      title: L("System Tweaks"),
                      detail: L("Hidden preference toggles"),
                      destination: AnyView(SpringBoardTool(domains: [.springboard, .globalPreferences, .coreAnimation, .pasteboard, .accessibility, .safari, .softwareUpdateServices, .mobileSoftwareUpdate, .coreMotion, .chronod], titleKey: "System Tweaks"))),
            ToolEntry(icon: "waveform",
                      title: L("Call Recording Tones"),
                      detail: L("Silence the disclosure beeps"),
                      destination: AnyView(CallToneTool())),
        ]
        // When KRW is ready, the real (Assets.car) icon tool is available, so
        // hide the legacy WebClip/bookmark-based "Custom App Icons" entry.
        if krwReady {
            entries.removeAll { $0.title == L("Custom App Icons") }
        }
        return ToolEntry.sortedByTitle(entries)
    }

    private var utilityTools: [ToolEntry] {
        ToolEntry.sortedByTitle([
            ToolEntry(icon: "arrow.clockwise",
                      title: L("Refresh SpringBoard"),
                      detail: L("Reload the home screen to apply system changes"),
                      action: { model.respring() }),
            ToolEntry(icon: "arrow.left.arrow.right",
                      title: L("Transfer settings"),
                      detail: L("Import or export settings and presets"),
                      destination: AnyView(SettingsTransfer())),
            ToolEntry(icon: "terminal",
                      title: L("Session Log"),
                      detail: L("What each operation did"),
                      destination: AnyView(LogView())),
        ])
    }

    private var previewSystemTools: [ToolEntry] {
        [
            ToolEntry(icon: "textformat",
                      title: L("System Font Replacement"),
                      detail: L("Replace system fonts and Emoji"),
                      destination: AnyView(SystemFontTool())),
            // System OTA Updates removed from the list: the block is ineffective
            // on iOS 27 (wrong/managed-prefs path, cannot kill root daemons),
            // which is the only platform where Facet's KRW runs. SystemOTATool
            // is kept in the codebase for reference.
            ToolEntry(icon: "paintpalette",
                      title: L("System Accent Color"),
                      detail: L("Edit global system blue/green/red accent colors in place"),
                      destination: AnyView(SystemAccentColorTool())),
            ToolEntry(icon: "folder",
                      title: L("Root File Browser"),
                      detail: L("Browse, inspect and export system root files"),
                      destination: AnyView(RootFileBrowserTool())),
            ToolEntry(icon: "paintbrush",
                      title: L("Desktop Material & UI Presets"),
                      detail: L("Dock/Folder tinting, blur and clean UI presets"),
                      destination: AnyView(DesktopMaterialTool())),
            ToolEntry(icon: "syringe",
                      title: L("SpringBoard RemoteCall"),
                      detail: L("Status bar, icons, dock, grid and debug overlay"),
                      destination: AnyView(RemoteCallTool())),
            ToolEntry(icon: "list.bullet.rectangle.portrait",
                      title: L("SpringBoard Plists & Hidden Settings"),
                      detail: L("Open hidden SpringBoard plists and toggles"),
                      destination: AnyView(HiddenSpringBoardTool())),
            ToolEntry(icon: "keyboard",
                      title: L("WeType Input Method Skin"),
                      detail: L("Recolor keys (light/dark), replace icons & import skin packages"),
                      destination: AnyView(WeTypeSkinTool())),
            ToolEntry(icon: "app.gift",
                      title: L("Modify App Icon"),
                      detail: L("Rebuild an app's Assets.car icon (diagnostics)"),
                      destination: AnyView(CarIconTool())),
            ToolEntry(icon: "clock",
                      title: L("Lock Screen Clock Font"),
                      detail: L("Give the Lock Screen clock its own custom font"),
                      destination: AnyView(ClockFontTool())),
        ]
    }

    var body: some View {
        List {
            // Terminus kernel read/write only exists on iOS 27+. On earlier
            // systems there is nothing to initialize, so the whole KRW toolset
            // is hidden rather than shown as permanently un-initializable.
            if #available(iOS 27.0, *) {
                Section(L("System Utilities")) {
                    NavigationLink {
                        KernelConsole()
                    } label: {
                        ToolRow(icon: "terminal",
                                title: L("Kernel console"),
                                detail: L("Terminus kernel read/write, KASLR status and events"))
                    }

                    ForEach(previewSystemTools) { tool in
                        gatedToolRow(tool)
                    }
                }
            }

            Section(L("Wallet")) {
                NavigationLink {
                    WalletCardTool()
                } label: {
                    ToolRow(icon: "creditcard",
                            title: L("Wallet Card Face"),
                            detail: L("Replace pass artwork"))
                }
            }

            Section(L("System")) {
                ForEach(systemTools) { tool in
                    toolRow(tool)
                }
            }

            Section {
                ForEach(utilityTools) { tool in
                    toolRow(tool)
                }
            }
        }
        .navigationTitle(Brand.name)
    }

    /// A kernel-dependent tool row: navigable only once Terminus KRW is ready;
    /// otherwise shown disabled with a lock and a hint to initialize first.
    @ViewBuilder
    private func gatedToolRow(_ tool: ToolEntry) -> some View {
        if krwReady {
            toolRow(tool)
        } else {
            HStack(spacing: 14) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .facetGlassSurface(cornerRadius: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tool.title).font(.body).foregroundStyle(.secondary)
                    Text(L("Initialize kernel read/write in the Kernel console first."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func toolRow(_ tool: ToolEntry) -> some View {
        if let destination = tool.destination {
            NavigationLink {
                destination
            } label: {
                ToolRow(icon: tool.icon, title: tool.title, detail: tool.detail)
            }
        } else if let action = tool.action {
            Button(action: action) {
                ToolRow(icon: tool.icon, title: tool.title, detail: tool.detail)
            }
        }
    }
}

/// One tool row's data; sorted by title length within its section.
private struct ToolEntry: Identifiable {
    let id = UUID()
    let icon: String
    let title: String
    let detail: String
    var destination: AnyView?
    var action: (() -> Void)?

    init(icon: String, title: String, detail: String, destination: AnyView? = nil, action: (() -> Void)? = nil) {
        self.icon = icon
        self.title = title
        self.detail = detail
        self.destination = destination
        self.action = action
    }

    /// Short → long by the title's actual rendered width (so "AI 整理桌面" sorts by how wide it
    /// really is, not its raw character count), keeping the original order for ties.
    static func sortedByTitle(_ entries: [ToolEntry]) -> [ToolEntry] {
        let font = UIFont.preferredFont(forTextStyle: .body)
        func width(_ s: String) -> CGFloat {
            (s as NSString).size(withAttributes: [.font: font]).width
        }
        return entries.enumerated()
            .sorted { lhs, rhs in
                let lw = width(lhs.element.title)
                let rw = width(rhs.element.title)
                if abs(lw - rw) > 0.5 { return lw < rw }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }
}

struct ToolRow: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 34, height: 34)
                .facetGlassSurface(cornerRadius: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }
}

/// Waits for kernel-backed system file access before showing a page that
/// edits sealed system files. This prevents controls from looking ready (and
/// failing when tapped) while Terminus is still initializing or after a failed
/// attempt. Activation failures remain retryable.
struct KRWAccessGate<Content: View>: View {
    @ObservedObject private var access = KRWAccessManager.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var showErrorDetails = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        Group {
            if access.isActive {
                content()
            } else {
                waitingView
            }
        }
        .onAppear {
            if !access.isActive && access.state != .initializing {
                access.activate()
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active && !access.isActive && access.state != .initializing {
                access.activate()
            }
        }
    }

    @ViewBuilder
    private var waitingView: some View {
        VStack(spacing: 16) {
            if case .failed(let message) = access.state {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(.orange)
                Text(L("System Access Unavailable"))
                    .font(.headline)
                Text(L("Unable to prepare system access right now. You can try again."))
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 300)
                Button(L("Retry activation")) { access.activate() }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                if !message.isEmpty {
                    DisclosureGroup(L("Details"), isExpanded: $showErrorDetails) {
                        Text(message)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                            .textSelection(.enabled)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 320)
                    .padding(.top, 4)
                }
            } else {
                ProgressView()
                    .controlSize(.large)
                Text(L("Waiting for system file access"))
                    .font(.headline)
                Text(L("The page will open automatically once file access is ready."))
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 300)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

/// Concise, product-grade operation feedback with optional collapsible
/// technical details so raw paths and logs do not clutter the main UI.
struct ToolOperationFeedback: Equatable {
    enum Kind: Equatable {
        case info
        case success
        case warning
        case error
    }

    let kind: Kind
    let title: String
    var detail: String? = nil
    var technicalDetails: String? = nil

    var icon: String {
        switch kind {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    var tint: Color {
        switch kind {
        case .info: return .accentColor
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
}

struct ToolFeedbackRow: View {
    let feedback: ToolOperationFeedback
    @State private var showDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: feedback.icon)
                    .foregroundStyle(feedback.tint)
                    .font(.body)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(feedback.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    if let detail = feedback.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let technical = feedback.technicalDetails, !technical.isEmpty {
                DisclosureGroup(L("Details"), isExpanded: $showDetails) {
                    Text(technical)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(.top, 2)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Unified sticky bottom bar for tools that follow the Choose -> Apply ->
/// Refresh SpringBoard flow. Never triggers a respring automatically.
struct ToolActionBottomBar: View {
    enum Mode {
        case hidden
        case busy(title: String, subtitle: String?)
        case pending(title: String, subtitle: String, actionTitle: String, discardTitle: String?, onDiscard: (() -> Void)?, onApply: () -> Void)
        case refreshReady(title: String, subtitle: String, actionTitle: String, onRefresh: () -> Void)
    }

    let mode: Mode

    var body: some View {
        Group {
            switch mode {
            case .hidden:
                EmptyView()
            case .busy(let title, let subtitle):
                barContainer {
                    HStack(spacing: 12) {
                        ProgressView()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            if let subtitle, !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 4)
                    }
                }
            case .pending(let title, let subtitle, let actionTitle, let discardTitle, let onDiscard, let onApply):
                barContainer {
                    HStack(spacing: 10) {
                        Image(systemName: "circle.badge.exclamationmark")
                            .font(.title3)
                            .foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 4)
                        if let discardTitle, let onDiscard {
                            Button(discardTitle, action: onDiscard)
                                .font(.subheadline)
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .controlSize(.small)
                                .fixedSize()
                        }
                        Button(action: onApply) {
                            Text(actionTitle)
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .fixedSize()
                    }
                }
            case .refreshReady(let title, let subtitle, let actionTitle, let onRefresh):
                barContainer {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 4)
                        Button(action: onRefresh) {
                            Text(actionTitle)
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .fixedSize()
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: stateKey)
    }

    private var stateKey: Int {
        switch mode {
        case .hidden: return 0
        case .busy: return 1
        case .pending: return 2
        case .refreshReady: return 3
        }
    }

    @ViewBuilder
    private func barContainer<C: View>(@ViewBuilder content: () -> C) -> some View {
        content()
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
