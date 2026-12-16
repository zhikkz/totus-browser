// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Combine
import Common
import Foundation

/// The video downloads (M7). One task runs at a time, only while the app is in the foreground: going to the
/// background stops it, and it carries on from its downloaded segments when the app comes back or starts again.
/// Every change is saved. A finished file is announced like any other download (`.FileDidDownload`).
@MainActor
final class TotusMediaDownloads: ObservableObject {
    /// What runs a task, and what to do once it ended.
    struct Prepared {
        let runner: TotusMediaTaskRunner
        let finish: @MainActor () async -> Void
    }

    /// Makes what runs a task, given the task's folder.
    typealias MakeRunner = @MainActor (TotusMediaTask, URL) async throws -> Prepared

    private struct Running {
        let id: UUID
        let token: UUID
        let task: Task<Void, Never>
    }

    @Published private(set) var tasks: [TotusMediaTask] = []
    /// The last file a task put in Downloads.
    @Published private(set) var lastFinished: URL?

    private let store: TotusMediaTaskStore
    private let notificationCenter: NotificationCenter
    private let makeRunner: MakeRunner
    private var running: Running?
    /// Called with the file once a task finishes; kept only while the app runs.
    private var finishHandlers: [UUID: @MainActor (URL) -> Void] = [:]
    /// Runs stopped but maybe not ended yet: a task starts again only once its last run ended.
    private var stopping: [UUID: Task<Void, Never>] = [:]
    private var isLoaded = false
    /// False once the saved list turned out to be from a newer version, which is left as it is.
    private var canSave = true
    private var isInForeground = true

    init(store: TotusMediaTaskStore,
         notificationCenter: NotificationCenter = .default,
         makeRunner: @escaping MakeRunner) {
        self.store = store
        self.notificationCenter = notificationCenter
        self.makeRunner = makeRunner
    }

    /// Reads the saved tasks once. A task that was running when the app stopped waits to start again, and the
    /// folders of tasks no longer listed, like private ones, are deleted. A list that cannot be read yet, before the
    /// device's first unlock, is read on the next call; one that is damaged is started again empty.
    func load() {
        guard !isLoaded else { return }
        var saved: [TotusMediaTask] = []
        do {
            saved = try store.load().map { task -> TotusMediaTask in
                var task = task
                if task.isActive {
                    task.phase = .waiting
                }
                return task
            }
        } catch TotusMediaTaskStoreError.newerVersion {
            canSave = false
        } catch is DecodingError {
            saved = []
        } catch {
            return
        }
        isLoaded = true
        tasks = saved + tasks
        if canSave {
            store.removeFolders(except: Set(tasks.map(\.id)))
        }
        startNext()
    }

    /// Adds a task; `onFinish` gets its file in Downloads if it finishes before the app stops.
    func add(_ task: TotusMediaTask, onFinish: (@MainActor (URL) -> Void)? = nil) {
        tasks.append(task)
        finishHandlers[task.id] = onFinish
        save()
        startNext()
    }

    func pause(_ id: UUID) {
        guard let task = task(id), task.phase == .waiting || task.isActive else { return }
        stop(id)
        update(id) { $0.phase = .paused }
        save()
        startNext()
    }

    /// Starts a paused or failed task again, from the segments it downloaded.
    func resume(_ id: UUID) {
        guard let task = task(id), task.phase == .paused || task.isFailed else { return }
        update(id) { $0.phase = .waiting }
        save()
        startNext()
    }

    /// Stops the task and deletes it with what it downloaded.
    func delete(_ id: UUID) {
        stop(id)
        tasks.removeAll { $0.id == id }
        finishHandlers[id] = nil
        let folder = store.folder(of: id)
        let previous = stopping.removeValue(forKey: id)
        Task {
            await previous?.value
            try? FileManager.default.removeItem(at: folder)
        }
        save()
        startNext()
    }

    /// In the background the running task stops and waits; in the foreground the next waiting one starts.
    func setInForeground(_ inForeground: Bool) {
        isInForeground = inForeground
        if !inForeground, let id = running?.id {
            stop(id)
            update(id) { $0.phase = .waiting }
            save()
        } else {
            startNext()
        }
    }

    /// Ends private tasks with private browsing: they are deleted with what they downloaded.
    func endPrivateBrowsing() {
        for task in tasks where task.isPrivate {
            delete(task.id)
        }
    }

    /// Deletes the tasks of a deleted profile with what they downloaded.
    func removeTasks(ofProfile profileID: UUID) {
        for task in tasks where (task.profileID ?? TotusProfile.defaultID) == profileID {
            delete(task.id)
        }
    }

    // MARK: - Running

    private func startNext() {
        guard isLoaded, isInForeground, running == nil,
              let next = tasks.first(where: { $0.phase == .waiting })
        else { return }
        let token = UUID()
        update(next.id) { $0.phase = .downloading }
        let previous = stopping.removeValue(forKey: next.id)
        let task = Task { [weak self] in
            await previous?.value
            await self?.run(next, token: token)
        }
        running = Running(id: next.id, token: token, task: task)
    }

    private func run(_ task: TotusMediaTask, token: UUID) async {
        var result: Result<URL, Error>
        var finish: (@MainActor () async -> Void)?
        do {
            let folder = try store.makeFolder(of: task.id)
            let prepared = try await makeRunner(task, folder)
            finish = prepared.finish
            let file = try await prepared.runner.run(task) { completed, total in
                Task { @MainActor [weak self] in
                    self?.progress(task.id, token: token, completed: completed, total: total)
                }
            }
            result = .success(file)
        } catch {
            result = .failure(error)
        }
        await finish?()

        let isCurrent = running?.token == token
        switch result {
        case .success(let file):
            tasks.removeAll { $0.id == task.id }
            try? FileManager.default.removeItem(at: store.folder(of: task.id))
            lastFinished = file
            notificationCenter.post(name: .FileDidDownload, object: file)
            finishHandlers.removeValue(forKey: task.id)?(file)
        case .failure(let error):
            if isCurrent {
                update(task.id) { $0.phase = Self.phase(for: error) }
            }
        }
        if isCurrent {
            running = nil
        }
        save()
        startNext()
    }

    private func progress(_ id: UUID, token: UUID, completed: Int, total: Int) {
        guard running?.token == token else { return }
        update(id) { item in
            guard total != item.totalSegments || completed > item.completedSegments else { return }
            item.completedSegments = completed
            item.totalSegments = total
            if completed == total {
                item.phase = .joining
            }
        }
        if completed == total || completed.isMultiple(of: 10) {
            save()
        }
    }

    private func stop(_ id: UUID) {
        guard let running, running.id == id else { return }
        running.task.cancel()
        stopping[id] = running.task
        self.running = nil
    }

    static func phase(for error: Error) -> TotusMediaTask.Phase {
        if case TotusMediaError.protectedContent(let marker) = error {
            return .protected(marker)
        }
        return .failed(String(failureReason(error).prefix(300)))
    }

    /// What went wrong, as the tasks section says it.
    static func failureReason(_ error: Error) -> String {
        switch error {
        case AppError.profileGone:
            return TotusStrings.Media.failedProfileGone
        case TotusSegmentDownloader.Error.failed(let segment, _, let reason) where segment >= 0:
            return String(format: TotusStrings.Media.failedSegment, segment + 1, reason)
        case TotusTabSegmentFetcher.Error.status(let code):
            return String(format: TotusStrings.Media.failedStatus, code)
        case TotusMediaTaskRunner.Error.cannotCombine:
            return TotusStrings.Media.failedCannotCombine
        case TotusMediaError.unsupported(let detail):
            return String(format: TotusStrings.Media.failedUnsupported, detail)
        case let error as URLError:
            return error.localizedDescription
        default:
            return String(describing: error)
        }
    }

    // MARK: - Tasks

    private func task(_ id: UUID) -> TotusMediaTask? {
        tasks.first { $0.id == id }
    }

    private func update(_ id: UUID, _ change: (inout TotusMediaTask) -> Void) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        change(&tasks[index])
    }

    private func save() {
        guard isLoaded, canSave else { return }
        try? store.save(tasks)
    }
}
