// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Shared
import XCTest

import class MozillaAppServices.NimbusDisabled

@testable import Client

final class TotusPolicyTests: XCTestCase {
    func testTelemetryUploadIsOff() {
        XCTAssertFalse(TotusPolicy.isTelemetryUploadEnabled)
        XCTAssertFalse(TotusPolicy.isDailyUsagePingEnabled)
        XCTAssertFalse(TotusPolicy.areOptOutPingsEnabled)
    }

    func testTelemetryEndpointIsReservedInvalidDomain() throws {
        let url = try XCTUnwrap(URL(string: TotusPolicy.telemetryServerEndpoint))
        let host = try XCTUnwrap(url.host)
        XCTAssertTrue(host == "invalid" || host.hasSuffix(".invalid"), host)
    }

    func testRemoteServicesAreOff() {
        XCTAssertFalse(TotusPolicy.isCrashReportingEnabled)
        XCTAssertFalse(TotusPolicy.areRemoteExperimentsEnabled)
        XCTAssertFalse(TotusPolicy.isRemoteSettingsSyncEnabled)
        XCTAssertFalse(TotusPolicy.isBreachAlertsEnabled)
    }

    func testAccountRoutesAreRefused() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/pair"))
        let params = FxALaunchParams(entrypoint: .fxaDeepLinkNavigation, query: ["signin": "code"])

        XCTAssertFalse(TotusPolicy.allows(.fxaSignIn(params: params)))
        XCTAssertFalse(TotusPolicy.allows(.fxaPairing(url: url)))
        XCTAssertFalse(TotusPolicy.allows(.settings(section: .fxa)))
        XCTAssertTrue(TotusPolicy.allows(.settings(section: .general)))
        XCTAssertTrue(TotusPolicy.allows(.search(url: url, isPrivate: false)))
    }

    func testSentryHasNoDSN() {
        XCTAssertNil(DefaultSentry().dsn)
    }

    func testExperimentsUseBuiltInDefaults() {
        XCTAssertTrue(Experiments.shared is NimbusDisabled)
    }

    func testServiceKeysInInfoPlistAreEmpty() {
        let keys = [
            "SentryCloudDSN",
            "NimbusURL",
            "LiteLLMAPIKey",
            "LiteLLMAPIEndpoint",
            "LiteLLMAPIModel",
            "MozWallpaperURLScheme",
        ]
        for key in keys {
            let value = Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
            XCTAssertTrue(value.isEmpty, "\(key) is \(value)")
        }
    }

    func testDisabledFeaturesReadAsOffFromNimbusLayer() {
        let prefs = MockProfilePrefs()
        let subject = NimbusFeatureFlagLayer()
        for flag in TotusPolicy.disabledFeatures {
            XCTAssertFalse(subject.checkNimbusConfigFor(flag, with: prefs), "\(flag)")
        }
    }

    func testDisabledFeaturesIgnoreDebugOverrides() {
        let prefs = MockProfilePrefs()
        let subject = NimbusFeatureFlagLayer()
        for flag in TotusPolicy.disabledFeatures {
            if let debugKey = flag.debugKey {
                prefs.setBool(true, forKey: debugKey)
            }
            XCTAssertFalse(subject.checkNimbusConfigFor(flag, with: prefs), "\(flag)")
        }
    }

    func testDisabledFeaturesIgnoreUserPrefs() {
        let prefs = MockProfilePrefs()
        let layer = MockNimbusFeatureFlagLayer()
        layer.enabledFlags = TotusPolicy.disabledFeatures
        let subject = UserFeaturePreferenceManager(prefs: prefs, backendLayer: layer, userInterfaceIdiom: .phone)
        for flag in TotusPolicy.disabledFeatures {
            if let userPrefsKey = flag.userPrefsKey {
                prefs.setBool(true, forKey: userPrefsKey)
            }
            XCTAssertFalse(subject.getPreferenceFor(flag), "\(flag)")
        }
        XCTAssertTrue(layer.checkedFlags.isEmpty)
    }

    func testOtherFeaturesStillFollowUserPrefs() {
        let prefs = MockProfilePrefs()
        let subject = UserFeaturePreferenceManager(
            prefs: prefs,
            backendLayer: MockNimbusFeatureFlagLayer(),
            userInterfaceIdiom: .phone
        )
        XCTAssertFalse(TotusPolicy.disabledFeatures.contains(.googleLens))

        subject.setPreferenceFor(.googleLens, to: true)
        XCTAssertTrue(subject.getPreferenceFor(.googleLens))

        subject.setPreferenceFor(.googleLens, to: false)
        XCTAssertFalse(subject.getPreferenceFor(.googleLens))
    }
}
