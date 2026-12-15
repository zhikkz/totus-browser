// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

extension AIControlsModel {
    /// Whether the device has an AI feature for the AI controls page to manage: the same features the page lists.
    /// Totus has no cloud AI, so this is the system's on-device page summary, where Apple Intelligence can run it.
    static func hasAvailableFeatures(
        featureFlags: FeatureFlagProviding,
        summarizerConfiguration: SummarizerNimbusUtils
    ) -> Bool {
        return summarizerConfiguration.isSummarizeFeatureEnabled
            || featureFlags.isEnabled(.translation)
            || featureFlags.isEnabled(.quickAnswers)
    }
}
