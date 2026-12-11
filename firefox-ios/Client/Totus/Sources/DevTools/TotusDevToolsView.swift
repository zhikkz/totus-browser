// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import SwiftUI
import UIKit

/// The native developer tools panel: the page's response, source, cookies, storage and a JavaScript runner,
/// and the button that opens Eruda in the page.
struct TotusDevToolsView: View {
    let inspector: TotusPageInspecting?
    let close: () -> Void

    var body: some View {
        NavigationStack {
            Group {
                if let inspector {
                    TotusDevToolsHomeView(inspector: inspector, close: close)
                } else {
                    ContentUnavailableView(TotusStrings.DevTools.noPage,
                                           systemImage: "chevron.left.forwardslash.chevron.right")
                }
            }
            .navigationTitle(TotusStrings.DevTools.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(TotusStrings.DevTools.done, action: close)
                        .accessibilityIdentifier(TotusDevToolsIdentifiers.done)
                }
            }
        }
    }
}

private struct TotusDevToolsHomeView: View {
    private typealias Strings = TotusStrings.DevTools

    let inspector: TotusPageInspecting
    let close: () -> Void
    @State private var isConfirmingReports = false
    @State private var isErudaActive = false
    @State private var leftovers: [String]?

    var body: some View {
        List {
            erudaSection
            pagesSection
        }
        .task {
            isErudaActive = await inspector.isErudaActive()
        }
    }

    private var erudaSection: some View {
        Section {
            Button {
                if inspector.needsReportConsent {
                    isConfirmingReports = true
                } else {
                    showEruda()
                }
            } label: {
                Label(Strings.showInPage, systemImage: "terminal")
            }
            .accessibilityIdentifier(TotusDevToolsIdentifiers.showEruda)
            .alert(Strings.Reports.title, isPresented: $isConfirmingReports) {
                Button(Strings.Reports.cancel, role: .cancel) {}
                Button(Strings.Reports.open) {
                    inspector.allowReports()
                    showEruda()
                }
            } message: {
                Text(Strings.Reports.message)
            }
            if isErudaActive {
                erudaActions
            }
        } header: {
            Text(verbatim: inspector.url?.absoluteString ?? "")
                .textCase(nil)
                .lineLimit(2)
        } footer: {
            if isErudaActive {
                let closeNote = inspector.startsErudaOnEveryPage ? Strings.closeFooterEveryPage : Strings.closeFooter
                Text(Strings.showInPageFooter + "\n\n" + closeNote)
            } else {
                Text(Strings.showInPageFooter)
            }
        }
    }

    /// Hiding and closing Eruda, while it runs in the page or the tab starts it.
    @ViewBuilder private var erudaActions: some View {
        Button {
            close()
            Task { await inspector.hideEruda() }
        } label: {
            Label(Strings.hideInPage, systemImage: "rectangle.bottomhalf.inset.filled")
        }
        .accessibilityIdentifier(TotusDevToolsIdentifiers.hideEruda)
        Button(role: .destructive) {
            Task { await closeEruda() }
        } label: {
            Label(Strings.closeInPage, systemImage: "xmark.circle")
        }
        .accessibilityIdentifier(TotusDevToolsIdentifiers.closeEruda)
        .alert(Strings.CloseLeftovers.title, isPresented: isShowingLeftovers) {
            Button(Strings.CloseLeftovers.reload) {
                inspector.reload()
                close()
            }
        } message: {
            Text(String(format: Strings.CloseLeftovers.message, (leftovers ?? []).joined(separator: ", ")))
        }
    }

    private var isShowingLeftovers: Binding<Bool> {
        Binding(get: { leftovers != nil }, set: { if !$0 { leftovers = nil } })
    }

    /// Closes the panel once Eruda is gone; if what it replaced in the page could not all be put back, says so first
    /// and reloads the page.
    private func closeEruda() async {
        switch await inspector.closeEruda() {
        case .removed, .notRunning:
            close()
        case .leftovers(let names):
            leftovers = names
        }
    }

    private var pagesSection: some View {
        typealias IDs = TotusDevToolsIdentifiers
        return Section {
            page(Strings.Response.title, image: "doc.text", identifier: IDs.response) {
                TotusResponseView(response: inspector.response)
            }
            page(Strings.Source.title, image: "chevron.left.forwardslash.chevron.right", identifier: IDs.source) {
                TotusSourceView(inspector: inspector)
            }
            page(Strings.Cookies.title, image: "list.bullet.rectangle", identifier: IDs.cookies) {
                TotusCookiesView(inspector: inspector)
            }
            page(Strings.Storage.title, image: "externaldrive", identifier: IDs.storage) {
                TotusStorageView(inspector: inspector)
            }
            page(Strings.Console.title, image: "play.rectangle", identifier: IDs.console) {
                TotusConsoleView(inspector: inspector)
            }
        }
    }

    /// A row that opens `destination`.
    private func page<Destination: View>(_ title: String,
                                         image: String,
                                         identifier: String,
                                         @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination()) {
            Label(title, systemImage: image)
        }
        .accessibilityIdentifier(identifier)
    }

    private func showEruda() {
        close()
        Task { await inspector.showEruda() }
    }
}

// MARK: - Shared views

/// A name above its value, which can be selected and copied.
private struct TotusValueRow: View {
    let name: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: name)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: value.isEmpty ? " " : value)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
        }
    }
}

/// Monospaced text in a `UITextView`, which handles large documents; editable text gets no smart quotes,
/// dashes or corrections, which would break code.
struct TotusCodeTextView: UIViewRepresentable {
    @Binding var text: String
    var isEditable = false

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        let font = UIFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        view.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: font)
        view.adjustsFontForContentSizeCategory = true
        view.isEditable = isEditable
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.spellCheckingType = .no
        view.backgroundColor = .clear
        view.delegate = context.coordinator
        view.text = text
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.text = $text
        if view.text != text {
            view.text = text
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func textViewDidChange(_ textView: UITextView) {
            text.wrappedValue = textView.text
        }
    }
}

/// Text that is loaded once: nothing yet, loading, the text or why it failed.
enum TotusLoadState: Equatable {
    case idle
    case loading
    case loaded(String)
    case failed(String)

    static func failure(_ error: Error) -> TotusLoadState {
        .failed(String(format: TotusStrings.DevTools.error, error.localizedDescription))
    }
}

private struct TotusLoadedTextView: View {
    let state: TotusLoadState

    var body: some View {
        switch state {
        case .idle, .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded(let text):
            TotusCodeTextView(text: .constant(text))
        case .failed(let message):
            ContentUnavailableView(message, systemImage: "exclamationmark.triangle")
        }
    }
}

// MARK: - Response

struct TotusResponseView: View {
    let response: TotusDocumentResponse?

    var body: some View {
        typealias Strings = TotusStrings.DevTools.Response
        return List {
            if let response {
                Section {
                    TotusValueRow(name: Strings.url, value: response.url)
                    TotusValueRow(name: Strings.status, value: response.statusCode.map(String.init) ?? "–")
                    TotusValueRow(name: Strings.mimeType, value: response.mimeType ?? "–")
                }
                Section(Strings.headers) {
                    ForEach(response.headers, id: \.self) { header in
                        TotusValueRow(name: header.name, value: header.value)
                    }
                }
            } else {
                Text(Strings.missing)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(Strings.title)
    }
}

// MARK: - Source

struct TotusSourceView: View {
    enum Kind: Hashable {
        case dom
        case original
    }

    let inspector: TotusPageInspecting
    @State private var kind = Kind.dom
    @State private var dom = TotusLoadState.idle
    @State private var original = TotusLoadState.idle

    var body: some View {
        typealias Strings = TotusStrings.DevTools.Source
        return VStack(spacing: 0) {
            Picker(Strings.title, selection: $kind) {
                Text(Strings.dom).tag(Kind.dom)
                Text(Strings.original).tag(Kind.original)
            }
            .pickerStyle(.segmented)
            .padding()
            switch kind {
            case .dom:
                TotusLoadedTextView(state: dom)
            case .original where original == .idle:
                VStack(spacing: 12) {
                    Button(Strings.load) {
                        Task { await loadOriginal() }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier(TotusDevToolsIdentifiers.loadOriginal)
                    Text(Strings.originalFooter)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding()
                .frame(maxHeight: .infinity, alignment: .top)
            case .original:
                TotusLoadedTextView(state: original)
            }
        }
        .navigationTitle(Strings.title)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(TotusStrings.DevTools.copy, systemImage: "doc.on.doc") {
                    if case .loaded(let text) = kind == .dom ? dom : original {
                        UIPasteboard.general.string = text
                    }
                }
                Button(TotusStrings.DevTools.reload, systemImage: "arrow.clockwise") {
                    Task {
                        if kind == .dom {
                            await loadDOM()
                        } else if original != .idle {
                            await loadOriginal()
                        }
                    }
                }
            }
        }
        .task { await loadDOM() }
    }

    private func loadDOM() async {
        dom = .loading
        do {
            dom = .loaded(try await inspector.domSource())
        } catch {
            dom = .failure(error)
        }
    }

    private func loadOriginal() async {
        original = .loading
        do {
            original = .loaded(try await inspector.originalSource())
        } catch {
            original = .failure(error)
        }
    }
}

// MARK: - Cookies

/// A cookie's name, value, domain, path and flags in the cookie list.
private struct TotusCookieRow: View {
    let cookie: HTTPCookie

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: cookie.name)
                .font(.system(.body, design: .monospaced))
            Text(verbatim: cookie.value)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(verbatim: TotusCookiesView.summary(of: cookie))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

struct TotusCookiesView: View {
    let inspector: TotusPageInspecting
    @State private var cookies: [HTTPCookie] = []
    @State private var isAdding = false

    var body: some View {
        typealias Strings = TotusStrings.DevTools.Cookies
        return List {
            Section {
                if cookies.isEmpty {
                    Text(TotusStrings.DevTools.empty)
                        .foregroundStyle(.secondary)
                }
                ForEach(cookies, id: \.self) { cookie in
                    NavigationLink {
                        TotusCookieDetailView(inspector: inspector, cookie: cookie) {
                            await reload()
                        }
                    } label: {
                        TotusCookieRow(cookie: cookie)
                    }
                }
                .onDelete(perform: delete)
            } footer: {
                Text(Strings.footer)
            }
        }
        .navigationTitle(Strings.title)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(Strings.add, systemImage: "plus") { isAdding = true }
                Button(TotusStrings.DevTools.reload, systemImage: "arrow.clockwise") {
                    Task { await reload() }
                }
            }
        }
        .sheet(isPresented: $isAdding) {
            TotusAddCookieView(inspector: inspector) {
                isAdding = false
                await reload()
            }
        }
        .task { await reload() }
    }

    private func delete(at offsets: IndexSet) {
        let deleted = offsets.map { cookies[$0] }
        Task {
            for cookie in deleted {
                await inspector.delete(cookie)
            }
            await reload()
        }
    }

    /// Domain, path and flags on one line.
    static func summary(of cookie: HTTPCookie) -> String {
        var parts = [cookie.domain + cookie.path]
        if cookie.isHTTPOnly { parts.append("HttpOnly") }
        if cookie.isSecure { parts.append("Secure") }
        if let sameSite = cookie.sameSitePolicy { parts.append("SameSite=\(sameSite.rawValue)") }
        return parts.joined(separator: " · ")
    }

    private func reload() async {
        cookies = await inspector.cookies()
    }
}

private struct TotusCookieDetailView: View {
    let inspector: TotusPageInspecting
    let cookie: HTTPCookie
    let didChange: @MainActor () async -> Void
    @State private var value: String
    @Environment(\.dismiss) private var dismiss

    init(inspector: TotusPageInspecting, cookie: HTTPCookie, didChange: @escaping @MainActor () async -> Void) {
        self.inspector = inspector
        self.cookie = cookie
        self.didChange = didChange
        _value = State(initialValue: cookie.value)
    }

    var body: some View {
        typealias Strings = TotusStrings.DevTools.Cookies
        return Form {
            Section(Strings.value) {
                TextField(Strings.value, text: $value, axis: .vertical)
                    .font(.system(.body, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
            Section {
                TotusValueRow(name: Strings.domain, value: cookie.domain)
                TotusValueRow(name: Strings.path, value: cookie.path)
                TotusValueRow(name: Strings.expires,
                              value: cookie.expiresDate?.formatted(date: .abbreviated, time: .standard) ?? Strings.session)
                TotusValueRow(name: "HttpOnly", value: cookie.isHTTPOnly ? "✓" : "–")
                TotusValueRow(name: "Secure", value: cookie.isSecure ? "✓" : "–")
                TotusValueRow(name: "SameSite", value: cookie.sameSitePolicy?.rawValue ?? "–")
            }
            Section {
                Button(TotusStrings.DevTools.save) {
                    Task {
                        if let edited = TotusWebViewInspector.cookie(cookie, withValue: value) {
                            await inspector.save(edited)
                        }
                        await didChange()
                        dismiss()
                    }
                }
                Button(TotusStrings.DevTools.delete, role: .destructive) {
                    Task {
                        await inspector.delete(cookie)
                        await didChange()
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(Text(verbatim: cookie.name))
    }
}

private struct TotusAddCookieView: View {
    let inspector: TotusPageInspecting
    let didAdd: @MainActor () async -> Void
    @State private var name = ""
    @State private var value = ""

    var body: some View {
        typealias Strings = TotusStrings.DevTools.Cookies
        return NavigationStack {
            Form {
                TextField(Strings.name, text: $name)
                TextField(Strings.value, text: $value, axis: .vertical)
            }
            .font(.system(.body, design: .monospaced))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .navigationTitle(Strings.add)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(TotusStrings.DevTools.save) {
                        Task {
                            if let url = inspector.url,
                               let cookie = TotusWebViewInspector.newCookie(name: name, value: value, for: url) {
                                await inspector.save(cookie)
                            }
                            await didAdd()
                        }
                    }
                    .disabled(name.isEmpty)
                }
            }
        }
    }
}

// MARK: - Storage

struct TotusStorageView: View {
    let inspector: TotusPageInspecting
    @State private var snapshot: TotusStorageSnapshot?
    @State private var error: String?

    var body: some View {
        List {
            if let error {
                Text(verbatim: error)
                    .foregroundStyle(.secondary)
            }
            if let snapshot {
                areaSection("Local Storage", area: .local, content: snapshot.local)
                areaSection("Session Storage", area: .session, content: snapshot.session)
                Section {
                    if let databases = snapshot.indexedDB {
                        if databases.isEmpty {
                            Text(TotusStrings.DevTools.empty)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(databases, id: \.name) { database in
                            NavigationLink {
                                TotusDatabaseView(database: database)
                            } label: {
                                LabeledContent(database.name, value: "v\(database.version)")
                            }
                        }
                    } else {
                        Text(verbatim: snapshot.indexedDBError ?? "")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text(verbatim: "IndexedDB")
                } footer: {
                    Text(String(format: TotusStrings.DevTools.Storage.recordsFooter, TotusWebViewInspector.recordLimit))
                }
            } else if error == nil {
                ProgressView()
            }
        }
        .navigationTitle(TotusStrings.DevTools.Storage.title)
        .toolbar {
            Button(TotusStrings.DevTools.reload, systemImage: "arrow.clockwise") {
                Task { await reload() }
            }
        }
        .task { await reload() }
    }

    private func areaSection(_ title: String, area: TotusStorageArea, content: TotusStorageSnapshot.Area) -> some View {
        Section {
            if let items = content.items {
                if items.isEmpty {
                    Text(TotusStrings.DevTools.empty)
                        .foregroundStyle(.secondary)
                }
                ForEach(items, id: \.self) { item in
                    NavigationLink {
                        TotusStorageItemView(inspector: inspector, area: area, item: item) {
                            await reload()
                        }
                    } label: {
                        TotusValueRow(name: item.key, value: String(item.value.prefix(200)))
                    }
                }
                .onDelete { offsets in
                    let keys = offsets.map { items[$0].key }
                    Task {
                        for key in keys {
                            try? await inspector.setItem(key, value: nil, in: area)
                        }
                        await reload()
                    }
                }
            } else {
                Text(verbatim: content.error ?? "")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(verbatim: title)
        }
    }

    private func reload() async {
        do {
            snapshot = try await inspector.storage()
            error = nil
        } catch {
            self.error = String(format: TotusStrings.DevTools.error, error.localizedDescription)
        }
    }
}

private struct TotusStorageItemView: View {
    let inspector: TotusPageInspecting
    let area: TotusStorageArea
    let item: TotusStorageSnapshot.Item
    let didChange: @MainActor () async -> Void
    @State private var value: String
    @Environment(\.dismiss) private var dismiss

    init(inspector: TotusPageInspecting,
         area: TotusStorageArea,
         item: TotusStorageSnapshot.Item,
         didChange: @escaping @MainActor () async -> Void) {
        self.inspector = inspector
        self.area = area
        self.item = item
        self.didChange = didChange
        _value = State(initialValue: item.value)
    }

    var body: some View {
        VStack(spacing: 0) {
            TotusCodeTextView(text: $value, isEditable: true)
                .padding(.horizontal)
        }
        .navigationTitle(Text(verbatim: item.key))
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(TotusStrings.DevTools.delete, systemImage: "trash", role: .destructive) {
                    Task {
                        try? await inspector.setItem(item.key, value: nil, in: area)
                        await didChange()
                        dismiss()
                    }
                }
                Button(TotusStrings.DevTools.save) {
                    Task {
                        try? await inspector.setItem(item.key, value: value, in: area)
                        await didChange()
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct TotusDatabaseView: View {
    let database: TotusStorageSnapshot.Database

    var body: some View {
        List {
            ForEach(database.stores, id: \.name) { store in
                Section {
                    if store.records.isEmpty {
                        Text(TotusStrings.DevTools.empty)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(store.records.enumerated()), id: \.offset) { _, record in
                        TotusValueRow(name: record.key, value: String(record.value.prefix(500)))
                    }
                } header: {
                    Text(verbatim: "\(store.name) (\(store.count))")
                }
            }
        }
        .navigationTitle(Text(verbatim: database.name))
    }
}

// MARK: - Console

struct TotusConsoleView: View {
    private struct Entry: Identifiable {
        let id = UUID()
        let code: String
        let result: TotusScriptResult
    }

    let inspector: TotusPageInspecting
    @State private var code = ""
    @State private var entries: [Entry] = []
    @State private var isRunning = false

    var body: some View {
        typealias Strings = TotusStrings.DevTools.Console
        return List {
            Section {
                TotusCodeTextView(text: $code, isEditable: true)
                    .frame(minHeight: 120)
                    .accessibilityIdentifier(TotusDevToolsIdentifiers.code)
                Button {
                    Task { await run() }
                } label: {
                    Label(Strings.run, systemImage: "play.fill")
                }
                .accessibilityIdentifier(TotusDevToolsIdentifiers.run)
                .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isRunning)
            } footer: {
                Text(Strings.footer)
            }
            if !entries.isEmpty {
                Section(Strings.result) {
                    ForEach(entries.reversed()) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: entry.code)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                            Text(verbatim: entry.result.text)
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(entry.result.isError ? Color.red : Color.primary)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .navigationTitle(Strings.title)
    }

    private func run() async {
        isRunning = true
        let submitted = code
        let result = await inspector.run(submitted)
        entries.append(Entry(code: submitted, result: result))
        if entries.count > 50 {
            entries.removeFirst(entries.count - 50)
        }
        isRunning = false
    }
}
