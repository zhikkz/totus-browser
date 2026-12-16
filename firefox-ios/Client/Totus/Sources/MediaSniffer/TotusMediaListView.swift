// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import SwiftUI

/// The videos the tab's page plays. A protected page shows only 受保护内容，不支持下载.
struct TotusMediaListView: View {
    @ObservedObject var model: TotusMediaListModel
    let onDownload: (TotusMediaCandidate) -> Void
    let onDownloadStream: (TotusMediaCandidate, TotusMediaOption) -> Void
    let onCopyLink: (URL) -> Void
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            List {
                if model.media.isProtected {
                    protectedSection
                } else if model.media.candidates.isEmpty {
                    Section {
                        Text(TotusStrings.Media.empty)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    mediaSection
                }
            }
            .navigationTitle(TotusStrings.Media.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(TotusStrings.Media.done, action: onDone)
                }
            }
        }
    }

    private var protectedSection: some View {
        Section {
            Label(TotusStrings.Media.protected, systemImage: "lock.fill")
                .font(.headline)
        } footer: {
            Text(TotusStrings.Media.protectedDetail)
        }
    }

    private var mediaSection: some View {
        Section {
            ForEach(model.media.candidates, id: \.url) { candidate in
                TotusMediaRow(candidate: candidate,
                              status: model.status(of: candidate),
                              onRead: { Task { await model.read(candidate) } },
                              onDownload: { onDownload(candidate) },
                              onDownloadStream: { onDownloadStream(candidate, $0) })
                .contextMenu {
                    Button {
                        onCopyLink(candidate.url)
                    } label: {
                        Label(TotusStrings.Media.copyLink, systemImage: "doc.on.doc")
                    }
                }
            }
        } footer: {
            Text(TotusStrings.Media.footer)
        }
    }
}

private struct TotusMediaRow: View {
    let candidate: TotusMediaCandidate
    let status: TotusMediaListModel.Status
    let onRead: () -> Void
    let onDownload: () -> Void
    let onDownloadStream: (TotusMediaOption) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(TotusMediaListFormat.name(of: candidate.url))
                .font(.body)
                .lineLimit(2)
                .truncationMode(.middle)
            Text(TotusMediaListFormat.subtitle(of: candidate))
                .font(.footnote)
                .foregroundStyle(.secondary)
            detail
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var detail: some View {
        switch status {
        case .notRead:
            Button(TotusStrings.Media.read, action: onRead)
                .buttonStyle(.bordered)
        case .reading:
            ProgressView()
        case .read(.file):
            Button(action: onDownload) {
                Label(TotusStrings.Media.download, systemImage: "arrow.down.circle")
            }
            .buttonStyle(.bordered)
        case let .read(.options(options, duration)):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(options.indices, id: \.self) { index in
                    Button {
                        onDownloadStream(options[index])
                    } label: {
                        Label(TotusMediaListFormat.describe(options[index], duration: duration),
                              systemImage: "arrow.down.circle")
                            .font(.footnote)
                    }
                    .buttonStyle(.bordered)
                }
                Text(TotusStrings.Media.streamNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        case .read(.protected):
            Label(TotusStrings.Media.protected, systemImage: "lock.fill")
                .font(.footnote)
        case .read(.live):
            Text(TotusStrings.Media.live)
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .read(.unsupported), .read(.failed):
            Text(TotusStrings.Media.unreadable)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

/// The text of the video list, apart from the views so it can be tested.
enum TotusMediaListFormat {
    /// The last part of the path, or the host when the path has none.
    static func name(of url: URL) -> String {
        let last = url.lastPathComponent
        return last.isEmpty || last == "/" ? (url.host ?? url.absoluteString) : last
    }

    static func subtitle(of candidate: TotusMediaCandidate) -> String {
        var parts = [kindName(candidate.kind)]
        if let host = candidate.url.host {
            parts.append(host)
        }
        if !candidate.isFromMainFrame {
            parts.append(TotusStrings.Media.embedded)
        }
        return parts.joined(separator: " · ")
    }

    static func kindName(_ kind: TotusMediaKind) -> String {
        switch kind {
        case .hls: return TotusStrings.Media.hls
        case .dash: return TotusStrings.Media.dash
        case .file: return TotusStrings.Media.file
        }
    }

    /// Such as "1080p · 4.5 Mbps · 1:02:03"; what the playlist does not say is left out.
    static func describe(_ option: TotusMediaOption, duration: Double?) -> String {
        var parts: [String] = []
        if let height = option.height, height > 0 {
            parts.append("\(height)p")
        }
        if option.bandwidth > 0 {
            parts.append(String(format: "%.1f Mbps", Double(option.bandwidth) / 1_000_000))
        }
        if let duration, duration.isFinite, duration > 0 {
            parts.append(clock(duration))
        }
        if option.hasSeparateAudio {
            parts.append(TotusStrings.Media.separateAudio)
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    /// "m:ss", or "h:mm:ss" from an hour on.
    static func clock(_ seconds: Double) -> String {
        let total = Int(min(max(seconds, 0), 1_000_000_000).rounded())
        let hours = total / 3600
        let minutes = total / 60 % 60
        let rest = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, rest)
        }
        return String(format: "%d:%02d", minutes, rest)
    }
}
