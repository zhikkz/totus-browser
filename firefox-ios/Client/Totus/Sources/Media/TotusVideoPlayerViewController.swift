// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import AVKit
import Photos
import UIKit

/// Saves a video to the photo library.
protocol TotusPhotoSaving: Sendable {
    func saveVideo(at file: URL) async throws
}

struct TotusPhotoLibrary: TotusPhotoSaving {
    enum Error: Swift.Error, Equatable {
        case notAllowed
    }

    /// Asks only to add to the library, not to read it.
    func saveVideo(at file: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw Error.notAllowed }
        try await PHPhotoLibrary.shared().performChanges {
            _ = PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: file)
        }
    }
}

/// Plays a downloaded video (M7), with actions to share it, save it to Photos and save a copy to Files. Nothing is
/// requested: the file is on the device.
final class TotusVideoPlayerViewController: UIViewController {
    nonisolated static let playableExtensions: Set<String> = ["mp4", "m4v", "mov"]

    nonisolated static func canPlay(_ file: URL) -> Bool {
        file.isFileURL && playableExtensions.contains(file.pathExtension.lowercased())
    }

    static func navigationController(for file: URL) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: TotusVideoPlayerViewController(file: file))
        navigation.modalPresentationStyle = .fullScreen
        return navigation
    }

    private let file: URL
    private let photos: TotusPhotoSaving
    private let playerController = AVPlayerViewController()

    init(file: URL, photos: TotusPhotoSaving = TotusPhotoLibrary()) {
        self.file = file
        self.photos = photos
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        title = file.deletingPathExtension().lastPathComponent
        playerController.player = AVPlayer(url: file)
        addChild(playerController)
        playerController.view.frame = view.bounds
        playerController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(playerController.view)
        playerController.didMove(toParent: self)

        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.playerController.player?.pause()
            self?.dismiss(animated: true)
        })
        let actions = UIMenu(children: [
            UIAction(title: TotusStrings.Media.playerShare,
                     image: UIImage(systemName: "square.and.arrow.up"),
                     handler: { [weak self] _ in self?.share() }),
            UIAction(title: TotusStrings.Media.playerSaveToPhotos,
                     image: UIImage(systemName: "photo"),
                     handler: { [weak self] _ in self?.saveToPhotos() }),
            UIAction(title: TotusStrings.Media.playerSaveToFiles,
                     image: UIImage(systemName: "folder"),
                     handler: { [weak self] _ in self?.saveToFiles() }),
        ])
        let actionsItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: actions)
        actionsItem.accessibilityLabel = TotusStrings.Media.playerActions
        navigationItem.rightBarButtonItem = actionsItem
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        playerController.player?.play()
    }

    private func share() {
        let controller = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        controller.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(controller, animated: true)
    }

    private func saveToFiles() {
        let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        present(picker, animated: true)
    }

    private func saveToPhotos() {
        let photos = photos
        let file = file
        Task { [weak self] in
            let message: String
            do {
                try await photos.saveVideo(at: file)
                message = TotusStrings.Media.playerSavedToPhotos
            } catch {
                message = TotusStrings.Media.playerSaveToPhotosFailed
            }
            self?.tell(message)
        }
    }

    private func tell(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: TotusStrings.Media.done, style: .default))
        present(alert, animated: true)
    }
}
