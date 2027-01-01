// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// The values that keep Totus from talking to Mozilla services.
///
/// Upstream code stays in place; Totus turns each service off where it starts. The network capture in CI
/// is the final check, since not every request goes through URLSession.
enum TotusPolicy {
    /// Glean still records locally, but upload is off from the first launch.
    static let isTelemetryUploadEnabled = false

    /// Pings that ignore the upload switch (`follows_collection_enabled: false`).
    static let isDailyUsagePingEnabled = false
    static let areOptOutPingsEnabled = false

    /// The `.invalid` top-level domain is reserved by RFC 2606 and never resolves.
    static let telemetryServerEndpoint = "https://telemetry.invalid"

    static let isCrashReportingEnabled = false

    /// Nimbus is replaced by `NimbusDisabled`, so every feature uses the defaults built into the app.
    static let areRemoteExperimentsEnabled = false

    /// Bundled Remote Settings data is still read, but never synced, and no collection gets a client.
    static let isRemoteSettingsSyncEnabled = false

    /// Breach alerts for saved passwords download their data from a Mozilla service.
    static let isBreachAlertsEnabled = false

    /// Send to Device shares tabs through a Mozilla account, so the share sheet leaves it out.
    static let isSendToDeviceEnabled = false

    /// Whether a link, QR code or shortcut may open `route`. Sign-in links, pairing codes and the account
    /// settings page lead to the Mozilla account, which Totus hides.
    static func allows(_ route: Route) -> Bool {
        switch route {
        case .fxaSignIn, .fxaPairing, .settings(section: .fxa):
            return false
        default:
            return true
        }
    }

    /// Features that need Mozilla servers, contact third parties on their own, or show Mozilla marketing.
    /// Their flags read as off, whatever Nimbus defaults or the debug menu say.
    static let disabledFeatures: Set<FeatureFlagID> = [
        .adsClient,
        .checkForReinstalls,
        .firefoxJpGuideDefaultSite,
        .firefoxSuggestFeature,
        .foxDash,
        .hntSponsoredShortcuts,
        .homepageStoryCategories,
        .hostedSummarizer,
        .hostedSummarizerShakeGesture,
        .hostedSummarizerToolbarEntrypoint,
        .improvedAppStoreReviewTriggerFeature,
        .microsurvey,
        .multiDayOnboarding,
        .quickAnswers,
        .quickAnswersFollowUp,
        .quickAnswersOptInRedesign,
        .quickAnswersReturnToAnswer,
        .relayIntegration,
        .reportBrokenSite,
        .sentFromFirefox,
        .sentFromFirefoxTreatmentA,
        .summarizerAppAttestAuth,
        .tosFeature,
        .touFeature,
        .touNotificationRedesign,
        .translation,
        .translationLanguagePicker,
        .videoIntroOnboarding,
        .vpnFeature,
        .vpnLeakGuardToast,
        .vpnOnboardingSheet,
        .vpnReconnectAtLaunch,
        .vpnStatusPill,
        .wallpaperEngagementSheet,
        .waybackMachine,
    ]
}
