import AVFoundation

/// Makes a recorded video ready to upload.
enum VideoPreparer {
    nonisolated static let maxBytes = 20 << 20 // the server's limit

    /// A smaller MP4 without the place and camera that phones save in videos.
    @concurrent nonisolated static func mp4(from url: URL) async throws -> Data {
        let out = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        guard let export = AVAssetExportSession(asset: AVURLAsset(url: url), presetName: AVAssetExportPreset960x540)
        else { throw InputProblem(tr("This video can't be opened. Please record it again.")) }
        export.metadataItemFilter = .forSharing()
        export.shouldOptimizeForNetworkUse = true
        do {
            try await export.export(to: out, as: .mp4)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw InputProblem(tr("This video can't be opened. Please record it again."))
        }
        let data = try Data(contentsOf: out)
        guard data.count <= maxBytes else { throw InputProblem(tr("This video is too long. Please record a shorter one.")) }
        return data
    }
}
