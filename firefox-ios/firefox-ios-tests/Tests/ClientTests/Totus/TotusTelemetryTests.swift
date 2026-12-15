// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Glean
import XCTest

@testable import Client

final class TotusTelemetryTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Glean.shared.enableTestingMode()
        Glean.shared.resetGlean(clearStores: true)
    }

    override func tearDown() {
        super.tearDown()
    }

    /// Glean starts with collection off, so the settings switch has nothing to do. A switch sent to Glean
    /// before it starts would run after the start, so the wrapper must not send one at all.
    func testGleanWrapper_setUploadNeverSwitchesCollection() {
        for isEnabled in [false, true] {
            DefaultGleanWrapper().setUpload(isEnabled: isEnabled)
            GleanMetrics.InstalledMozillaProducts.focus.set(isEnabled)
            XCTAssertEqual(GleanMetrics.InstalledMozillaProducts.focus.testGetValue(), isEnabled)
        }
    }

    @MainActor
    func testBackgroundMetrics_doNotLookForOtherApps() {
        let profile = makeProfile()
        Self.setupTelemetry(with: profile)
        TelemetryWrapper.shared.setup(profile: profile)
        defer { Self.tearDownTelemetry() }

        TelemetryWrapper.shared.recordEnteredBackgroundPreferenceMetrics()

        XCTAssertNotNil(GleanMetrics.Search.defaultEngine.testGetValue(), "the background metrics were not recorded")
        XCTAssertNil(GleanMetrics.InstalledMozillaProducts.focus.testGetValue())
        XCTAssertNil(GleanMetrics.InstalledMozillaProducts.klar.testGetValue())
    }
}
