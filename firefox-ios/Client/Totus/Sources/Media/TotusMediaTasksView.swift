// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Combine
import SwiftUI
import UIKit

/// The video download tasks, at the top of the Downloads panel.
struct TotusMediaTasksView: View {
    let tasks: [TotusMediaTask]
    let onAction: (TotusMediaTaskFormat.Action, UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(TotusStrings.Media.tasksTitle)
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(tasks) { task in
                TotusMediaTaskRow(task: task) { onAction($0, task.id) }
                Divider()
                    .padding(.leading, 16)
            }
            Text(TotusStrings.Media.tasksFooter)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
    }
}

private struct TotusMediaTaskRow: View {
    let task: TotusMediaTask
    let onAction: (TotusMediaTaskFormat.Action) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(task.name)
                    .font(.body)
                    .lineLimit(2)
                if let progress = TotusMediaTaskFormat.progress(of: task) {
                    ProgressView(value: progress)
                }
                Text(TotusMediaTaskFormat.status(of: task))
                    .font(.footnote)
                    .foregroundStyle(TotusMediaTaskFormat.isProblem(task) ? Color.red : Color.secondary)
            }
            Spacer(minLength: 0)
            if let action = TotusMediaTaskFormat.primaryAction(of: task) {
                Button {
                    onAction(action)
                } label: {
                    Image(systemName: TotusMediaTaskFormat.symbol(of: action))
                        .font(.title2)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(TotusMediaTaskFormat.title(of: action))
            }
            Menu {
                Button(role: .destructive) {
                    onAction(.delete)
                } label: {
                    Label(TotusStrings.Media.taskDelete, systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title2)
            }
            .accessibilityLabel(TotusStrings.Media.taskMore)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

/// The text and actions of the tasks section, apart from the views so they can be tested.
enum TotusMediaTaskFormat {
    enum Action: Equatable {
        case pause
        case resume
        case retry
        case delete
    }

    static func status(of task: TotusMediaTask) -> String {
        let status: String
        switch task.phase {
        case .waiting:
            status = TotusStrings.Media.taskWaiting
        case .downloading where task.totalSegments > 0:
            status = String(format: TotusStrings.Media.taskDownloading, task.completedSegments, task.totalSegments)
        case .downloading:
            status = TotusStrings.Media.taskStarting
        case .paused where task.totalSegments > 0:
            status = String(format: TotusStrings.Media.taskPausedAt, task.completedSegments, task.totalSegments)
        case .paused:
            status = TotusStrings.Media.taskPaused
        case .joining:
            status = TotusStrings.Media.taskJoining
        case .failed(let reason):
            status = String(format: TotusStrings.Media.taskFailed, reason)
        case .protected:
            status = TotusStrings.Media.protected
        }
        return task.isPrivate ? "\(status) · \(TotusStrings.Media.taskPrivate)" : status
    }

    /// How far the download is, when its segments are known.
    static func progress(of task: TotusMediaTask) -> Double? {
        switch task.phase {
        case .waiting, .downloading, .paused:
            guard task.totalSegments > 0 else { return nil }
            return min(1, Double(task.completedSegments) / Double(task.totalSegments))
        case .joining:
            return 1
        case .failed, .protected:
            return nil
        }
    }

    static func isProblem(_ task: TotusMediaTask) -> Bool {
        switch task.phase {
        case .failed, .protected: return true
        default: return false
        }
    }

    /// The button next to the task; deleting is in its menu.
    static func primaryAction(of task: TotusMediaTask) -> Action? {
        switch task.phase {
        case .waiting, .downloading: return .pause
        case .paused: return .resume
        case .failed: return .retry
        case .joining, .protected: return nil
        }
    }

    static func symbol(of action: Action) -> String {
        switch action {
        case .pause: return "pause.circle"
        case .resume: return "play.circle"
        case .retry: return "arrow.clockwise.circle"
        case .delete: return "trash"
        }
    }

    static func title(of action: Action) -> String {
        switch action {
        case .pause: return TotusStrings.Media.taskPause
        case .resume: return TotusStrings.Media.taskResume
        case .retry: return TotusStrings.Media.taskRetry
        case .delete: return TotusStrings.Media.taskDelete
        }
    }
}

extension TotusMediaDownloads {
    func perform(_ action: TotusMediaTaskFormat.Action, on id: UUID) {
        switch action {
        case .pause: pause(id)
        case .resume, .retry: resume(id)
        case .delete: delete(id)
        }
    }
}

/// Shows the tasks above a table's rows, as its header, and keeps the header's height in step with them.
@MainActor
final class TotusMediaTasksHeader: UIView {
    private let downloads: TotusMediaDownloads
    private let host: UIHostingController<TotusMediaTasksView>
    private weak var tableView: UITableView?
    private var observation: AnyCancellable?
    private var sizedWidth: CGFloat = 0
    private(set) var hasTasks = false
    /// Called when the first task comes or the last one goes.
    var onHasTasksChange: (() -> Void)?

    init(tableView: UITableView, parent: UIViewController, downloads: TotusMediaDownloads = .shared) {
        self.downloads = downloads
        self.tableView = tableView
        host = UIHostingController(rootView: TotusMediaTasksView(tasks: [], onAction: { _, _ in }))
        super.init(frame: .zero)
        host.view.backgroundColor = .clear
        parent.addChild(host)
        addSubview(host.view)
        host.didMove(toParent: parent)
        observation = downloads.$tasks
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tasks in
                MainActor.assumeIsolated { self?.show(tasks) }
            }
        show(downloads.tasks)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        host.view.frame = bounds
        guard hasTasks, bounds.width != sizedWidth else { return }
        DispatchQueue.main.async { [weak self] in self?.resize() }
    }

    private func show(_ tasks: [TotusMediaTask]) {
        let downloads = downloads
        host.rootView = TotusMediaTasksView(tasks: tasks) { action, id in
            downloads.perform(action, on: id)
        }
        let had = hasTasks
        hasTasks = !tasks.isEmpty
        resize()
        if had != hasTasks {
            onHasTasksChange?()
        }
    }

    private func resize() {
        guard let tableView else { return }
        guard hasTasks else {
            if tableView.tableHeaderView === self {
                tableView.tableHeaderView = nil
            }
            return
        }
        let width = tableView.bounds.width
        let height = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
        sizedWidth = width
        guard tableView.tableHeaderView !== self || frame.size != CGSize(width: width, height: height) else { return }
        frame = CGRect(x: 0, y: 0, width: width, height: height)
        tableView.tableHeaderView = self
    }
}
