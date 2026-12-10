// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import Security

struct TotusProxyCredential: Codable, Equatable, Sendable {
    var username: String
    var password: String
}

enum TotusProxyCredentialError: Error, Equatable {
    case keychain(OSStatus)
    case unreadable
}

protocol TotusProxyCredentialStoring: Sendable {
    func credential(for profileID: UUID) throws -> TotusProxyCredential?
    /// Saves `credential` for the profile, or deletes the saved one when it is nil.
    func setCredential(_ credential: TotusProxyCredential?, for profileID: UUID) throws
}

/// Keeps proxy usernames and passwords in the keychain, one item per profile. Items stay on this device: they are
/// not synchronized, not in backups restored to another device, and never part of an exported profile.
struct TotusKeychainProxyCredentialStore: TotusProxyCredentialStoring {
    static let defaultService = "totus.proxy-credential"

    let service: String

    init(service: String = Self.defaultService) {
        self.service = service
    }

    func credential(for profileID: UUID) throws -> TotusProxyCredential? {
        var query = baseQuery(for: profileID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data,
                  let credential = try? JSONDecoder().decode(TotusProxyCredential.self, from: data) else {
                throw TotusProxyCredentialError.unreadable
            }
            return credential
        case errSecItemNotFound:
            return nil
        default:
            throw TotusProxyCredentialError.keychain(status)
        }
    }

    func setCredential(_ credential: TotusProxyCredential?, for profileID: UUID) throws {
        let deleteStatus = SecItemDelete(baseQuery(for: profileID) as CFDictionary)
        guard deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound else {
            throw TotusProxyCredentialError.keychain(deleteStatus)
        }
        guard let credential else { return }

        var item = baseQuery(for: profileID)
        item[kSecValueData as String] = try JSONEncoder().encode(credential)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw TotusProxyCredentialError.keychain(status) }
    }

    private func baseQuery(for profileID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: profileID.uuidString,
            kSecAttrSynchronizable as String: false,
        ]
    }
}
