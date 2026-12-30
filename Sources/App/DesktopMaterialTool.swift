// SPDX-License-Identifier: GPL-3.0-only
//
//  DesktopMaterialTool.swift
//  Desktop material tinting and UI surface presets with explicit Choose -> Apply
//  -> Refresh SpringBoard flow and strictly read-only page loading.
//

import SwiftUI

struct DesktopMaterialTool: View {
    enum Mode: String, CaseIterable, Identifiable {
        case presets
        case tinting

        var id: String { rawValue }

        var title: String {
            switch self {
            case .presets: return L("UI Presets")
            case .tinting: return L("Material Tinting")
            }
        }
    }

    @EnvironmentObject private var model: AppModel
    @ObservedObject private var registry = ToolBackendRegistry.shared
    @ObservedObject private var krwAccess = KRWAccessManager.shared

    @AppStorage("Facet.DesktopMaterial.mode.v2") private var modeRaw: String = Mode.presets.rawValue
    private var mode: Mode { Mode(rawValue: modeRaw) ?? .presets }
    private var modeBinding: Binding<Mode> {
        Binding(get: { mode }, set: { newMode in
            modeRaw = newMode.rawValue
            MaterialOperationLog.append("mode=\(newMode.rawValue)")
        })
    }

    // Default to a target that is still effective on iOS 27 (dock/folder are
    // filtered out of the picker).
    @State private var selectedTarget: MaterialSurfaceTarget = .folderBlur
    @State private var tintColor: Color = .blue
    @State private var blurRadius: Double = 30
    @State private var hasTintChanges = false
    @State private var showingTintDetails = false

    @State private var enabledPresetIDs: Set<String> = []
    @State private var appliedPresetIDs: Set<String> = []
    @State private var presetStatesLoaded = false

    @State private var isApplying = false
    @State private var progressTitle = ""
    @State private var progressSubtitle: String?
    @State private var feedback: ToolOperationFeedback?
    @State private var needsSpringBoardRefresh = false
    @State private var refreshSummaryTitle = ""
    @State private var showingRestoreConfirm = false

    private var pendingPresetCount: Int {
        enabledPresetIDs.symmetricDifference(appliedPresetIDs).count
    }

    private var hasPresetChanges: Bool {
        pendingPresetCount > 0
    }

    private var isBusy: Bool {
        isApplying || krwAccess.busy
    }

    private var bottomBarMode: ToolActionBottomBar.Mode {
        guard krwAccess.isActive, presetStatesLoaded else { return .hidden }
        if isBusy {
            return .busy(
                title: progressTitle.isEmpty ? L("Applying…") : progressTitle,
                subtitle: progressSubtitle
            )
        }
        if mode == .presets && hasPresetChanges {
            let title = pendingPresetCount == 1
                ? L("1 pending change")
                : String(format: L("%d pending changes"), pendingPresetCount)
            return .pending(
                title: title,
                subtitle: L("Tap Apply to save, then refresh SpringBoard."),
                actionTitle: L("Apply"),
                discardTitle: L("Discard"),
                onDiscard: {
                    enabledPresetIDs = appliedPresetIDs
                    feedback = nil
                },
                onApply: {
                    Task { await applySelectedPresets() }
                }
            )
        }
        if mode == .tinting && hasTintChanges {
            return .pending(
                title: String(format: L("Pending tint for %@"), selectedTarget.title),
                subtitle: L("Tap Apply to save, then refresh SpringBoard."),
                actionTitle: L("Apply"),
                discardTitle: nil,
                onDiscard: nil,
                onApply: {
                    Task { await applyMaterialChange() }
                }
            )
        }
        if needsSpringBoardRefresh {
            return .refreshReady(
                title: refreshSummaryTitle.isEmpty ? L("Changes applied") : refreshSummaryTitle,
                subtitle: L("Refresh SpringBoard so the Home Screen reloads these changes."),
                actionTitle: L("Refresh"),
                onRefresh: {
                    needsSpringBoardRefresh = false
                    model.respring()
                }
            )
        }
        if mode == .presets && !enabledPresetIDs.isEmpty {
            return .pending(
                title: L("Apply selected presets"),
                subtitle: L("Write the enabled presets again, then refresh SpringBoard."),
                actionTitle: L("Apply"),
                discardTitle: nil,
                onDiscard: nil,
                onApply: {
                    Task { await applySelectedPresets() }
                }
            )
        }
        if mode == .tinting {
            return .pending(
                title: selectedTarget.title,
                subtitle: L("Adjust color or blur, then tap Apply."),
                actionTitle: L("Apply"),
                discardTitle: nil,
                onDiscard: nil,
                onApply: {
                    Task { await applyMaterialChange() }
                }
            )
        }
        return .hidden
    }

    var body: some View {
        KRWAccessGate {
            if !presetStatesLoaded {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(L("Loading current material state…"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task {
                    // Strictly read-only: inspects live system files and saved state only.
                    await loadPresetStates()
                }
            } else {
                List {
                    Section {
                        Picker(L("Mode"), selection: modeBinding) {
                            ForEach(Mode.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)

                        Text(mode == .presets ? presetsOverviewText : L("Pick a surface, choose a tint color and blur, then tap Apply."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    if let feedback {
                        Section {
                            ToolFeedbackRow(feedback: feedback)
                        }
                    }

                    if mode == .tinting {
                        tintingSections
                    } else {
                        presetSections
                    }

                    Section {
                        Button(role: .destructive) {
                            showingRestoreConfirm = true
                        } label: {
                            Label(L("Restore Default Materials & UI"), systemImage: "arrow.uturn.backward.circle")
                        }
                        .disabled(isBusy || !krwAccess.isActive)
                    } header: {
                        Text(L("Restore & Reset"))
                    } footer: {
                        Text(L("Restores the original appearance files backed up before your first change. Rebooting your device also restores defaults."))
                    }

                    Section {
                        Button {
                            needsSpringBoardRefresh = false
                            model.respring()
                        } label: {
                            Label(L("Refresh SpringBoard"), systemImage: "arrow.clockwise")
                        }
                        .disabled(isBusy || !krwAccess.isActive)
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    ToolActionBottomBar(mode: bottomBarMode)
                }
            }
        }
        .navigationTitle(L("Desktop Material & UI Presets"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(L("Restore Default Materials & UI"), isPresented: $showingRestoreConfirm) {
            Button(L("Restore"), role: .destructive) {
                Task { await restoreDefaultMaterials() }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Original appearance and preset files will be written back. Refresh SpringBoard afterward to apply."))
        }
    }

    private var presetsOverviewText: String {
        if hasPresetChanges {
            return pendingPresetCount == 1
                ? L("1 unsaved change below. Tap Apply to save, then refresh SpringBoard.")
                : String(format: L("%d unsaved changes below. Tap Apply to save, then refresh SpringBoard."), pendingPresetCount)
        }
        if !appliedPresetIDs.isEmpty {
            return appliedPresetIDs.count == 1
                ? L("1 preset active. Toggle presets below and tap Apply to update.")
                : String(format: L("%d presets active. Toggle presets below and tap Apply to update."), appliedPresetIDs.count)
        }
        return L("Toggle presets below, tap Apply to save, then refresh SpringBoard.")
    }

    @ViewBuilder
    private var tintingSections: some View {
        Section {
            Picker(L("Target"), selection: $selectedTarget) {
                // dock/folder-icon tinting is a no-op on iOS 27 (Liquid Glass),
                // so they are not offered.
                ForEach(MaterialSurfaceTarget.allCases.filter { $0 != .dock && $0 != .folder }) { target in
                    Label(target.title, systemImage: target.systemIcon).tag(target)
                }
            }
            .onChange(of: selectedTarget) { _ in
                hasTintChanges = true
                feedback = nil
            }

            tintPreviewCard

            ColorPicker(L("Tint Color"), selection: $tintColor, supportsOpacity: true)
                .onChange(of: tintColor) { _ in
                    hasTintChanges = true
                }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("Blur Radius"))
                    Spacer()
                    Text("\(Int(blurRadius))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Slider(value: $blurRadius, in: 0...150, step: 1)
                    .onChange(of: blurRadius) { _ in
                        hasTintChanges = true
                    }
            }

            DisclosureGroup(L("Details"), isExpanded: $showingTintDetails) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(selectedTarget.targetPaths, id: \.self) { path in
                        Text(path)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .padding(.top, 2)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        } header: {
            Text(L("Material Element"))
        } footer: {
            Text(L("Changes take effect after refreshing SpringBoard and revert after reboot. On iOS 26/27, Liquid Glass surfaces may require Reduce Transparency in Settings to display custom tints."))
        }
    }

    private var tintPreviewCard: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.22, green: 0.36, blue: 0.62),
                    Color(red: 0.56, green: 0.36, blue: 0.54),
                    Color(red: 0.24, green: 0.52, blue: 0.56),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            HStack(spacing: 10) {
                Image(systemName: selectedTarget.systemIcon)
                    .font(.headline)
                    .foregroundStyle(.white)
                VStack(alignment: .leading, spacing: 2) {
                    Text(selectedTarget.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(String(format: L("Blur %d"), Int(blurRadius)))
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.85))
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(tintColor.opacity(min(0.85, max(0.15, selectedTarget.alphaMultiplier))))
                    )
            )
            .padding(10)
        }
        .frame(height: 76)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
    }

    /// Presets that are no-ops on iOS 27: the dock, folder-icon and passcode
    /// backgrounds became Liquid Glass / hardcoded composite layers, so their
    /// recipe files are dead (file-zero has no visible effect). Hidden from the
    /// list; the catalog entries stay in code for reference / older systems.
    private static let ineffectivePresetIDs: Set<String> = [
        "hide_dock_bg", "clear_folder_bg", "clear_passcode_bg",
    ]

    @ViewBuilder
    private var presetSections: some View {
        ForEach(UIMaterialPresetCatalog.sections) { section in
            Section {
                ForEach(section.presets.filter { !Self.ineffectivePresetIDs.contains($0.id) }) { preset in
                    let isOn = enabledPresetIDs.contains(preset.id)
                    let wasApplied = appliedPresetIDs.contains(preset.id)
                    let isPending = isOn != wasApplied

                    Toggle(isOn: Binding(
                        get: { enabledPresetIDs.contains(preset.id) },
                        set: { active in
                            if active {
                                enabledPresetIDs.insert(preset.id)
                            } else {
                                enabledPresetIDs.remove(preset.id)
                            }
                        }
                    )) {
                        HStack(spacing: 12) {
                            Image(systemName: preset.icon)
                                .foregroundStyle(isPending ? Color.accentColor : Color.secondary)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.title)
                                if isPending {
                                    Text(isOn ? L("Pending — will enable") : L("Pending — will restore"))
                                        .font(.caption2)
                                        .foregroundStyle(isOn ? Color.accentColor : Color.orange)
                                }
                            }
                        }
                    }
                    .disabled(isBusy)
                }
            } header: {
                Label(section.title, systemImage: section.icon)
            }
        }
    }

    // MARK: - Read-only state loading & persistence

    nonisolated private static func currentData(at path: String) -> Data? {
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
            return data
        }
        return ToolBackendRegistry.shared.readFile(at: path)
    }

    private static let appliedPresetIDsKey = "Facet.DesktopMaterial.appliedPresetIDs.v1"
    private static let appliedPresetBootKey = "Facet.DesktopMaterial.appliedPresetBoot.v1"
    private static let appliedPresetMigrationKey = "Facet.DesktopMaterial.appliedPresetMigration.v1"

    private static var currentBootEpoch: Double {
        Date().timeIntervalSince1970 - ProcessInfo.processInfo.systemUptime
    }

    private func savedPresetIDs() -> Set<String> {
        let defaults = UserDefaults.standard
        let saved = Set(defaults.stringArray(forKey: Self.appliedPresetIDsKey) ?? [])
        guard !saved.isEmpty else { return [] }
        let savedBoot = defaults.double(forKey: Self.appliedPresetBootKey)
        if savedBoot <= 0 || abs(savedBoot - Self.currentBootEpoch) > 60 {
            defaults.removeObject(forKey: Self.appliedPresetIDsKey)
            defaults.removeObject(forKey: Self.appliedPresetBootKey)
            MaterialOperationLog.append("saved presets cleared: boot changed")
            return []
        }
        return saved
    }

    private func persistPresetIDs(_ ids: Set<String>) {
        let defaults = UserDefaults.standard
        let sorted = Array(ids).sorted()
        defaults.set(sorted, forKey: Self.appliedPresetIDsKey)
        defaults.set(Self.currentBootEpoch, forKey: Self.appliedPresetBootKey)
        MaterialOperationLog.append("persist applied=\(sorted.joined(separator: ","))")
    }

    /// Callback-based entry point kept for self-test probes; strictly read-only.
    func loadPresetStates(completion: (() -> Void)? = nil) {
        Task { @MainActor in
            await loadPresetStates()
            completion?()
        }
    }

    /// Reads current system material files without performing any write.
    private func loadPresetStates() async {
        let fileActive = await Task.detached(priority: .userInitiated) {
            MaterialPresetState.activePresetIDs()
        }.value

        var saved = savedPresetIDs()
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: Self.appliedPresetMigrationKey) {
            defaults.set(true, forKey: Self.appliedPresetMigrationKey)
            let backupIDs = Set(UIMaterialPresetCatalog.sections.flatMap(\.presets).filter { preset in
                !preset.paths.isEmpty && preset.paths.allSatisfy { MaterialBackupStore.hasBackup(for: $0) }
            }.map(\.id))
            if !backupIDs.isEmpty {
                saved.formUnion(backupIDs)
                MaterialOperationLog.append("migrated applied state from backups=\(backupIDs.sorted().joined(separator: ","))")
            }
        }
        let active = fileActive.union(saved)
        MaterialOperationLog.append("load file=\(fileActive.sorted().joined(separator: ",")) saved=\(saved.sorted().joined(separator: ",")) active=\(active.sorted().joined(separator: ","))")
        enabledPresetIDs = active
        appliedPresetIDs = active
        presetStatesLoaded = true
        persistPresetIDs(active)
    }

    // MARK: - Explicit write actions

    private enum PreparedWrite {
        case write(Data)
        case alreadyApplied
        case failed(String)
    }

    nonisolated private static func preparePresetPayload(_ preset: UIMaterialPreset, path: String) -> PreparedWrite {
        guard let current = Self.currentData(at: path) else {
            return .failed("\(path): missing or unreadable")
        }
        if !MaterialBackupStore.hasBackup(for: path),
           !MaterialPresetState.isDisabled(data: current, path: path, surface: preset.surface) {
            MaterialBackupStore.saveOriginalIfNeeded(path: path, data: current)
        }
        var replacement: Data?
        if preset.dirtyZero {
            // Lara dirtyZero/vfs_zerofile: zero the entire mapped file.
            replacement = Data(count: current.count)
        } else if preset.surface != nil, path.hasSuffix(".visualstyleset") {
            // Lara ColorSwapManager.setColor: preserve the plist structure.
            let base = MaterialBackupStore.original(for: path) ?? current
            replacement = try? MaterialRecipeBuilder.buildClearedVisualStyleSet(original: base)
        } else if let surface = preset.surface, path.hasSuffix(".materialrecipe") {
            // Lara SpringBoard Customizer Disabled: transparent recipe.
            let base = MaterialBackupStore.original(for: path) ?? current
            replacement = try? MaterialRecipeBuilder.buildRecipe(
                for: surface, color: .clear, blurRadius: 0,
                matchingSize: current.count, original: base
            )
        }
        let data = replacement ?? Data(count: current.count)
        if current == data {
            return .alreadyApplied
        }
        return .write(data)
    }

    private func applyMaterialChange() async {
        guard !isBusy else { return }
        guard krwAccess.isActive else {
            KRWAccessManager.shared.activate()
            feedback = ToolOperationFeedback(
                kind: .warning,
                title: L("System access is still starting"),
                detail: L("Activating system file access; try again when it is active.")
            )
            return
        }

        let target = selectedTarget
        let tint = tintColor
        let blur = blurRadius
        let paths = target.targetPaths

        isApplying = true
        progressTitle = String(format: L("Applying %@…"), target.title)
        progressSubtitle = nil
        feedback = nil

        defer {
            isApplying = false
            progressTitle = ""
            progressSubtitle = nil
        }

        var succeededCount = 0
        var failedCount = 0
        var technicalLines: [String] = []

        for (index, path) in paths.enumerated() {
            if paths.count > 1 {
                progressSubtitle = String(format: L("File %d of %d"), index + 1, paths.count)
            }

            let prepared: Result<Data, Error> = await Task.detached(priority: .userInitiated) {
                guard let current = Self.currentData(at: path) else {
                    return .failure(NSError(
                        domain: "Facet.Material",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "\(path): missing or unreadable"]
                    ))
                }
                if !MaterialBackupStore.hasBackup(for: path),
                   !MaterialPresetState.isDisabled(data: current, path: path, surface: target) {
                    MaterialBackupStore.saveOriginalIfNeeded(path: path, data: current)
                }
                do {
                    let data = try MaterialRecipeBuilder.buildRecipe(
                        for: target,
                        color: tint,
                        blurRadius: blur,
                        matchingSize: current.count,
                        original: current
                    )
                    return .success(data)
                } catch {
                    return .failure(error)
                }
            }.value

            switch prepared {
            case .success(let data):
                let result = await registry.stageOrWriteAsync(
                    data: data,
                    targetPath: path,
                    label: "material-\(target.rawValue)"
                )
                technicalLines.append(result.message)
                if result.ok {
                    succeededCount += 1
                } else {
                    failedCount += 1
                }
            case .failure(let error):
                failedCount += 1
                technicalLines.append("\(path): \(error.localizedDescription)")
            }
        }

        let summaryLog = technicalLines.joined(separator: " | ")
        MaterialOperationLog.append("tint \(target.rawValue) result \(summaryLog)")

        if succeededCount > 0 {
            hasTintChanges = false
            needsSpringBoardRefresh = true
            refreshSummaryTitle = String(format: L("Updated %@"), target.title)

            // If this surface was previously recorded as a "cleared" preset,
            // drop that stale saved flag so the UI Presets tab stays accurate.
            var updatedSaved = savedPresetIDs()
            let matchingPresetIDs = UIMaterialPresetCatalog.sections
                .flatMap(\.presets)
                .filter { $0.surface == target }
                .map(\.id)
            for id in matchingPresetIDs {
                updatedSaved.remove(id)
            }
            persistPresetIDs(updatedSaved)
            await loadPresetStates()
        }

        if succeededCount > 0 && failedCount == 0 {
            feedback = nil
        } else if succeededCount > 0 {
            let partialDetail = failedCount == 1
                ? L("1 file could not be updated.")
                : String(format: L("%d files could not be updated."), failedCount)
            feedback = ToolOperationFeedback(
                kind: .warning,
                title: String(format: L("Partially updated %@"), target.title),
                detail: partialDetail,
                technicalDetails: technicalLines.joined(separator: "\n")
            )
        } else {
            feedback = ToolOperationFeedback(
                kind: .error,
                title: String(format: L("Could not update %@"), target.title),
                detail: L("The target surface could not be modified on this device."),
                technicalDetails: technicalLines.joined(separator: "\n")
            )
        }
    }

    private func applySelectedPresets() async {
        guard !isBusy, presetStatesLoaded else { return }
        guard krwAccess.isActive else {
            KRWAccessManager.shared.activate()
            feedback = ToolOperationFeedback(
                kind: .warning,
                title: L("System access is still starting"),
                detail: L("Activating system file access; try again when it is active.")
            )
            return
        }

        let allPresets = UIMaterialPresetCatalog.sections.flatMap(\.presets)
        let selected = allPresets.filter { enabledPresetIDs.contains($0.id) }
        let enabling = allPresets.filter { enabledPresetIDs.contains($0.id) && !appliedPresetIDs.contains($0.id) }
        let disabling = allPresets.filter { appliedPresetIDs.contains($0.id) && !enabledPresetIDs.contains($0.id) }

        guard !selected.isEmpty || !disabling.isEmpty else {
            feedback = ToolOperationFeedback(
                kind: .info,
                title: L("Select at least one preset.")
            )
            return
        }

        let selectedPaths = Set(selected.flatMap(\.paths))
        MaterialOperationLog.append("apply request enabled=\(enabledPresetIDs.sorted().joined(separator: ",")) applied=\(appliedPresetIDs.sorted().joined(separator: ","))")

        isApplying = true
        progressTitle = L("Applying preset changes…")
        progressSubtitle = nil
        feedback = nil

        defer {
            isApplying = false
            progressTitle = ""
            progressSubtitle = nil
        }

        // Build the exact ordered list of file operations so we can show clear progress.
        var restoreSteps: [(preset: UIMaterialPreset, path: String)] = []
        var seenRestorePaths: Set<String> = []
        for preset in disabling {
            for path in preset.paths where !selectedPaths.contains(path) && !seenRestorePaths.contains(path) {
                seenRestorePaths.insert(path)
                restoreSteps.append((preset, path))
            }
        }

        var uniqueApplyPaths: [String: UIMaterialPreset] = [:]
        for preset in selected {
            for path in preset.paths {
                if uniqueApplyPaths[path] == nil || preset.dirtyZero {
                    uniqueApplyPaths[path] = preset
                }
            }
        }
        let applySteps: [(preset: UIMaterialPreset, path: String)] = uniqueApplyPaths.keys.sorted().compactMap { path in
            guard let preset = uniqueApplyPaths[path] else { return nil }
            return (preset, path)
        }

        let totalSteps = restoreSteps.count + applySteps.count
        var stepIndex = 0
        var writtenCount = 0
        var failedCount = 0
        var succeededPaths: Set<String> = []
        var restoredPaths: Set<String> = []
        var technicalLines: [String] = []

        for step in restoreSteps {
            stepIndex += 1
            progressSubtitle = totalSteps > 1
                ? String(format: L("%@ (%d of %d)"), step.preset.title, stepIndex, totalSteps)
                : step.preset.title

            let original: Data? = await Task.detached(priority: .userInitiated) {
                MaterialBackupStore.original(for: step.path)
            }.value

            guard let original else {
                failedCount += 1
                technicalLines.append("[\(step.preset.title)] \(step.path): \(L("No original backup to restore"))")
                continue
            }

            let result = await registry.stageOrWriteAsync(
                data: original,
                targetPath: step.path,
                label: "ui-preset-off-\(step.preset.id)"
            )
            technicalLines.append("[\(step.preset.title)] \(result.message)")
            if result.ok {
                writtenCount += 1
                restoredPaths.insert(step.path)
            } else {
                failedCount += 1
            }
        }

        for step in applySteps {
            stepIndex += 1
            progressSubtitle = totalSteps > 1
                ? String(format: L("%@ (%d of %d)"), step.preset.title, stepIndex, totalSteps)
                : step.preset.title

            let prepared = await Task.detached(priority: .userInitiated) {
                Self.preparePresetPayload(step.preset, path: step.path)
            }.value

            switch prepared {
            case .alreadyApplied:
                succeededPaths.insert(step.path)
                technicalLines.append("[\(step.preset.title)] \(step.path): already applied")
            case .failed(let msg):
                failedCount += 1
                technicalLines.append("[\(step.preset.title)] \(msg)")
            case .write(let data):
                let result = await registry.stageOrWriteAsync(
                    data: data,
                    targetPath: step.path,
                    label: "ui-preset-\(step.preset.id)"
                )
                technicalLines.append("[\(step.preset.title)] \(result.message)")
                if result.ok {
                    writtenCount += 1
                    succeededPaths.insert(step.path)
                } else {
                    failedCount += 1
                }
            }
        }

        // Only persist presets whose paths actually succeeded (or remained applied).
        var nextSaved = appliedPresetIDs
        for preset in selected {
            if !preset.paths.isEmpty && preset.paths.allSatisfy({ succeededPaths.contains($0) }) {
                nextSaved.insert(preset.id)
            }
        }
        for preset in disabling {
            let unshared = preset.paths.filter { !selectedPaths.contains($0) }
            if unshared.allSatisfy({ restoredPaths.contains($0) }) {
                nextSaved.remove(preset.id)
            }
        }

        MaterialOperationLog.append("apply result " + technicalLines.joined(separator: " | "))
        persistPresetIDs(nextSaved)
        await loadPresetStates()

        if writtenCount > 0 && failedCount == 0 {
            needsSpringBoardRefresh = true
            refreshSummaryTitle = L("Presets updated")
            feedback = nil
        } else if writtenCount > 0 {
            needsSpringBoardRefresh = true
            refreshSummaryTitle = L("Partially applied")
            let partialDetail = failedCount == 1
                ? L("1 item failed. You can still refresh SpringBoard for the applied changes.")
                : String(format: L("%d items failed. You can still refresh SpringBoard for the applied changes."), failedCount)
            feedback = ToolOperationFeedback(
                kind: .warning,
                title: L("Some preset items could not be updated"),
                detail: partialDetail,
                technicalDetails: technicalLines.joined(separator: "\n")
            )
        } else if failedCount > 0 {
            feedback = ToolOperationFeedback(
                kind: .error,
                title: L("Could not apply preset changes"),
                detail: L("No files were updated. Expand Details for more information."),
                technicalDetails: technicalLines.joined(separator: "\n")
            )
        } else {
            feedback = ToolOperationFeedback(
                kind: .info,
                title: L("Selected presets are already applied")
            )
        }
    }

    private func restoreDefaultMaterials() async {
        guard !isBusy else { return }
        guard krwAccess.isActive else {
            KRWAccessManager.shared.activate()
            feedback = ToolOperationFeedback(
                kind: .warning,
                title: L("System access is still starting"),
                detail: L("Activating system file access; try again when it is active.")
            )
            return
        }

        let paths = MaterialBackupStore.savedPaths()
        guard !paths.isEmpty else {
            feedback = ToolOperationFeedback(
                kind: .info,
                title: L("No material backups found"),
                detail: L("No material backups found. A reboot also restores defaults.")
            )
            return
        }

        MaterialOperationLog.append("restore-all request \(paths.count) files")
        isApplying = true
        progressTitle = L("Restoring defaults…")
        progressSubtitle = nil
        feedback = nil

        defer {
            isApplying = false
            progressTitle = ""
            progressSubtitle = nil
        }

        var restoredCount = 0
        var failedCount = 0
        var restoredPaths: Set<String> = []
        var technicalLines: [String] = []

        for (index, path) in paths.enumerated() {
            if paths.count > 1 {
                progressSubtitle = String(format: L("File %d of %d"), index + 1, paths.count)
            }
            let original: Data? = await Task.detached(priority: .userInitiated) {
                MaterialBackupStore.original(for: path)
            }.value
            guard let original else { continue }

            let result = await registry.stageOrWriteAsync(
                data: original,
                targetPath: path,
                label: "material-restore"
            )
            technicalLines.append("\(path): \(result.message)")
            if result.ok {
                restoredCount += 1
                restoredPaths.insert(path)
            } else {
                failedCount += 1
            }
        }

        MaterialOperationLog.append("restore-all result " + technicalLines.joined(separator: " | "))

        if restoredCount > 0 {
            if failedCount == 0 {
                persistPresetIDs([])
            } else {
                var remaining = savedPresetIDs()
                for preset in UIMaterialPresetCatalog.sections.flatMap(\.presets) {
                    if !preset.paths.isEmpty && preset.paths.allSatisfy({ restoredPaths.contains($0) }) {
                        remaining.remove(preset.id)
                    }
                }
                persistPresetIDs(remaining)
            }
            hasTintChanges = false
            await loadPresetStates()
            needsSpringBoardRefresh = true
            refreshSummaryTitle = failedCount == 0 ? L("Defaults restored") : L("Partially restored")
        }

        if restoredCount > 0 && failedCount == 0 {
            feedback = nil
        } else if restoredCount > 0 {
            feedback = ToolOperationFeedback(
                kind: .warning,
                title: L("Some defaults could not be restored"),
                detail: L("Refresh SpringBoard now, or reboot your device to fully restore defaults."),
                technicalDetails: technicalLines.joined(separator: "\n")
            )
        } else {
            feedback = ToolOperationFeedback(
                kind: .error,
                title: L("Could not restore default materials"),
                detail: L("Rebooting your device also restores defaults."),
                technicalDetails: technicalLines.joined(separator: "\n")
            )
        }
    }
}
