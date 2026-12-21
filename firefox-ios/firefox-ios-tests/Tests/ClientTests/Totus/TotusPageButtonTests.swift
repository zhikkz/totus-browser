// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import XCTest

@testable import Client

@MainActor
final class TotusPageButtonTests: XCTestCase {
    private var showsWebPage = true
    private var taps: [TotusPageButtonState.Action] = []

    func testState_ofAPageWithoutVideosToOffer_isHidden() {
        var mediaSourceOnly = TotusPageMedia()
        mediaSourceOnly.noteMediaSource()

        XCTAssertEqual(TotusPageButtonState(page: TotusPageMedia()), .hidden)
        XCTAssertEqual(TotusPageButtonState(page: mediaSourceOnly), .hidden)
        XCTAssertFalse(TotusPageButtonState.hidden.isVisible)
        XCTAssertNil(TotusPageButtonState.hidden.accessibilityLabel)
    }

    func testState_ofAPageWithVideos_countsThem() throws {
        let state = TotusPageButtonState(page: try page(videos: 2))

        XCTAssertEqual(state.media, .videos(2))
        XCTAssertTrue(state.isVisible)
        XCTAssertEqual(state.title, 2.formatted())
        XCTAssertEqual(state.symbolName, "play.rectangle.fill")
        XCTAssertEqual(state.accessibilityLabel,
                       String.localizedStringWithFormat(TotusStrings.Media.accessibilityCount, 2))
    }

    func testState_ofAProtectedPage_showsALockAndNoCount() throws {
        var media = try page(videos: 2)
        media.markProtected("com.apple.fps")

        let state = TotusPageButtonState(page: media)

        XCTAssertEqual(state.media, .protected)
        XCTAssertTrue(state.isVisible)
        XCTAssertNil(state.title)
        XCTAssertEqual(state.symbolName, "lock.fill")
        XCTAssertEqual(state.accessibilityLabel, TotusStrings.Media.accessibilityProtected)
    }

    func testUpdate_withNothingToShow_addsNoButton() {
        let host = UIView()
        let presenter = makePresenter(host: host)

        presenter.update(.hidden, theme: LightTheme())

        XCTAssertNil(presenter.button)
        XCTAssertTrue(host.subviews.isEmpty)
        XCTAssertFalse(presenter.isShowingButton)
    }

    func testUpdate_withVideos_showsTheButtonAboveThePage() throws {
        let host = UIView()
        let presenter = makePresenter(host: host)
        host.addSubview(UIView())

        presenter.update(TotusPageButtonState(media: .videos(3)), theme: LightTheme())

        let button = try XCTUnwrap(presenter.button)
        XCTAssertTrue(presenter.isShowingButton)
        XCTAssertIdentical(host.subviews.last, button)
        XCTAssertEqual(button.accessibilityIdentifier, TotusPageButton.identifier)
        XCTAssertEqual(button.accessibilityLabel,
                       String.localizedStringWithFormat(TotusStrings.Media.accessibilityCount, 3))
        XCTAssertEqual(button.configuration?.title, 3.formatted())
        XCTAssertNotNil(button.configuration?.image)
    }

    func testUpdate_afterTheWebPageIsAddedOnTop_bringsTheButtonBackAbove() throws {
        let host = UIView()
        let presenter = makePresenter(host: host)
        presenter.update(TotusPageButtonState(media: .videos(1)), theme: LightTheme())
        let webPage = UIView()
        host.addSubview(webPage)

        presenter.update(TotusPageButtonState(media: .videos(2)), theme: LightTheme())

        let button = try XCTUnwrap(presenter.button)
        XCTAssertIdentical(host.subviews.last, button)
        XCTAssertEqual(host.subviews.filter { $0 is TotusPageButton }.count, 1)
    }

    func testUpdate_whenTheHomepageIsShown_hidesTheButton() throws {
        let host = UIView()
        let presenter = makePresenter(host: host)
        presenter.update(TotusPageButtonState(media: .videos(1)), theme: LightTheme())

        showsWebPage = false
        presenter.update(TotusPageButtonState(media: .videos(1)), theme: LightTheme())

        XCTAssertTrue(try XCTUnwrap(presenter.button).isHidden)
        XCTAssertFalse(presenter.isShowingButton)
    }

    func testUpdate_afterTheVideosAreGone_hidesTheButton_andShowsItAgainForTheNextPage() throws {
        let host = UIView()
        let presenter = makePresenter(host: host)
        presenter.update(TotusPageButtonState(media: .videos(1)), theme: LightTheme())

        presenter.update(.hidden, theme: LightTheme())
        XCTAssertFalse(presenter.isShowingButton)

        presenter.update(TotusPageButtonState(media: .protected), theme: LightTheme())
        let button = try XCTUnwrap(presenter.button)
        XCTAssertTrue(presenter.isShowingButton)
        XCTAssertNil(button.configuration?.title)
        XCTAssertEqual(button.accessibilityLabel, TotusStrings.Media.accessibilityProtected)
    }

    func testTap_opensTheList() throws {
        let host = UIView()
        let presenter = makePresenter(host: host)
        presenter.update(TotusPageButtonState(media: .videos(1)), theme: LightTheme())

        try XCTUnwrap(presenter.button).sendActions(for: .primaryActionTriggered)

        XCTAssertEqual(taps, [.videos])
    }

    func testState_ofAStorePage_offersToAddTheExtension() {
        let state = TotusPageButtonState(page: TotusPageMedia(), offersExtension: true)

        XCTAssertEqual(state.actions, [.addExtension])
        XCTAssertTrue(state.isVisible)
        XCTAssertEqual(state.title, TotusStrings.Extensions.addToTotus)
        XCTAssertEqual(state.symbolName, "puzzlepiece.extension.fill")
        XCTAssertEqual(state.accessibilityLabel, TotusStrings.Extensions.addToTotus)
    }

    func testTap_onAStorePage_addsTheExtension() throws {
        let host = UIView()
        let presenter = makePresenter(host: host)
        presenter.update(TotusPageButtonState(media: .none, offersExtension: true), theme: LightTheme())

        let button = try XCTUnwrap(presenter.button)
        XCTAssertNil(button.menu)
        button.sendActions(for: .primaryActionTriggered)

        XCTAssertEqual(taps, [.addExtension])
    }

    func testUpdate_withVideosOnAStorePage_opensAMenuOfBoth() throws {
        let host = UIView()
        let presenter = makePresenter(host: host)
        let state = TotusPageButtonState(media: .videos(2), offersExtension: true)

        presenter.update(state, theme: LightTheme())

        let button = try XCTUnwrap(presenter.button)
        XCTAssertEqual(state.actions, [.addExtension, .videos])
        XCTAssertTrue(button.showsMenuAsPrimaryAction)
        XCTAssertEqual(menuTitles(of: button.menu),
                       [[TotusStrings.Extensions.addToTotus,
                         String.localizedStringWithFormat(TotusStrings.Media.accessibilityCount, 2)]])
        button.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(taps, [], "The menu chooses")

        presenter.update(TotusPageButtonState(media: .videos(2)), theme: LightTheme())
        XCTAssertNil(button.menu)
        XCTAssertFalse(button.showsMenuAsPrimaryAction)
    }

    func testState_withOneExtensionAction_showsTheExtensionsButton() {
        let state = TotusPageButtonState(media: .none, extensionItems: [item("a", title: "Blocker", badge: "3")])

        XCTAssertEqual(state.actions, [.extensionAction("a")])
        XCTAssertEqual(state.symbolName, "puzzlepiece.extension")
        XCTAssertNil(state.title)
        XCTAssertEqual(state.accessibilityLabel, "Blocker (3)")
        XCTAssertNil(state.label(of: .extensionAction("gone")))
    }

    func testState_withSeveralExtensionActions_isCalledExtensions() {
        let state = TotusPageButtonState(media: .none, extensionItems: [item("a"), item("b", isEnabled: false)])

        XCTAssertEqual(state.accessibilityLabel, TotusStrings.Extensions.pageButtonExtensions)
        XCTAssertTrue(state.isEnabled(.extensionAction("a")))
        XCTAssertFalse(state.isEnabled(.extensionAction("b")))
        XCTAssertTrue(state.isEnabled(.videos))
    }

    func testState_withVideosAndExtensions_putsTheVideosFirst() {
        let state = TotusPageButtonState(media: .videos(1), offersExtension: true, extensionItems: [item("a")])

        XCTAssertEqual(state.actions, [.addExtension, .videos, .extensionAction("a")])
        XCTAssertEqual(state.symbolName, "puzzlepiece.extension.fill")
    }

    func testTap_withOneExtensionAction_performsIt_unlessItIsDisabled() throws {
        let host = UIView()
        let presenter = makePresenter(host: host)
        presenter.update(TotusPageButtonState(media: .none, extensionItems: [item("a")]), theme: LightTheme())
        let button = try XCTUnwrap(presenter.button)

        button.sendActions(for: .primaryActionTriggered)
        presenter.update(TotusPageButtonState(media: .none, extensionItems: [item("a", isEnabled: false)]),
                         theme: LightTheme())
        button.sendActions(for: .primaryActionTriggered)

        XCTAssertEqual(taps, [.extensionAction("a")])
    }

    func testUpdate_withVideosAndExtensions_groupsTheExtensionsInTheMenu() throws {
        let host = UIView()
        let presenter = makePresenter(host: host)
        let state = TotusPageButtonState(media: .videos(2),
                                         extensionItems: [item("a", title: "Blocker"), item("b", title: "Reader")])

        presenter.update(state, theme: LightTheme())

        let menu = try XCTUnwrap(presenter.button?.menu)
        XCTAssertEqual(menuTitles(of: menu),
                       [[String.localizedStringWithFormat(TotusStrings.Media.accessibilityCount, 2)],
                        ["Blocker", "Reader"]])
    }

    func testApplyTheme_changesTheButtonsColors() throws {
        let host = UIView()
        let presenter = makePresenter(host: host)
        presenter.update(TotusPageButtonState(media: .videos(1)), theme: LightTheme())
        let button = try XCTUnwrap(presenter.button)
        XCTAssertEqual(button.configuration?.baseBackgroundColor, LightTheme().colors.layerSurfaceMedium)

        presenter.applyTheme(DarkTheme())

        XCTAssertEqual(button.configuration?.baseBackgroundColor, DarkTheme().colors.layerSurfaceMedium)
        XCTAssertEqual(button.configuration?.baseForegroundColor, DarkTheme().colors.textPrimary)
    }

    private func makePresenter(host: UIView) -> TotusPageButtonPresenter {
        TotusPageButtonPresenter(
            host: host,
            showsWebPage: { [unowned self] in self.showsWebPage },
            onTap: { [unowned self] action in self.taps.append(action) }
        )
    }

    private func item(_ id: String,
                      title: String = "Extension",
                      badge: String = "",
                      isEnabled: Bool = true) -> TotusPageButtonState.ExtensionItem {
        TotusPageButtonState.ExtensionItem(id: id, title: title, badge: badge, isEnabled: isEnabled)
    }

    /// The titles of the menu's actions, by section.
    private func menuTitles(of menu: UIMenu?) -> [[String]] {
        (menu?.children ?? []).map { section in
            ((section as? UIMenu)?.children ?? [section]).map(\.title)
        }
    }

    private func page(videos count: Int) throws -> TotusPageMedia {
        var media = TotusPageMedia()
        for index in 0..<count {
            let url = try XCTUnwrap(URL(string: "https://cdn.totus.test/video-\(index).mp4"))
            media.add(TotusMediaCandidate(url: url, kind: .file, mimeType: nil, isFromMainFrame: true))
        }
        return media
    }
}
