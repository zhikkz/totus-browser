// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import EventKit
import EventKitUI
import Shared
import SwiftUI
import UIKit
import WebKit

/// D19: a calendar file a page offers is downloaded through the tab's profile (its proxy, cookies and User-Agent),
/// read in the app, and its events added one by one with the system's event editor, where the person checks each and
/// picks the calendar. Nothing is handed to Safari.
extension BrowserViewController {
    func totusOfferCalendar(_ url: URL, from webView: WKWebView) {
        let message = url.baseDomain.map { String(format: .Alerts.AddToCalendar.Body, $0) }
            ?? .Alerts.AddToCalendar.BodyDefault
        let alert = UIAlertController(title: .Alerts.AddToCalendar.Title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: .Alerts.AddToCalendar.CancelButton, style: .default))
        let context = TotusTabRequestContext(webView: webView)
        alert.addAction(UIAlertAction(title: .Alerts.AddToCalendar.AddButton, style: .default) { [weak self] _ in
            Task { @MainActor in
                await self?.totusAddCalendar(from: url, context: context)
            }
        })
        present(alert, animated: true)
    }

    private func totusAddCalendar(from url: URL, context: TotusTabRequestContext) async {
        let data: Data
        do {
            let (body, response) = try await TotusTabRequests.shared.data(for: URLRequest(url: url), context: context)
            guard TotusCalendarFlow.isSuccess(response) else { throw URLError(.badServerResponse) }
            data = body
        } catch {
            present(TotusCalendarFlow.alert(title: TotusStrings.Calendar.downloadFailedTitle,
                                            message: TotusStrings.Calendar.downloadFailedMessage),
                    animated: true)
            return
        }

        let events: [TotusCalendarEvent]
        do {
            events = try TotusCalendarFile.events(from: data)
        } catch {
            totusOfferToSaveCalendar(data, from: url)
            return
        }

        if TotusCalendarFlow.needsList(events) {
            totusListCalendarEvents(events, site: url.baseDomain ?? url.host ?? "")
        } else {
            TotusCalendarEditors(events: events, presenter: self).start()
        }
    }

    private func totusListCalendarEvents(_ events: [TotusCalendarEvent], site: String) {
        let list = TotusCalendarEventsView(
            site: site,
            events: events,
            onCancel: { [weak self] in
                self?.dismiss(animated: true)
            },
            onAdd: { [weak self] chosen in
                self?.dismiss(animated: true) {
                    guard let self else { return }
                    TotusCalendarEditors(events: chosen, presenter: self).start()
                }
            }
        )
        present(UIHostingController(rootView: list), animated: true)
    }

    private func totusOfferToSaveCalendar(_ data: Data, from url: URL) {
        let alert = UIAlertController(title: TotusStrings.Calendar.unreadableTitle,
                                      message: TotusStrings.Calendar.unreadableMessage,
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: TotusStrings.Calendar.saveToFiles, style: .default) { [weak self] _ in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(TotusCalendarFlow.fileName(for: url))
            do {
                try data.write(to: file, options: .atomic)
            } catch {
                return
            }
            self?.present(UIDocumentPickerViewController(forExporting: [file], asCopy: true), animated: true)
        })
        alert.addAction(UIAlertAction(title: TotusStrings.Calendar.cancel, style: .cancel))
        present(alert, animated: true)
    }
}

/// The decisions of the calendar flow, apart from its screens.
enum TotusCalendarFlow {
    /// One plain event goes straight to the editor; several, or one whose repeat rule can't be added, are listed
    /// first.
    static func needsList(_ events: [TotusCalendarEvent]) -> Bool {
        events.count > 1 || events.contains { $0.hasUnsupportedRecurrence }
    }

    static func isSuccess(_ response: URLResponse) -> Bool {
        guard let http = response as? HTTPURLResponse else { return true }
        return (200..<300).contains(http.statusCode)
    }

    /// The name the file is saved under: its own when it ends in `.ics`, otherwise `calendar.ics`.
    static func fileName(for url: URL) -> String {
        let name = url.lastPathComponent
        let safe = name.unicodeScalars.allSatisfy { !"/\\:".unicodeScalars.contains($0) }
        return safe && name.lowercased().hasSuffix(".ics") && name.count > 4 ? name : "calendar.ics"
    }

    static func alert(title: String, message: String) -> UIAlertController {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: TotusStrings.Calendar.ok, style: .default))
        return alert
    }
}

/// Opens the event editor for each event in turn. It keeps itself alive until the last editor closes.
@MainActor
final class TotusCalendarEditors: NSObject, EKEventEditViewDelegate {
    private let store = EKEventStore()
    private var remaining: [TotusCalendarEvent]
    private weak var presenter: UIViewController?
    private var keepAlive: TotusCalendarEditors?

    init(events: [TotusCalendarEvent], presenter: UIViewController) {
        remaining = events
        self.presenter = presenter
    }

    func start() {
        keepAlive = self
        showNext()
    }

    private func showNext() {
        guard let presenter, !remaining.isEmpty else {
            keepAlive = nil
            return
        }
        let editor = EKEventEditViewController()
        editor.eventStore = store
        editor.event = remaining.removeFirst().makeEvent(in: store)
        editor.editViewDelegate = self
        presenter.present(editor, animated: true)
    }

    nonisolated func eventEditViewController(_ controller: EKEventEditViewController,
                                             didCompleteWith action: EKEventEditViewAction) {
        MainActor.assumeIsolated {
            controller.dismiss(animated: true) { [weak self] in
                self?.showNext()
            }
        }
    }
}

/// The events of a calendar file, to choose the ones to add.
struct TotusCalendarEventsView: View {
    let site: String
    let events: [TotusCalendarEvent]
    let onCancel: () -> Void
    let onAdd: ([TotusCalendarEvent]) -> Void
    @State private var chosen: Set<Int>

    init(site: String,
         events: [TotusCalendarEvent],
         onCancel: @escaping () -> Void,
         onAdd: @escaping ([TotusCalendarEvent]) -> Void) {
        self.site = site
        self.events = events
        self.onCancel = onCancel
        self.onAdd = onAdd
        _chosen = State(initialValue: Set(events.indices))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(events.indices, id: \.self) { index in
                        Button {
                            if chosen.contains(index) { chosen.remove(index) } else { chosen.insert(index) }
                        } label: {
                            TotusCalendarEventRow(event: events[index], isChosen: chosen.contains(index))
                        }
                        .accessibilityAddTraits(chosen.contains(index) ? .isSelected : [])
                    }
                } header: {
                    Text(String(format: TotusStrings.Calendar.message, site, events.count))
                        .textCase(nil)
                }
            }
            .navigationTitle(TotusStrings.Calendar.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(TotusStrings.Calendar.cancel, action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(TotusStrings.Calendar.next) {
                        onAdd(events.indices.filter { chosen.contains($0) }.map { events[$0] })
                    }
                    .disabled(chosen.isEmpty)
                }
            }
        }
    }
}

private struct TotusCalendarEventRow: View {
    let event: TotusCalendarEvent
    let isChosen: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isChosen ? Color.accentColor : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(event.title.isEmpty ? TotusStrings.Calendar.untitled : event.title)
                    .foregroundStyle(Color.primary)
                Text(when)
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                if let location = event.location {
                    Text(location)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
                if event.hasUnsupportedRecurrence {
                    Text(TotusStrings.Calendar.repeatNotAdded)
                        .font(.footnote)
                        .foregroundStyle(Color.orange)
                }
            }
        }
    }

    private var when: String {
        if event.isAllDay {
            let day = event.start.formatted(date: .abbreviated, time: .omitted)
            return "\(day) · \(TotusStrings.Calendar.allDay)"
        }
        let formatter = DateIntervalFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: event.start, to: event.end)
    }
}
