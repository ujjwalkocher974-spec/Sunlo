import Foundation
import Observation
import UIKit
import WhisperKit

/// The speech models you can pick in Settings. Folder names are the ones
/// published at huggingface.co/argmaxinc/whisperkit-coreml.
enum SpeechModel: String, CaseIterable, Identifiable {
    case turbo = "openai_whisper-large-v3-v20240930_turbo_632MB"
    case maximum = "openai_whisper-large-v3_947MB"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .turbo: "Turbo"
        case .maximum: "Maximum accuracy"
        }
    }

    var sizeLabel: String {
        switch self {
        case .turbo: "≈ 632 MB"
        case .maximum: "≈ 947 MB"
        }
    }

    var detail: String {
        switch self {
        case .turbo: "Fast and very accurate. Recommended for most videos."
        case .maximum: "The most accurate, especially for Hindi and mixed speech. About 2–3× slower."
        }
    }
}

/// Downloads, finds and deletes speech models on the phone.
@MainActor
@Observable
final class ModelManager {
    static let shared = ModelManager()

    enum Status: Equatable {
        case notDownloaded
        case downloading(Double)
        case downloaded
        case failed(String)
    }

    private(set) var statuses: [SpeechModel: Status] = [:]

    var selected: SpeechModel {
        didSet { UserDefaults.standard.set(selected.rawValue, forKey: Self.selectedKey) }
    }

    private static let selectedKey = "speechModel"
    private static func pathKey(_ model: SpeechModel) -> String { "speechModelPath." + model.rawValue }

    private init() {
        selected = SpeechModel(rawValue: UserDefaults.standard.string(forKey: Self.selectedKey) ?? "") ?? .turbo
        refresh()
    }

    /// Where models are kept: Application Support/SpeechModels (not visible in Files).
    nonisolated static var modelsBase: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SpeechModels", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    nonisolated static func looksComplete(_ folder: URL) -> Bool {
        let needed = ["AudioEncoder.mlmodelc", "TextDecoder.mlmodelc", "MelSpectrogram.mlmodelc"]
        return needed.allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }

    private func storedFolder(_ model: SpeechModel) -> URL? {
        guard let relative = UserDefaults.standard.string(forKey: Self.pathKey(model)) else { return nil }
        return Self.modelsBase.appendingPathComponent(relative, isDirectory: true)
    }

    /// The model's folder, if it's fully downloaded.
    func folder(for model: SpeechModel) -> URL? {
        guard let folder = storedFolder(model), Self.looksComplete(folder) else { return nil }
        return folder
    }

    func isDownloaded(_ model: SpeechModel) -> Bool { folder(for: model) != nil }

    func status(_ model: SpeechModel) -> Status { statuses[model] ?? .notDownloaded }

    func isDownloading(_ model: SpeechModel) -> Bool {
        if case .downloading = status(model) { return true }
        return false
    }

    func refresh() {
        for model in SpeechModel.allCases where !isDownloading(model) {
            statuses[model] = isDownloaded(model) ? .downloaded : .notDownloaded
        }
    }

    func download(_ model: SpeechModel) async {
        if isDownloaded(model) {
            statuses[model] = .downloaded
            return
        }
        if isDownloading(model) {
            // Someone else started it; wait for that download to finish.
            while isDownloading(model) {
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            return
        }

        statuses[model] = .downloading(0)
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }

        do {
            let folder = try await WhisperKit.download(
                variant: model.rawValue,
                downloadBase: Self.modelsBase,
                progressCallback: { progress in
                    let fraction = progress.fractionCompleted
                    Task { @MainActor in
                        ModelManager.shared.updateProgress(model, fraction)
                    }
                }
            )
            // Remember the folder relative to SpeechModels, because the app's
            // own folder path can change after an update.
            let relative = folder.path.components(separatedBy: "/SpeechModels/").last ?? model.rawValue
            UserDefaults.standard.set(relative, forKey: Self.pathKey(model))
            statuses[model] = Self.looksComplete(folder)
                ? .downloaded
                : .failed("The download didn't finish. Try again on Wi-Fi.")
        } catch {
            statuses[model] = .failed("Download failed: \(error.localizedDescription)")
        }
    }

    private func updateProgress(_ model: SpeechModel, _ fraction: Double) {
        guard isDownloading(model) else { return }
        statuses[model] = .downloading(fraction)
    }

    func delete(_ model: SpeechModel) {
        if SpeechEngine.shared.isLoaded(model) {
            SpeechEngine.shared.unload()
        }
        if let folder = storedFolder(model) {
            try? FileManager.default.removeItem(at: folder)
        }
        UserDefaults.standard.removeObject(forKey: Self.pathKey(model))
        statuses[model] = .notDownloaded
    }
}
