// SPDX-License-Identifier: GPL-3.0-only
//
//  RootFileBrowserTool.swift
//  Read-only SwiftUI filesystem browser using standard FileManager APIs, with
//  text / plist / image / hex inspection and file export.
//

import SwiftUI
import UIKit

struct FileBrowserEntry: Identifiable, Hashable {
    var id: String { path }
    let name: String
    let path: String
    let isDirectory: Bool
    let isSymlink: Bool
    let size: Int64
    let modifiedDate: Date?
    let posixPermissions: Int?
}

struct RootFileBrowserTool: View {
    let initialPath: String

    init(initialPath: String = "/") {
        self.initialPath = initialPath
    }

    var body: some View {
        DirectoryBrowserView(path: initialPath)
    }
}

private struct DirectoryBrowserView: View {
    enum SortMode: String, CaseIterable, Identifiable {
        case name
        case size
        case date

        var id: String { rawValue }

        var title: String {
            switch self {
            case .name: return L("Name")
            case .size: return L("Size")
            case .date: return L("Date")
            }
        }
    }

    let path: String

    @State private var items: [FileBrowserEntry] = []
    @State private var errorMessage: String?
    @State private var query = ""
    @State private var sortMode: SortMode = .name
    @State private var inspectedEntry: FileBrowserEntry?

    private var displayTitle: String {
        if path == "/" { return L("Root File Browser") }
        return (path as NSString).lastPathComponent
    }

    private var filteredItems: [FileBrowserEntry] {
        let base: [FileBrowserEntry]
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            base = items
        } else {
            base = items.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
        }
        return base.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            switch sortMode {
            case .name:
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .size:
                return lhs.size > rhs.size
            case .date:
                return (lhs.modifiedDate ?? .distantPast) > (rhs.modifiedDate ?? .distantPast)
            }
        }
    }

    var body: some View {
        List {
            if path == "/" {
                Section {
                    NavigationLink {
                        DirectoryBrowserView(path: NSHomeDirectory() + "/Documents")
                    } label: {
                        Label(L("App Documents"), systemImage: "folder.badge.person.crop")
                    }
                }
            }

            if let errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(L("Directory not readable"), systemImage: "lock.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.orange)
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if filteredItems.isEmpty {
                Section {
                    Text(query.isEmpty ? L("Empty directory") : L("No matching items"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(filteredItems) { item in
                        if item.isDirectory {
                            NavigationLink {
                                DirectoryBrowserView(path: item.path)
                            } label: {
                                entryRow(item)
                            }
                            .contextMenu { entryContextMenu(item) }
                        } else {
                            NavigationLink {
                                FileInspectorDetailView(entry: item)
                            } label: {
                                entryRow(item)
                            }
                            .contextMenu { entryContextMenu(item) }
                        }
                    }
                } header: {
                    Text(path)
                        .font(.caption2.monospaced())
                        .textCase(nil)
                }
            }
        }
        .searchable(text: $query, prompt: L("Search files"))
        .navigationTitle(displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Menu {
                    Picker(L("Sort By"), selection: $sortMode) {
                        ForEach(SortMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    Button {
                        UIPasteboard.general.string = path
                    } label: {
                        Label(L("Copy Current Path"), systemImage: "doc.on.doc")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }

                Button(action: loadDirectory) {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .sheet(item: $inspectedEntry) { entry in
            FileMetadataSheet(entry: entry)
        }
        .onAppear(perform: loadDirectory)
    }

    @ViewBuilder
    private func entryRow(_ item: FileBrowserEntry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: iconName(for: item))
                .foregroundStyle(item.isDirectory ? .primary : .secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.body)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    if !item.isDirectory {
                        Text(ToolCryptoHelpers.formattedByteCount(item.size))
                    }
                    if item.isSymlink {
                        Text("symlink")
                    }
                    if let perm = item.posixPermissions {
                        Text(String(format: "%03o", perm))
                    }
                }
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func entryContextMenu(_ item: FileBrowserEntry) -> some View {
        Button {
            UIPasteboard.general.string = item.path
        } label: {
            Label(L("Copy Path"), systemImage: "doc.on.doc")
        }
        Button {
            inspectedEntry = item
        } label: {
            Label(L("File Info"), systemImage: "info.circle")
        }
    }

    private func iconName(for item: FileBrowserEntry) -> String {
        if item.isDirectory { return "folder.fill" }
        let ext = (item.name as NSString).pathExtension.lowercased()
        switch ext {
        case "plist", "json", "xml", "strings", "materialrecipe", "visualstyleset":
            return "doc.text"
        case "png", "jpg", "jpeg", "heic", "webp", "pdf":
            return "photo"
        case "ttf", "ttc", "otf":
            return "textformat"
        case "car", "dylib", "a":
            return "shippingbox"
        default:
            return "doc"
        }
    }

    private func loadDirectory() {
        errorMessage = nil
        let fm = FileManager.default
        do {
            let names = try fm.contentsOfDirectory(atPath: path)
            var loaded: [FileBrowserEntry] = []
            loaded.reserveCapacity(names.count)
            for name in names {
                let full = path == "/" ? "/\(name)" : "\(path)/\(name)"
                let attrs = try? fm.attributesOfItem(atPath: full)
                let type = attrs?[.type] as? FileAttributeType
                var isDir = type == .typeDirectory
                let isSymlink = type == .typeSymbolicLink
                if isSymlink {
                    var targetIsDir: ObjCBool = false
                    if fm.fileExists(atPath: full, isDirectory: &targetIsDir) {
                        isDir = targetIsDir.boolValue
                    }
                }
                let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                let modDate = attrs?[.modificationDate] as? Date
                let perms = (attrs?[.posixPermissions] as? NSNumber)?.intValue
                loaded.append(FileBrowserEntry(
                    name: name,
                    path: full,
                    isDirectory: isDir,
                    isSymlink: isSymlink,
                    size: size,
                    modifiedDate: modDate,
                    posixPermissions: perms
                ))
            }
            items = loaded
        } catch {
            items = []
            errorMessage = error.localizedDescription
        }
    }
}

private struct FileInspectorDetailView: View {
    enum ViewMode: String, CaseIterable, Identifiable {
        case auto
        case hex
        var id: String { rawValue }
        var title: String {
            switch self {
            case .auto: return L("Preview")
            case .hex: return "Hex"
            }
        }
    }

    let entry: FileBrowserEntry
    @State private var mode: ViewMode = .auto
    @State private var fileData: Data?
    @State private var readError: String?
    @State private var showingInfo = false

    var body: some View {
        VStack(spacing: 0) {
            Picker(L("View Mode"), selection: $mode) {
                ForEach(ViewMode.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding()

            Divider()

            if let readError {
                VStack(spacing: 8) {
                    Image(systemName: "lock.doc")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text(readError)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let data = fileData {
                ScrollView {
                    contentView(for: data)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(entry.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    showingInfo = true
                } label: {
                    Image(systemName: "info.circle")
                }

                if fileData != nil {
                    ShareLink(item: URL(fileURLWithPath: entry.path)) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
        }
        .sheet(isPresented: $showingInfo) {
            FileMetadataSheet(entry: entry)
        }
        .onAppear(perform: loadData)
    }

    @ViewBuilder
    private func contentView(for data: Data) -> some View {
        if mode == .hex {
            Text(hexDump(data.prefix(4096)))
                .font(.caption2.monospaced())
                .textSelection(.enabled)
        } else if let img = UIImage(data: data) {
            Image(uiImage: img)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
        } else if let plistText = prettyPlist(data) {
            Text(plistText)
                .font(.caption.monospaced())
                .textSelection(.enabled)
        } else if let utf8 = String(data: data.prefix(65536), encoding: .utf8) {
            Text(utf8)
                .font(.caption.monospaced())
                .textSelection(.enabled)
        } else {
            Text(hexDump(data.prefix(4096)))
                .font(.caption2.monospaced())
                .textSelection(.enabled)
        }
    }

    /// The preview only renders the first 4 KB (hex) / 64 KB (text), or decodes
    /// the bytes as an image / plist. Loading multi-hundred-MB files (logs,
    /// caches, disk images under /var) would stall or terminate the app.
    private static let maxPreviewBytes: Int64 = 32 * 1024 * 1024

    private func loadData() {
        let url = URL(fileURLWithPath: entry.path)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
            ?? entry.size
        guard size <= Self.maxPreviewBytes else {
            fileData = nil
            readError = L("File is too large to preview (limit 32 MB).")
            return
        }
        do {
            fileData = try Data(contentsOf: url, options: .mappedIfSafe)
            readError = nil
        } catch {
            fileData = nil
            readError = error.localizedDescription
        }
    }

    private func prettyPlist(_ data: Data) -> String? {
        guard let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let xml = try? PropertyListSerialization.data(fromPropertyList: obj, format: .xml, options: 0) else {
            return nil
        }
        return String(data: xml, encoding: .utf8)
    }

    private func hexDump(_ slice: Data) -> String {
        var lines: [String] = []
        let bytes = Array(slice)
        for offset in stride(from: 0, to: bytes.count, by: 16) {
            let end = min(offset + 16, bytes.count)
            let chunk = bytes[offset..<end]
            let hex = chunk.map { String(format: "%02x", $0) }.joined(separator: " ")
            let paddedHex = hex.padding(toLength: 47, withPad: " ", startingAt: 0)
            let ascii = chunk.map { (32...126).contains($0) ? String(UnicodeScalar($0)) : "." }.joined()
            lines.append(String(format: "%06x  %@  %@", offset, paddedHex, ascii))
        }
        return lines.joined(separator: "\n")
    }
}

private struct FileMetadataSheet: View {
    @Environment(\.dismiss) private var dismiss
    let entry: FileBrowserEntry
    @State private var sha256: String?

    var body: some View {
        NavigationStack {
            List {
                LabeledContent(L("Name"), value: entry.name)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Path")).font(.caption).foregroundStyle(.secondary)
                    Text(entry.path)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
                LabeledContent(L("Type"), value: entry.isDirectory ? L("Directory") : L("File"))
                LabeledContent(L("Size"), value: ToolCryptoHelpers.formattedByteCount(entry.size))
                if let perm = entry.posixPermissions {
                    LabeledContent(L("Permissions"), value: String(format: "0%03o", perm))
                }
                if let date = entry.modifiedDate {
                    LabeledContent(L("Modified"), value: date.formatted(date: .abbreviated, time: .shortened))
                }
                if let sha256 {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("SHA-256").font(.caption).foregroundStyle(.secondary)
                        Text(sha256)
                            .font(.caption2.monospaced())
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle(L("File Info"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done")) { dismiss() }
                }
            }
            .task {
                guard !entry.isDirectory, entry.size <= 32 * 1024 * 1024 else { return }
                if let data = try? Data(contentsOf: URL(fileURLWithPath: entry.path)) {
                    sha256 = ToolCryptoHelpers.sha256Hex(data)
                }
            }
        }
    }
}
