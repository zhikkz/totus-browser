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
    case recoveryRequired
}

/// Only the random transaction ID goes in the profile list. The old value stays in the keychain.
struct TotusCredentialUndo: Codable, Sendable {
    let transactionID: UUID
    let profileID: UUID
    let previous: TotusProxyCredential?
}

protocol TotusProxyCredentialStoring: Sendable {
    func credential(for profileID: UUID) throws -> TotusProxyCredential?
    /// Saves `credential` for the profile, or deletes the saved one when it is nil.
    func setCredential(_ credential: TotusProxyCredential?, for profileID: UUID) throws
    func undoRecord() throws -> TotusCredentialUndo?
    func setUndoRecord(_ record: TotusCredentialUndo?) throws
    /// Deletes every profile's credential and the pending change.
    func removeAll() throws
}

/// Keeps proxy usernames and passwords in the keychain, one item per profile. Items stay on this device: they are
/// not synchronized, not in backups restored to another device, and never part of an exported profile.
struct TotusKeychainProxyCredentialStore: TotusProxyCredentialStoring {
    static let defaultService = "totus.proxy-credential"
    private static let undoAccount = "pending-change"

    let service: String
    var updateItem: @Sendable (CFDictionary, CFDictionary) -> OSStatus = { SecItemUpdate($0, $1) }

    init(service: String = Self.defaultService) {
        self.service = service
    }

    func credential(for profileID: UUID) throws -> TotusProxyCredential? {
        guard let data = try read(account: profileID.uuidString) else { return nil }
        if let value = try? PropertyListDecoder().decode(TotusProxyCredential.self, from: data) {
            return value
        }
        // Earlier releases used JSON inside the keychain.
        guard let legacy = try? JSONDecoder().decode(TotusProxyCredential.self, from: data) else {
            throw TotusProxyCredentialError.unreadable
        }
        return legacy
    }

    func setCredential(_ credential: TotusProxyCredential?, for profileID: UUID) throws {
        try write(credential, account: profileID.uuidString)
    }

    func undoRecord() throws -> TotusCredentialUndo? {
        guard let data = try read(account: Self.undoAccount) else { return nil }
        guard let record = try? PropertyListDecoder().decode(TotusCredentialUndo.self, from: data) else {
            throw TotusProxyCredentialError.unreadable
        }
        return record
    }

    func setUndoRecord(_ record: TotusCredentialUndo?) throws {
        try write(record, account: Self.undoAccount)
    }

    func removeAll() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: false,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw TotusProxyCredentialError.keychain(status)
        }
    }

    private func read(account: String) throws -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { throw TotusProxyCredentialError.unreadable }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw TotusProxyCredentialError.keychain(status)
        }
    }

    private func write<Value: Encodable>(_ value: Value?, account: String) throws {
        let query = baseQuery(account: account)
        guard let value else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw TotusProxyCredentialError.keychain(status)
            }
            return
        }
        guard let data = try? PropertyListEncoder().encode(value) else { throw TotusProxyCredentialError.unreadable }
        let attributes = [kSecValueData as String: data] as CFDictionary
        var status = updateItem(query as CFDictionary, attributes)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
            if status == errSecDuplicateItem {
                status = updateItem(query as CFDictionary, attributes)
            }
        }
        guard status == errSecSuccess else { throw TotusProxyCredentialError.keychain(status) }
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
    }
}
