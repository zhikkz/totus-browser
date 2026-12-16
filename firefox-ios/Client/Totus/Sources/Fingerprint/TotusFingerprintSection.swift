// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import SwiftUI

enum TotusFingerprintIdentifiers {
    static let toggle = "TotusProfiles.Fingerprint"
    static let timeZone = "TotusProfiles.Fingerprint.TimeZone"
    static let location = "TotusProfiles.Fingerprint.Location"
    static let latitude = "TotusProfiles.Fingerprint.Latitude"
    static let longitude = "TotusProfiles.Fingerprint.Longitude"
    static let noise = "TotusProfiles.Fingerprint.Noise"
    static let newNoise = "TotusProfiles.Fingerprint.NewNoise"

    static func timeZoneRow(_ identifier: String?) -> String {
        "TotusProfiles.Fingerprint.TimeZone." + (identifier ?? "Device")
    }
}

/// The profile editor's fingerprint settings. `new` gives a profile that never had a fingerprint its first one.
struct TotusFingerprintSection: View {
    @Binding var draft: TotusProfileDraft
    let new: @MainActor () -> TotusFingerprintSettings

    var body: some View {
        typealias Strings = TotusStrings.Profiles
        return Section {
            Toggle(Strings.fingerprint, isOn: usesFingerprint.animation())
                .accessibilityIdentifier(TotusFingerprintIdentifiers.toggle)
            if draft.usesFingerprint {
                NavigationLink {
                    TotusTimeZoneList(selection: setting(\.timeZone, otherwise: nil))
                } label: {
                    LabeledContent(Strings.timeZone, value: timeZoneSummary)
                }
                .accessibilityIdentifier(TotusFingerprintIdentifiers.timeZone)
                Picker(Strings.location, selection: setting(\.geolocation.mode, otherwise: .ask).animation()) {
                    Text(Strings.locationAsk).tag(TotusGeolocationSetting.Mode.ask)
                    Text(Strings.locationDeny).tag(TotusGeolocationSetting.Mode.deny)
                    Text(Strings.locationFixed).tag(TotusGeolocationSetting.Mode.fixed)
                }
                .accessibilityIdentifier(TotusFingerprintIdentifiers.location)
                if draft.fingerprint?.geolocation.mode == .fixed {
                    coordinate(Strings.latitude, \.geolocation.latitude, TotusFingerprintIdentifiers.latitude)
                    coordinate(Strings.longitude, \.geolocation.longitude, TotusFingerprintIdentifiers.longitude)
                }
                Toggle(Strings.noise, isOn: setting(\.addsNoise, otherwise: false).animation())
                    .accessibilityIdentifier(TotusFingerprintIdentifiers.noise)
                if draft.fingerprint?.addsNoise == true {
                    Button(Strings.newNoise) { draft.renewNoise() }
                        .accessibilityIdentifier(TotusFingerprintIdentifiers.newNoise)
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if draft.problems.contains(.invalidLocation) {
                    Text(Strings.invalidLocation).foregroundStyle(.red)
                }
                Text(Strings.fingerprintFooter)
            }
        }
    }

    private var timeZoneSummary: String {
        guard let identifier = draft.fingerprint?.timeZone else { return TotusStrings.Profiles.deviceTimeZone }
        return "\(TotusTimeZoneChoices.city(of: identifier)) (\(TotusTimeZoneChoices.offset(of: identifier)))"
    }

    private var usesFingerprint: Binding<Bool> {
        Binding(get: { draft.usesFingerprint }, set: { draft.setUsesFingerprint($0, new: new()) })
    }

    private func setting<Value>(_ keyPath: WritableKeyPath<TotusFingerprintSettings, Value>,
                                otherwise value: Value) -> Binding<Value> {
        Binding(get: { draft.fingerprint?[keyPath: keyPath] ?? value },
                set: { draft.fingerprint?[keyPath: keyPath] = $0 })
    }

    private func coordinate(_ title: String,
                            _ keyPath: WritableKeyPath<TotusFingerprintSettings, Double>,
                            _ identifier: String) -> some View {
        LabeledContent(title) {
            TextField(title, value: setting(keyPath, otherwise: 0), format: .number.precision(.fractionLength(0...6)))
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
                .accessibilityIdentifier(identifier)
        }
    }
}

/// The time zones, searchable, with the device's own first. Choosing one goes back to the editor.
private struct TotusTimeZoneList: View {
    @Binding var selection: String?
    @State private var query = ""
    @Environment(\.dismiss)
    private var dismiss

    var body: some View {
        List {
            if query.isEmpty {
                row(nil, title: TotusStrings.Profiles.deviceTimeZone, subtitle: nil)
            }
            ForEach(TotusTimeZoneChoices.identifiers(matching: query), id: \.self) { identifier in
                row(identifier,
                    title: "\(TotusTimeZoneChoices.city(of: identifier)) (\(TotusTimeZoneChoices.offset(of: identifier)))",
                    subtitle: [identifier, TotusTimeZoneChoices.name(of: identifier)].compactMap { $0 }
                        .joined(separator: " · "))
            }
        }
        .searchable(text: $query)
        .navigationTitle(TotusStrings.Profiles.timeZone)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ identifier: String?, title: String, subtitle: String?) -> some View {
        Button {
            selection = identifier
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(title).foregroundStyle(.primary)
                    if let subtitle {
                        Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if selection == identifier {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
        }
        .accessibilityIdentifier(TotusFingerprintIdentifiers.timeZoneRow(identifier))
        .accessibilityAddTraits(selection == identifier ? .isSelected : [])
    }
}
