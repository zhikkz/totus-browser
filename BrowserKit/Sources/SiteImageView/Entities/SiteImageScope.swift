// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

#if TOTUS
import Foundation

/// The profile a site image is shown for: its proxy fetches the image and its caches keep it. An image shown
/// without one is never fetched: it comes from the bundle or a cache of its own, or is a letter.
public struct SiteImageScope: Hashable, Sendable {
    /// nil is the default profile.
    public let profileID: UUID?
    public let isPrivate: Bool

    public init(profileID: UUID?, isPrivate: Bool) {
        self.profileID = profileID
        self.isPrivate = isPrivate
    }
}

public extension SiteImageModel {
    init(id: UUID,
         imageType: SiteImageType,
         siteURL: URL,
         siteResource: SiteResource? = nil,
         totusScope: SiteImageScope?) {
        self.init(id: id, imageType: imageType, siteURL: siteURL, siteResource: siteResource)
        self.totusScope = totusScope
    }

    /// The key of the image's in-flight request: the same site in two profiles is two requests.
    var totusRequestKey: String {
        guard let totusScope else { return "none|\(cacheKey)" }
        let profile = totusScope.profileID?.uuidString ?? "default"
        return "\(profile)|\(totusScope.isPrivate ? "private" : "normal")|\(cacheKey)"
    }
}

public extension FaviconImageViewModel {
    init(siteURLString: String? = nil,
         siteResource: SiteResource? = nil,
         faviconCornerRadius: CGFloat = 4,
         totusScope: SiteImageScope?) {
        self.init(siteURLString: siteURLString, siteResource: siteResource, faviconCornerRadius: faviconCornerRadius)
        self.totusScope = totusScope
    }
}
#endif
