// SPDX-License-Identifier: GPL-3.0-only
//
//  WidgetCustomizationView.swift
//  Facet · Helium
//
//  Ported from Helium's WidgetCustomizationView. Helium owned the whole screen;
//  in Facet this list is pushed from HeliumToolView inside Facet's
//  NavigationStack, so the NavigationView wrapper and its style are gone.
//

import SwiftUI

struct WidgetCustomizationView: View {
    @StateObject private var widgetManager: WidgetManager = .init()
    @State private var pendingDeletion: WidgetSetStruct?

    var body: some View {
        List {
            if widgetManager.widgetSets.isEmpty {
                Section {
                    Text(L("No widget sets yet. Tap + to create one, then add the widgets you want to see in the status bar area."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            ForEach($widgetManager.widgetSets) { widgetSet in
                NavigationLink {
                    EditWidgetSetView(widgetManager: widgetManager, widgetSet: widgetSet.wrappedValue)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(widgetSet.title.wrappedValue)
                        Text("\(widgetSet.widgetIDs.count) " + L("widgets"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        pendingDeletion = widgetSet.wrappedValue
                    } label: {
                        Label(L("Delete"), systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle(L("Widget Sets"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    createWidgetSet()
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(L("Add Widget Set"))
            }
        }
        .alert(L("Delete Widget Set"),
               isPresented: Binding(get: { pendingDeletion != nil },
                                    set: { if !$0 { pendingDeletion = nil } })) {
            Button(L("Cancel"), role: .cancel) { pendingDeletion = nil }
            Button(L("Delete"), role: .destructive) {
                if let set = pendingDeletion {
                    widgetManager.removeWidgetSet(widgetSet: set)
                }
                pendingDeletion = nil
            }
        } message: {
            Text(L("Are you sure you want to delete this widget set?"))
        }
        .onAppear { widgetManager.reload() }
    }

    private func createWidgetSet() {
        UIApplication.shared.inputAlert(
            title: L("Enter Name"),
            body: L("Choose a name for the widget set."),
            confirmTitle: L("Confirm"),
            placeholder: L("Name"),
            onOK: { title in
                UIApplication.shared.optionsAlert(
                    title: L("Choose Side"),
                    body: L("Choose a side for the widget set to anchor to. This can be changed later."),
                    options: [L("Left"), L("Center"), L("Right")]
                ) { side in
                    let anchor: Int
                    switch side {
                    case L("Left"): anchor = 0
                    case L("Center"): anchor = 1
                    case L("Right"): anchor = 2
                    default: anchor = 0
                    }
                    let name = title.isEmpty ? L("Untitled") : title
                    widgetManager.createWidgetSet(title: name, anchor: anchor)
                }
            },
            noCancel: false
        )
    }
}

// MARK: - Widget picker

struct WidgetAddView: View {
    @StateObject var widgetManager: WidgetManager
    @State var widgetSet: WidgetSetStruct
    @Binding var isOpen: Bool

    var onChoice: (WidgetIDStruct) -> Void

    var body: some View {
        List {
            ForEach(WidgetModule.allCases, id: \.self) { id in
                Button {
                    let newWidget = widgetManager.addWidget(widgetSet: widgetSet, module: id)
                    isOpen = false
                    onChoice(newWidget)
                } label: {
                    WidgetChoiceView(widgetName: WidgetDetails.getWidgetName(id),
                                     exampleText: WidgetDetails.getWidgetExample(id))
                }
            }
        }
    }
}

struct WidgetChoiceView: View {
    var widgetName: String
    var exampleText: String

    var body: some View {
        HStack {
            ZStack {
                HeliumPreviewWallpaper()
                    .scaleEffect(1.5)
                    .frame(width: 125, height: 50)
                    .cornerRadius(12)
                    .clipped()
                Text(exampleText)
                    .padding(.vertical, 5)
                    .foregroundStyle(.white)
                    .frame(width: 125, height: 50)
            }
            .padding(.trailing, 5)

            Text(widgetName)
                .foregroundStyle(.primary)
                .bold()
        }
    }
}
