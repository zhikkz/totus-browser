// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import WebKit

/// Upstream compiles the ad-block list when Remote Settings syncs it. Totus ships the list in the app and
/// never syncs, so startup compiles it instead, once the rule store has been cleaned up.
extension ContentBlocker {
    static let totusAdBlockerVersionKey = "TotusAdBlockerListVersion"

    /// Set at launch. Startup compiles the bundled list only while this returns true; turning the setting on
    /// later compiles it through upstream's `reloadAdBlockerList()`.
    static var totusIsAdBlockingEnabled: (@MainActor () -> Bool)?

    /// Called when startup has settled the rule store.
    @discardableResult
    func totusSetupDidComplete() -> Task<Void, Never>? {
        guard let isEnabled = Self.totusIsAdBlockingEnabled, isEnabled() else { return nil }
        return Task {
            _ = await totusCompileBundledAdBlockerListIfNeeded()
        }
    }

    /// Compiles the bundled list unless this build's copy is already compiled.
    /// - Parameter version: identifies the bundled copy, see `TotusBundledAdBlockerList.version`.
    /// - Returns: whether the compiled rules are now this build's list.
    @discardableResult
    func totusCompileBundledAdBlockerListIfNeeded(
        version: String? = TotusBundledAdBlockerList().version()
    ) async -> Bool {
        let defaults = UserDefaults.standard
        let identifier = ASAdBlockerListFetcher.adBlockerRecordID
        let isCompiled = await totusHasContentRuleList(identifier)
        if isCompiled, let version, defaults.string(forKey: Self.totusAdBlockerVersionKey) == version {
            return true
        }
        if !isCompiled {
            // The cached hash can outlive the compiled rules, and while it matches, nothing is compiled.
            defaults.removeObject(forKey: identifier)
        }
        await reloadAdBlockerList()
        guard await totusHasContentRuleList(identifier) else { return false }
        defaults.set(version, forKey: Self.totusAdBlockerVersionKey)
        prefsChanged()
        return true
    }

    func totusHasContentRuleList(_ identifier: String) async -> Bool {
        guard let ruleStore else { return false }
        return await withCheckedContinuation { continuation in
            ruleStore.lookUpContentRuleList(forIdentifier: identifier) { rule, _ in
                continuation.resume(returning: rule != nil)
            }
        }
    }
}
