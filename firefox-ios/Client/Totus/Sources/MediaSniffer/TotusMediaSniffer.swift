// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import WebKit

/// What `TotusMediaCollector.js` tells the app.
enum TotusMediaMessage: Equatable, Sendable {
    /// A playlist, a manifest or a whole file, by its http or https URL without the fragment.
    case media(url: URL, mimeType: String?, source: String)
    /// The page feeds a player through MediaSource.
    case mediaSource(mimeType: String?, source: String)
    /// The page uses DRM.
    case protected(keySystem: String?, source: String)
}

/// Keeps the media the current page of a tab plays, from the messages of `TotusMediaCollector.js` in its isolated
/// content world. A message from another world, without the native token, or with a field that is not a short string
/// is ignored. A page that uses DRM is marked protected and offers nothing until the tab commits another page. A page
/// that was open when media sniffing was turned off offers nothing either, even once it is on again, so turning it off
/// and on cannot lift that mark.
@MainActor
final class TotusMediaSniffer: TabContentScript {
    /// The message handler's name and the name of the collector's content world.
    nonisolated static let handlerName = "totusMedia"
    nonisolated static let maxURLLength = 4096
    nonisolated static let maxTextLength = 255
    nonisolated static let maxSourceLength = 32

    private let nativeToken: String
    private let isEnabled: @MainActor () -> Bool
    /// Media sniffing was on when the current page committed and has not been turned off since.
    private var isCollecting: Bool
    private(set) var page = TotusPageMedia()
    /// The main-frame URL of the page `page` is for.
    private(set) var pageURL: URL?
    /// Called with the page's media after they change.
    var onChange: (@MainActor (TotusPageMedia) -> Void)?
    /// The video list on screen for this tab, kept up to date.
    weak var list: TotusMediaListModel?
    /// The main frame's document when its response said it is a video, until its page commits.
    private var expectedDocument: TotusMediaMessage?

    /// `isEnabled` tells whether media sniffing is on.
    init(nativeToken: String, isEnabled: @escaping @MainActor () -> Bool = { true }) {
        self.nativeToken = nativeToken
        self.isEnabled = isEnabled
        isCollecting = isEnabled()
    }

    static func name() -> String {
        return "TotusMediaSniffer"
    }

    func scriptMessageHandlerNames() -> [String]? {
        return [Self.handlerName]
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceiveScriptMessage message: WKScriptMessage
    ) {
        guard message.world.name == Self.handlerName,
              let parsed = Self.message(from: message.body, token: nativeToken)
        else { return }
        receive(parsed, isFromMainFrame: message.frameInfo.isMainFrame)
    }

    /// Returns whether the page's media changed.
    @discardableResult
    func receive(_ message: TotusMediaMessage, isFromMainFrame: Bool) -> Bool {
        guard isCollecting else { return false }
        let changed: Bool
        switch message {
        case let .media(url, mimeType, _):
            guard let kind = TotusMediaClassifier.kind(url: url, mimeType: mimeType) else { return false }
            changed = page.add(TotusMediaCandidate(url: url,
                                                   kind: kind,
                                                   mimeType: mimeType,
                                                   isFromMainFrame: isFromMainFrame))
        case .mediaSource:
            changed = page.noteMediaSource()
        case let .protected(keySystem, source):
            changed = page.markProtected(keySystem ?? source)
        }
        if changed {
            notifyChange()
        }
        return changed
    }

    /// Starts over for the page the tab's main frame committed, with its document when that is a video.
    func pageDidChange(to url: URL?) {
        isCollecting = isEnabled()
        pageURL = url
        let document = expectedDocument
        expectedDocument = nil
        clear()
        if let document, case let .media(documentURL, _, _) = document, documentURL == url.map(Self.withoutFragment) {
            receive(document, isFromMainFrame: true)
        }
    }

    /// Media sniffing was turned on or off: off, what was found goes at once; on, the next page is the first to add
    /// media.
    func settingDidChange() {
        guard !isEnabled() else { return }
        isCollecting = false
        clear()
    }

    /// Marks the page protected because what it plays turned out to use DRM, and returns its media then.
    func markProtected(_ reason: String) -> TotusPageMedia {
        receive(.protected(keySystem: reason, source: "playlist"), isFromMainFrame: true)
        return page
    }

    /// A frame's document, by the MIME type of its response: a video, a playlist or a manifest is media of the page.
    /// The main frame's waits for its page to commit; a frame's inside the page is added at once.
    func receiveDocument(_ url: URL, mimeType: String?, isForMainFrame: Bool) {
        let isMedia = mimeType.flatMap(TotusMediaClassifier.kind(mimeType:)) != nil && TotusMediaURL.isFetchable(url)
        let message = TotusMediaMessage.media(url: Self.withoutFragment(url), mimeType: mimeType, source: "document")
        if isForMainFrame {
            expectedDocument = isMedia ? message : nil
        } else if isMedia {
            receive(message, isFromMainFrame: false)
        }
    }

    private func clear() {
        guard page != TotusPageMedia() else { return }
        page = TotusPageMedia()
        notifyChange()
    }

    private func notifyChange() {
        onChange?(page)
        list?.update(page)
    }

    /// The message in a body from the collector, or nil unless it carries `token` and every field is a string of a
    /// sane length.
    nonisolated static func message(from body: Any, token: String) -> TotusMediaMessage? {
        guard !token.isEmpty,
              let body = body as? [String: Any],
              let sentToken = body["token"] as? String,
              sentToken == token,
              let type = body["type"] as? String,
              let source = field(body, "source", limit: maxSourceLength),
              let address = field(body, "url", limit: maxURLLength),
              let mimeType = field(body, "mimeType", limit: maxTextLength),
              let keySystem = field(body, "keySystem", limit: maxTextLength)
        else { return nil }
        switch type {
        case "media":
            guard let url = mediaURL(address) else { return nil }
            return .media(url: url, mimeType: mimeType.isEmpty ? nil : mimeType, source: source)
        case "mse":
            return .mediaSource(mimeType: mimeType.isEmpty ? nil : mimeType, source: source)
        case "protected":
            return .protected(keySystem: keySystem.isEmpty ? nil : keySystem, source: source)
        default:
            return nil
        }
    }

    /// The string at `key`, "" when there is none; nil when it is not a string or is longer than `limit`.
    nonisolated private static func field(_ body: [String: Any], _ key: String, limit: Int) -> String? {
        guard let value = body[key] else { return "" }
        guard let string = value as? String, string.utf16.count <= limit else { return nil }
        return string
    }

    nonisolated private static func mediaURL(_ address: String) -> URL? {
        guard let url = URL(string: address), TotusMediaURL.isFetchable(url) else { return nil }
        return withoutFragment(url)
    }

    nonisolated private static func withoutFragment(_ url: URL) -> URL {
        guard url.fragment != nil, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        components.fragment = nil
        return components.url ?? url
    }
}
