// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import Shared
import UIKit

/// The kind and screen of a device, as pages see it: logical points in portrait, and points to pixels.
struct TotusDeviceDescription: Equatable, Sendable {
    enum Family: String, Codable, CaseIterable, Sendable {
        case iPhone
        case iPad
    }

    var family: Family
    var screenWidth: Int
    var screenHeight: Int
    var scale: Int

    init(family: Family, screenWidth: Int, screenHeight: Int, scale: Int) {
        self.family = family
        self.screenWidth = min(screenWidth, screenHeight)
        self.screenHeight = max(screenWidth, screenHeight)
        self.scale = scale
    }

    /// The device the app runs on.
    @MainActor
    static func current() -> TotusDeviceDescription {
        let screen = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.screen }.first
            ?? .main
        return TotusDeviceDescription(family: UIDeviceDetails.userInterfaceIdiom == .pad ? .iPad : .iPhone,
                                      screenWidth: Int(screen.bounds.width),
                                      screenHeight: Int(screen.bounds.height),
                                      scale: Int(screen.scale))
    }
}

/// A real iPhone or iPad a profile can present itself as. Only models with the same family and screen as the device
/// are offered, so the screen pages read always fits their layout; such models look the same to pages, and the
/// template mostly names the device. The User-Agent keeps the Safari version of the device's own WebKit.
struct TotusDeviceTemplate: Equatable, Identifiable, Sendable {
    /// The template of the device itself, for a profile moved to a device none of the models matches.
    static let thisDeviceID = "this-device"

    let id: String
    /// Apple's name for the model, the same in every language.
    let name: String
    let device: TotusDeviceDescription

    private init(_ id: String,
                 _ name: String,
                 _ family: TotusDeviceDescription.Family,
                 _ width: Int,
                 _ height: Int,
                 scale: Int) {
        self.id = id
        self.name = name
        self.device = TotusDeviceDescription(family: family, screenWidth: width, screenHeight: height, scale: scale)
    }

    static let all: [TotusDeviceTemplate] = [
        TotusDeviceTemplate("iphone-se-2", "iPhone SE (2nd generation)", .iPhone, 375, 667, scale: 2),
        TotusDeviceTemplate("iphone-se-3", "iPhone SE (3rd generation)", .iPhone, 375, 667, scale: 2),
        TotusDeviceTemplate("iphone-11", "iPhone 11", .iPhone, 414, 896, scale: 2),
        TotusDeviceTemplate("iphone-11-pro", "iPhone 11 Pro", .iPhone, 375, 812, scale: 3),
        TotusDeviceTemplate("iphone-11-pro-max", "iPhone 11 Pro Max", .iPhone, 414, 896, scale: 3),
        TotusDeviceTemplate("iphone-12-mini", "iPhone 12 mini", .iPhone, 375, 812, scale: 3),
        TotusDeviceTemplate("iphone-12", "iPhone 12", .iPhone, 390, 844, scale: 3),
        TotusDeviceTemplate("iphone-12-pro", "iPhone 12 Pro", .iPhone, 390, 844, scale: 3),
        TotusDeviceTemplate("iphone-12-pro-max", "iPhone 12 Pro Max", .iPhone, 428, 926, scale: 3),
        TotusDeviceTemplate("iphone-13-mini", "iPhone 13 mini", .iPhone, 375, 812, scale: 3),
        TotusDeviceTemplate("iphone-13", "iPhone 13", .iPhone, 390, 844, scale: 3),
        TotusDeviceTemplate("iphone-13-pro", "iPhone 13 Pro", .iPhone, 390, 844, scale: 3),
        TotusDeviceTemplate("iphone-13-pro-max", "iPhone 13 Pro Max", .iPhone, 428, 926, scale: 3),
        TotusDeviceTemplate("iphone-14", "iPhone 14", .iPhone, 390, 844, scale: 3),
        TotusDeviceTemplate("iphone-14-plus", "iPhone 14 Plus", .iPhone, 428, 926, scale: 3),
        TotusDeviceTemplate("iphone-14-pro", "iPhone 14 Pro", .iPhone, 393, 852, scale: 3),
        TotusDeviceTemplate("iphone-14-pro-max", "iPhone 14 Pro Max", .iPhone, 430, 932, scale: 3),
        TotusDeviceTemplate("iphone-15", "iPhone 15", .iPhone, 393, 852, scale: 3),
        TotusDeviceTemplate("iphone-15-plus", "iPhone 15 Plus", .iPhone, 430, 932, scale: 3),
        TotusDeviceTemplate("iphone-15-pro", "iPhone 15 Pro", .iPhone, 393, 852, scale: 3),
        TotusDeviceTemplate("iphone-15-pro-max", "iPhone 15 Pro Max", .iPhone, 430, 932, scale: 3),
        TotusDeviceTemplate("iphone-16", "iPhone 16", .iPhone, 393, 852, scale: 3),
        TotusDeviceTemplate("iphone-16-plus", "iPhone 16 Plus", .iPhone, 430, 932, scale: 3),
        TotusDeviceTemplate("iphone-16-pro", "iPhone 16 Pro", .iPhone, 402, 874, scale: 3),
        TotusDeviceTemplate("iphone-16-pro-max", "iPhone 16 Pro Max", .iPhone, 440, 956, scale: 3),
        TotusDeviceTemplate("iphone-16e", "iPhone 16e", .iPhone, 390, 844, scale: 3),
        TotusDeviceTemplate("iphone-17", "iPhone 17", .iPhone, 402, 874, scale: 3),
        TotusDeviceTemplate("iphone-17-pro", "iPhone 17 Pro", .iPhone, 402, 874, scale: 3),
        TotusDeviceTemplate("iphone-17-pro-max", "iPhone 17 Pro Max", .iPhone, 440, 956, scale: 3),
        TotusDeviceTemplate("iphone-air", "iPhone Air", .iPhone, 420, 912, scale: 3),
        TotusDeviceTemplate("ipad-9", "iPad (9th generation)", .iPad, 810, 1080, scale: 2),
        TotusDeviceTemplate("ipad-10", "iPad (10th generation)", .iPad, 820, 1180, scale: 2),
        TotusDeviceTemplate("ipad-a16", "iPad (A16)", .iPad, 820, 1180, scale: 2),
        TotusDeviceTemplate("ipad-mini-6", "iPad mini (6th generation)", .iPad, 744, 1133, scale: 2),
        TotusDeviceTemplate("ipad-mini-a17-pro", "iPad mini (A17 Pro)", .iPad, 744, 1133, scale: 2),
        TotusDeviceTemplate("ipad-air-5", "iPad Air (5th generation)", .iPad, 820, 1180, scale: 2),
        TotusDeviceTemplate("ipad-air-11-m2", "iPad Air 11-inch (M2)", .iPad, 820, 1180, scale: 2),
        TotusDeviceTemplate("ipad-air-13-m2", "iPad Air 13-inch (M2)", .iPad, 1024, 1366, scale: 2),
        TotusDeviceTemplate("ipad-air-11-m3", "iPad Air 11-inch (M3)", .iPad, 820, 1180, scale: 2),
        TotusDeviceTemplate("ipad-air-13-m3", "iPad Air 13-inch (M3)", .iPad, 1024, 1366, scale: 2),
        TotusDeviceTemplate("ipad-pro-11-4", "iPad Pro 11-inch (4th generation)", .iPad, 834, 1194, scale: 2),
        TotusDeviceTemplate("ipad-pro-12-9-6", "iPad Pro 12.9-inch (6th generation)", .iPad, 1024, 1366, scale: 2),
        TotusDeviceTemplate("ipad-pro-11-m4", "iPad Pro 11-inch (M4)", .iPad, 834, 1210, scale: 2),
        TotusDeviceTemplate("ipad-pro-13-m4", "iPad Pro 13-inch (M4)", .iPad, 1032, 1376, scale: 2),
    ]

    /// What Safari reports as `navigator.hardwareConcurrency` on the model. WebKit reports 8 on a device with eight
    /// or more cores, as the iPads with an M chip have, and 4 on the others.
    var hardwareConcurrency: Int {
        Self.eightCoreIDs.contains(id) ? 8 : 4
    }

    private static let eightCoreIDs: Set<String> = [
        "ipad-air-5", "ipad-air-11-m2", "ipad-air-13-m2", "ipad-air-11-m3", "ipad-air-13-m3", "ipad-pro-11-4",
        "ipad-pro-12-9-6", "ipad-pro-11-m4", "ipad-pro-13-m4",
    ]

    static func template(withID id: String) -> TotusDeviceTemplate? {
        all.first { $0.id == id }
    }

    /// The models whose pages read the same screen as `device`'s.
    static func matching(_ device: TotusDeviceDescription) -> [TotusDeviceTemplate] {
        all.filter { $0.device == device }
    }
}
