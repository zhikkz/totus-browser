// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Shared
import SummarizeKit
import XCTest

@testable import Client

final class TotusAIFeaturesTests: XCTestCase {
    func testAIControls_haveNothingToManage_withoutTheOnDeviceSummary() {
        XCTAssertFalse(AIControlsModel.hasAvailableFeatures(
            featureFlags: MockNimbusFeatureFlags(),
            summarizerConfiguration: MockSummarizerNimbusUtils()
        ))
    }

    func testAIControls_manageTheOnDeviceSummary() {
        let summarizer = MockSummarizerNimbusUtils()
        summarizer.isSummarizeFeatureEnabled = true

        XCTAssertTrue(AIControlsModel.hasAvailableFeatures(
            featureFlags: MockNimbusFeatureFlags(),
            summarizerConfiguration: summarizer
        ))
    }

    func testAIControls_followTheOtherFeaturesTheirPageLists() {
        for flag in [FeatureFlagID.translation, .quickAnswers] {
            let flags = MockNimbusFeatureFlags()
            flags.enabledFlags = [flag]

            XCTAssertTrue(AIControlsModel.hasAvailableFeatures(
                featureFlags: flags,
                summarizerConfiguration: MockSummarizerNimbusUtils()
            ), "\(flag)")
        }
    }

    func testSummaryInstructions_doNotComeFromRemoteSettings() {
        let subject = RemoteSummarizerConfigSource(summarizerNimbusUtils: MockSummarizerNimbusUtils())

        for contentType in [SummarizationContentType.generic, .recipe] {
            XCTAssertNil(subject.load(.appleSummarizer, contentType: contentType), "\(contentType)")
        }
    }

    func testWithoutAppleIntelligence_noCloudSummarizerIsMade() {
        let subject = DefaultSummarizerServiceFactory()
        let config = SummarizerConfig(instructions: "Summarize", options: ["model": "any-model"])

        for isHostedSummarizerEnabled in [false, true] {
            XCTAssertNil(subject.make(
                isAppleSummarizerEnabled: false,
                isHostedSummarizerEnabled: isHostedSummarizerEnabled,
                isAppAttestAuthEnabled: false,
                prefs: MockProfilePrefs(),
                config: config
            ), "hosted summarizer \(isHostedSummarizerEnabled)")
        }
        XCTAssertTrue(TotusPolicy.disabledFeatures.isSuperset(of: [.hostedSummarizer, .summarizerAppAttestAuth]))
    }
}
