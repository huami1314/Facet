// SPDX-License-Identifier: GPL-3.0-only
//
//  HeliumSettingsView.swift
//  Facet · Helium
//
//  Ported from Helium's SettingsView. The original wrapped its Form in a
//  NavigationView because Helium was a standalone app; here the view is pushed
//  from Facet's own NavigationStack, so only the content is kept.
//

import SwiftUI

struct HeliumSettingsView: View {
    @State private var apiKey: String = ""
    @State private var dateLocale: String = "en_US"
    @State private var hideSaveConfirmation: Bool = false
    @State private var debugBorder: Bool = false
    @State private var savedNotice: String?

    private let locales = ["en_US", "zh_CN"]

    var body: some View {
        Form {
            Section {
                HStack {
                    Text(L("Date Locale"))
                    Spacer()
                    Picker("", selection: $dateLocale) {
                        ForEach(locales, id: \.self) { locale in
                            Text(locale).tag(locale)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }

                HStack {
                    Text(L("Weather API Key"))
                    Spacer()
                    TextField("", text: $apiKey)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }

                Toggle(L("Hide save confirmation"), isOn: $hideSaveConfirmation)
                Toggle(L("Show debug border"), isOn: $debugBorder)
            } header: {
                Text(L("Widget Preferences"))
            } footer: {
                Text(L("QWeather dev API key, used by the weather widget. Date locale drives the date widget and weekday names."))
            }

            Section {
                Button(role: .destructive) {
                    do {
                        try UserDefaults.standard.deleteUserDefaults(forPath: USER_DEFAULTS_PATH)
                        savedNotice = L("Widget data cleared. Restart Facet to continue.")
                    } catch {
                        savedNotice = error.localizedDescription
                    }
                } label: {
                    Text(L("Reset widget data"))
                }
            } footer: {
                Text(L("Deletes every Helium widget set and preference. This does not touch Facet's own settings."))
            }

            Section {
                ForEach(Credits.all, id: \.title) { credit in
                    Link(destination: URL(string: credit.url)!) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(credit.title).bold()
                            Text(L(credit.contribution)).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text(L("Credits"))
            } footer: {
                Text(L("Helium widget engine by leminlimez, maintained by AsakuraFuuko. HUD hosting logic from TrollSpeed by Lessica."))
            }
        }
        .navigationTitle(L("Widget Settings"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(L("Save")) { saveChanges() }
            }
        }
        .onAppear(perform: loadSettings)
        .alert(L("Widget Settings"),
               isPresented: Binding(get: { savedNotice != nil }, set: { if !$0 { savedNotice = nil } })) {
            Button("OK", role: .cancel) { savedNotice = nil }
        } message: {
            Text(savedNotice ?? "")
        }
    }

    private func loadSettings() {
        dateLocale = UserDefaults.standard.string(forKey: "dateLocale", forPath: USER_DEFAULTS_PATH) ?? "en_US"
        apiKey = UserDefaults.standard.string(forKey: "apiKey", forPath: USER_DEFAULTS_PATH) ?? ""
        hideSaveConfirmation = UserDefaults.standard.bool(forKey: "hideSaveConfirmation", forPath: USER_DEFAULTS_PATH)
        debugBorder = UserDefaults.standard.bool(forKey: "debugBorder", forPath: USER_DEFAULTS_PATH)
    }

    private func saveChanges() {
        UserDefaults.standard.setValue(apiKey, forKey: "apiKey", forPath: USER_DEFAULTS_PATH)
        UserDefaults.standard.setValue(dateLocale, forKey: "dateLocale", forPath: USER_DEFAULTS_PATH)
        UserDefaults.standard.setValue(hideSaveConfirmation, forKey: "hideSaveConfirmation", forPath: USER_DEFAULTS_PATH)
        UserDefaults.standard.setValue(debugBorder, forKey: "debugBorder", forPath: USER_DEFAULTS_PATH)
        HeliumHUD.notifyReload()
        savedNotice = L("Settings saved.")
    }
}

/// Helium's upstream credits, kept for attribution.
struct Credits {
    let title: String
    let url: String
    let contribution: String

    static let all: [Credits] = [
        Credits(title: "LeminLimez", url: "https://github.com/leminlimez", contribution: "Widget engine & HUD"),
        Credits(title: "AsakuraFuuko", url: "https://github.com/AsakuraFuuko", contribution: "Helium fork & maintenance"),
        Credits(title: "Lessica", url: "https://github.com/Lessica/TrollSpeed", contribution: "TrollSpeed & assistive touch logic"),
        Credits(title: "BomberFish", url: "https://github.com/BomberFish", contribution: "UI improvements"),
    ]
}
