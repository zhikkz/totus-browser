// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Shared
import SwiftUI
import UIKit
import WebKit

/// M6: the video list of a tab. Reading a playlist and downloading a file go through the tab's profile (its proxy,
/// cookies and User-Agent), with the Referer WebKit would send from the page.
extension BrowserViewController {
    /// With media sniffing on, a new tab keeps the videos its pages play; the page button follows them while the tab
    /// is selected.
    func totusAddMediaSniffer(to tab: Tab) {
        guard TotusMediaScripts.shared.isEnabled else { return }
        let sniffer = TotusMediaSniffer(nativeToken: TotusMediaScripts.shared.nativeToken)
        sniffer.onChange = { [weak self, weak tab] _ in
            guard let self, let tab, tab === self.tabManager.selectedTab else { return }
            self.totusUpdatePageButton()
        }
        tab.addContentScriptToCustomWorld(sniffer, name: TotusMediaSniffer.name())
    }

    func totusPresentMediaList(for tab: Tab) {
        guard let sniffer = tab.getContentScript(name: TotusMediaSniffer.name()) as? TotusMediaSniffer else { return }
        let pageURL = sniffer.pageURL
        let context = TotusTabRequestContext(tab: tab, page: pageURL)
        let inspector = TotusMediaInspector(page: pageURL) { request in
            try await TotusTabRequests.shared.data(for: request, context: context)
        }
        let model = TotusMediaListModel(
            media: sniffer.page,
            inspect: { await inspector.inspect($0) },
            markProtected: { [weak sniffer] reason in
                guard let sniffer else { return TotusMediaDownload.protectedPage(reason) }
                return sniffer.markProtected(reason)
            }
        )
        sniffer.list = model
        let list = TotusMediaListView(
            model: model,
            onDownload: { [weak self, weak tab] candidate in
                guard let self, let tab else { return }
                self.dismiss(animated: true) {
                    self.totusConfirmMediaNotice {
                        self.totusDownloadMedia(candidate, from: tab, page: pageURL)
                    }
                }
            },
            onDownloadStream: { [weak self, weak tab] candidate, option in
                guard let self, let tab else { return }
                self.dismiss(animated: true) {
                    self.totusConfirmMediaNotice {
                        self.totusDownloadStream(candidate, option: option, from: tab, page: pageURL)
                    }
                }
            },
            onCopyLink: { UIPasteboard.general.url = $0 },
            onDone: { [weak self] in self?.dismiss(animated: true) }
        )
        let host = UIHostingController(rootView: list)
        host.sheetPresentationController?.detents = [.medium(), .large()]
        host.sheetPresentationController?.prefersGrabberVisible = true
        present(host, animated: true)
    }

    private func totusDownloadMedia(_ candidate: TotusMediaCandidate, from tab: Tab, page: URL?) {
        let (request, response) = TotusMediaDownload.request(for: candidate, page: page)
        guard candidate.kind == .file,
              let cookieStore = tab.webView?.configuration.websiteDataStore.httpCookieStore,
              let download = HTTPDownload(originWindow: windowUUID,
                                          cookieStore: cookieStore,
                                          preflightResponse: response,
                                          request: request)
        else { return }
        download.totusContext = TotusTabRequestContext(tab: tab)
        downloadQueue.enqueue(download)
    }

    private func totusDownloadStream(_ candidate: TotusMediaCandidate,
                                     option: TotusMediaOption,
                                     from tab: Tab,
                                     page: URL?) {
        guard let task = TotusMediaTask(candidate: candidate,
                                        option: option,
                                        page: page,
                                        title: tab.title,
                                        context: TotusTabRequestContext(tab: tab))
        else { return }
        TotusMediaDownloads.shared.add(task) { [weak self] file in
            self?.presentDownloadCompletedToast(filename: file.lastPathComponent)
        }
        let viewModel = ButtonToastViewModel(labelText: TotusStrings.Media.added,
                                             imageName: StandardImageIdentifiers.Large.download,
                                             buttonText: TotusStrings.Media.addedShow)
        let toast = ButtonToast(viewModel: viewModel, theme: currentTheme()) { [weak self] buttonPressed in
            guard buttonPressed else { return }
            self?.showLibrary(panel: .downloads)
        }
        show(toast: toast)
    }

    /// Before the first video download, says what may be downloaded; `then` runs once the person goes on.
    private func totusConfirmMediaNotice(then proceed: @escaping () -> Void) {
        let prefs = profile.prefs
        guard TotusMediaNotice.isNeeded(prefs: prefs) else {
            proceed()
            return
        }
        let alert = UIAlertController(title: TotusStrings.Media.noticeTitle,
                                      message: TotusStrings.Media.noticeMessage,
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: TotusStrings.Media.noticeCancel, style: .cancel))
        alert.addAction(UIAlertAction(title: TotusStrings.Media.noticeContinue, style: .default) { _ in
            TotusMediaNotice.markShown(prefs: prefs)
            proceed()
        })
        present(alert, animated: true)
    }
}

/// The reminder shown before the first video download, once per install.
enum TotusMediaNotice {
    static let prefKey = "totus.media.downloadNoticeShown"

    static func isNeeded(prefs: Prefs) -> Bool {
        !(prefs.boolForKey(prefKey) ?? false)
    }

    static func markShown(prefs: Prefs) {
        prefs.setBool(true, forKey: prefKey)
    }
}

/// What the download of a whole video file starts from, apart from the browser so it can be tested.
enum TotusMediaDownload {
    /// The request, with the Referer WebKit would send from `page`, and the response the download takes its file
    /// name and type from before the server answers.
    static func request(for candidate: TotusMediaCandidate, page: URL?) -> (URLRequest, URLResponse) {
        var request = URLRequest(url: candidate.url)
        if let referer = TotusMediaInspector.referer(page: page, target: candidate.url) {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        let mimeType = candidate.mimeType.map(TotusMediaClassifier.essence(of:)) ?? MIMEType.OctetStream
        let response = URLResponse(url: candidate.url,
                                   mimeType: mimeType,
                                   expectedContentLength: -1,
                                   textEncodingName: nil)
        return (request, response)
    }

    static func protectedPage(_ reason: String) -> TotusPageMedia {
        var media = TotusPageMedia()
        media.markProtected(reason)
        return media
    }
}
