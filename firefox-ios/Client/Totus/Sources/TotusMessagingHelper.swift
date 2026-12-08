// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

import protocol MozillaAppServices.NimbusMessagingHelperProtocol

/// Evaluates onboarding and message conditions without Nimbus targeting.
///
/// Only the literal `true` passes, so onboarding cards marked `ALWAYS` still show,
/// while every targeted message and survey stays hidden.
final class TotusMessagingHelper: NimbusMessagingHelperProtocol {
    func evalJexl(expression: String) throws -> Bool {
        return expression.trimmingCharacters(in: .whitespacesAndNewlines) == "true"
    }

    func evalJexlDebug(expression: String) throws -> String {
        return #"{"success": true, "result": \#(try evalJexl(expression: expression))}"#
    }

    func getUuid(template: String) -> String? {
        return nil
    }

    func stringFormat(template: String, uuid: String?) -> String {
        return template
    }

    func clearCache() {}
}
