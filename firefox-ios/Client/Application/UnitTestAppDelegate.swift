// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Shared
import UIKit
import MozillaAppServices

@objc(UnitTestAppDelegate)
final class UnitTestAppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     willFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        /// Initialize app services ( including NSS ). Must be called before any other calls to rust components.
        /// This needs to be called early on, otherwise stuff like enc/dec fails.
        MozillaAppServices.initialize()
        return true
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Remove any cached scene configurations to ensure that
        // TestingAppDelegate.application(_:configurationForConnecting:options:) is called
        // and TestingSceneDelegate will be used when running unit tests.
        // NOTE: THIS IS PRIVATE API AND MAY BREAK IN THE FUTURE!
        for sceneSession in application.openSessions {
            application.perform(Selector(("_removeSessionFromSessionSet:")), with: sceneSession)
        }
        UserDefaults.standard.setValue(true, forKey: "_FennecLaunchedUnitTestDelegate")
#if TOTUS
        // TOTUS: requests outside web views take their User-Agent from `TotusNetwork`. Here it answers at once, so
        // tests of the request clients do not wait for WebKit; TotusUserAgentTests cover the app's reader.
        TotusNetwork.shared.setIdentity(UnitTestRequestIdentity())
        // TOTUS: only the default profile, without a proxy, and nothing written to disk.
        TotusProfileManager.shared.start(store: UnitTestProfileStore())
#endif
        return true
    }

    // MARK: UISceneSession Lifecycle
    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let sceneConfiguration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        sceneConfiguration.delegateClass = UnitTestSceneDelegate.self
        sceneConfiguration.storyboard = nil

        return sceneConfiguration
    }
}

#if TOTUS
private struct UnitTestRequestIdentity: TotusRequestIdentity {
    func mobileUserAgent() async throws -> String {
        return UserAgent.mobileUserAgent()
    }

    func standardUserAgent() async throws -> String {
        return UserAgent.mobileUserAgent()
    }
}

private struct UnitTestProfileStore: TotusProfileStoring {
    func load() -> TotusProfileList { .initial }
    func save(_ list: TotusProfileList) throws {}
    func removeData(for profileID: UUID) throws {}
    func profileIDsWithData() throws -> [UUID] { [] }
    func moveListAside() throws {}
}
#endif
