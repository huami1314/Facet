// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

@MainActor
struct LockScreenTool: View {
    @State private var design = LockScreenDesign()
    @State private var keypad = false
    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var busy = false
    @State private var name = ""
    @State private var items: [LockScreenLibrary.Item] = []
    @State private var selected: (id: UUID, design: LockScreenDesign)?
    @State private var deleting: LockScreenLibrary.Item?
    @State private var export: TemporaryExport?
    @State private var errorText: String?
    @State private var confirmReset = false
    @State private var confirmProfile = false
    private let library = LockScreenLibrary()

    private var pixels: CGSize { UIScreen.main.nativeBounds.size }
    private var height: CGFloat { 390 * max(pixels.width, pixels.height) / min(pixels.width, pixels.height) }

    var body: some View {
        Form {
            preview
            if !keypad { footnote }
            appearance
            if keypad { keyOptions } else { output }
            collection
            Button(L("Reset editor"), role: .destructive) { confirmReset = true }
                .confirmationDialog(L("Discard the current design?"), isPresented: $confirmReset) {
                    Button(L("Reset editor"), role: .destructive) {
                        design = LockScreenDesign()
                        selected = nil
                        name = ""
                    }
                } message: { Text(L("Saved themes and installed profiles are unchanged.")) }
        }
        .disabled(busy)
        .overlay { if busy { ProgressView().padding().background(.regularMaterial, in: Capsule()) } }
        .navigationTitle(L("Lock Screen"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .onChange(of: photo) { selection in
            guard let selection else { return }
            perform {
                defer { photo = nil }
                guard let bytes = try await selection.loadTransferable(type: Data.self) else {
                    throw DesignError.photo
                }
                design.photo = try await Task.detached { try ThemeImages.thumbnail(bytes) }.value
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            guard case .success(let url) = result else {
                if case .failure(let error) = result { errorText = error.localizedDescription }
                return
            }
            perform {
                design.digits = try await Task.detached { try ThemeImages.importDigits(from: url) }.value
                name = String(url.deletingPathExtension().lastPathComponent.prefix(48))
            }
        }
        .sheet(item: $export) { ShareSheet(export: $0) }
        .alert(Brand.name, isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button(L("OK"), role: .cancel) {}
        } message: { Text(errorText ?? "") }
    }

    private var preview: some View {
        Section {
            Picker(L("Preview"), selection: $keypad) {
                Text(L("Wallpaper")).tag(false)
                Text(L("Keypad preview")).tag(true)
            }
            .pickerStyle(.segmented)
            LockScreenArtwork(design: design, height: height, keypad: keypad, preview: true)
                .scaleEffect(300 / height)
                .frame(width: 390 * 300 / height, height: 300)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(keypad ? L("Keypad preview") : L("Wallpaper") + " " + design.message)
        } footer: {
            Text(keypad ? L("Preview only. Facet does not change the system keypad or accept passcodes.")
                        : L("The clock is a preview. Check text placement in the iOS wallpaper editor."))
        }
    }

    private var footnote: some View {
        Section {
            TextField(L("Your message"), text: $design.footnote, axis: .vertical)
                .lineLimit(1...4)
                .onChange(of: design.footnote) { value in
                    design.footnote = String(value.prefix(LockScreenDesign.limit))
                }
            if !design.message.isEmpty {
                Slider(value: $design.position, in: 0.67...0.89) {
                    Text(L("Text position"))
                } minimumValueLabel: { Image(systemName: "arrow.up") }
                  maximumValueLabel: { Image(systemName: "arrow.down") }
            }
        } header: {
            HStack {
                Text(L("Lock Screen Footnote"))
                Spacer()
                Text(verbatim: "\(design.footnote.count)/\(LockScreenDesign.limit)").monospacedDigit()
            }
        } footer: {
            Text(L("Anyone can see this message while your phone is locked."))
        }
    }

    private var appearance: some View {
        Section(L("Appearance")) {
            HStack(spacing: 12) {
                ForEach(LockScreenDesign.Palette.allCases, id: \.self) { palette in
                    Button {
                        design.palette = palette
                        design.photo = nil
                    } label: {
                        VStack {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(LinearGradient(colors: palette.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(height: 52)
                                .overlay {
                                    if design.photo == nil && design.palette == palette {
                                        Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.white)
                                    }
                                }
                            Text(L(palette.rawValue)).font(.caption)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(design.photo == nil && design.palette == palette ? .isSelected : [])
                }
            }
            PhotosPicker(selection: $photo, matching: .images) {
                Label(L("Choose a photo"), systemImage: "photo.on.rectangle")
            }
            if !keypad || design.digits.isEmpty { Toggle(L("Bold text"), isOn: $design.bold) }
        }
    }

    private var keyOptions: some View {
        Section {
            Toggle(L("Small keys"), isOn: $design.smallKeys)
            Button { importing = true } label: {
                Label(L("Import keypad theme"), systemImage: "square.and.arrow.down")
            }
            if !design.digits.isEmpty {
                Button(L("Remove imported keys"), role: .destructive) { design.digits = [] }
            }
        } header: { Text(L("Keypad preview")) }
        footer: { Text(L("Use a ZIP or .passthm containing 0.png to 9.png. Imported artwork keeps its own lettering.")) }
    }

    @ViewBuilder private var output: some View {
        Section {
            Button {
                perform {
                    let data = try LockScreenArtwork.wallpaper(design, pixels: pixels)
                    export = try TemporaryExport(data: data, name: "Facet-Wallpaper.png")
                }
            } label: { Label(L("Export wallpaper"), systemImage: "square.and.arrow.up") }
        } footer: {
            Text(L("Save the image, then select it in Settings → Wallpaper. The message is part of the image."))
        }
        Section {
            Button(L("Export footnote profile")) { confirmProfile = true }
                .disabled(design.message.isEmpty)
                .confirmationDialog(L("Export a Lock Screen Message profile?"), isPresented: $confirmProfile) {
                    Button(L("Export footnote profile")) {
                        perform {
                            export = try TemporaryExport(data: design.profile(), name: "Facet-Footnote.mobileconfig")
                        }
                    }
                } message: {
                    Text(L("Only the message is included. Exporting does not install the profile."))
                }
        } header: { Text(L("Supervised devices only")) }
        footer: {
            Text(L("iOS allows one Lock Screen Message profile. Review it with your administrator. Remove the profile to undo it."))
        }
    }

    private var collection: some View {
        Section {
            TextField(L("Theme name"), text: $name)
                .onChange(of: name) { name = String($0.prefix(48)) }
            Button(L("Save as new theme")) {
                let snapshot = design, title = name, store = library
                perform {
                    let item = try await Task.detached { try store.save(snapshot, name: title) }.value
                    await reload()
                    selected = (item.id, design)
                    name = ""
                }
            }
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            ForEach(items) { item in
                Button {
                    let store = library
                    perform {
                        design = try await Task.detached { try store.load(item) }.value
                        name = item.name
                        selected = (item.id, design)
                    }
                } label: {
                    HStack {
                        Text(verbatim: item.name).foregroundStyle(.primary)
                        Spacer()
                        if selected?.id == item.id && selected?.design == design {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                    }
                }
                .swipeActions {
                    Button(L("Delete"), role: .destructive) { deleting = item }
                }
            }
        } header: { Text(L("Theme library")) }
        footer: { Text(L("Saved themes include the message and images on this device. Swipe left to delete.")) }
        .confirmationDialog(L("Delete saved theme?"), isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { item in
            Button(L("Delete"), role: .destructive) {
                perform {
                    try library.delete(item)
                    if selected?.id == item.id { selected = nil }
                    await reload()
                }
            }
        } message: { item in Text(verbatim: item.name) }
    }

    private func reload() async {
        let store = library
        do { items = try await Task.detached { try store.list() }.value }
        catch { errorText = error.localizedDescription }
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await operation() }
            catch { errorText = error.localizedDescription }
        }
    }
}
