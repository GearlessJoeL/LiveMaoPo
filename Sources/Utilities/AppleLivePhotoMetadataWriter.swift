import Foundation
@preconcurrency import AVFoundation
import CoreMedia

// MARK: - Apple Live Photo MOV 封装器（两步法）

struct AppleLivePhotoMetadataWriter {

    /// MP4 → MOV with Live Photo metadata
    func writeLivePhotoMOV(
        from mp4URL: URL,
        to destinationURL: URL,
        assetIdentifier: String,
        stillImageTimeUs: Int64
    ) async throws {

        // Step 1: MP4 → MOV（AVAssetExportSession passthrough，可靠处理 HEVC）
        let asset = AVURLAsset(url: mp4URL)
        let tmpMOV = destinationURL.deletingLastPathComponent()
            .appendingPathComponent("tmp_\(UUID().uuidString).mov")

        guard let export = AVAssetExportSession(
            asset: asset, presetName: AVAssetExportPresetPassthrough
        ) else {
            throw LivePhotoMOVError.videoWriteFailed(nil)
        }

        export.outputFileType = .mov
        export.outputURL = tmpMOV

        // 设置顶层 Content Identifier
        let ci = AVMutableMetadataItem()
        ci.identifier = .quickTimeMetadataContentIdentifier
        ci.value = assetIdentifier as NSString
        ci.dataType = "com.apple.metadata.datatype.UTF-8"
        ci.extendedLanguageTag = "und"
        export.metadata = [ci]

        do {
            if #available(macOS 15.0, *) {
                try await export.export(to: tmpMOV, as: .mov)
            } else {
                await export.export()
                guard export.status == .completed else {
                    throw LivePhotoMOVError.videoWriteFailed(export.error)
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: tmpMOV)
            throw error
        }

        // Step 2: 添加 still-image-time 定时元数据轨道
        try await addStillImageTimeTrack(
            sourceMOV: tmpMOV,
            destinationURL: destinationURL,
            stillImageTimeUs: stillImageTimeUs
        )

        try? FileManager.default.removeItem(at: tmpMOV)
    }

    private func addStillImageTimeTrack(
        sourceMOV: URL,
        destinationURL: URL,
        stillImageTimeUs: Int64
    ) async throws {
        let asset = AVURLAsset(url: sourceMOV)

        let videoTrack = try await getTrack(from: asset, mediaType: .video)
        let audioTrack = try? await getTrack(from: asset, mediaType: .audio)

        guard let videoDesc = try await videoTrack.load(.formatDescriptions).first else {
            throw LivePhotoMOVError.noTrack(.video)
        }
        let audioDesc: CMFormatDescription? = if let at = audioTrack {
            (try? await at.load(.formatDescriptions).first) ?? nil
        } else { nil }

        let vMeta = try await asset.load(.metadata)

        let reader = try AVAssetReader(asset: asset)
        let vOut = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
        reader.add(vOut)

        let aOut: AVAssetReaderTrackOutput?
        if let at = audioTrack {
            aOut = AVAssetReaderTrackOutput(track: at, outputSettings: nil)
            reader.add(aOut!)
        } else { aOut = nil }

        let writer = try AVAssetWriter(outputURL: destinationURL, fileType: .mov)

        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: videoDesc)
        vIn.expectsMediaDataInRealTime = false
        writer.add(vIn)

        let aIn: AVAssetWriterInput?
        if let ad = audioDesc {
            aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: ad)
            aIn!.expectsMediaDataInRealTime = false
            writer.add(aIn!)
        } else { aIn = nil }

        // 继承顶层 Content Identifier
        writer.metadata = vMeta

        // still-image-time metadata track
        let spec: [String: Any] = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: "mdta/com.apple.quicktime.still-image-time",
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: kCMMetadataBaseDataType_SInt8 as String
        ]
        var fd: CMFormatDescription?
        let formatStatus = CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
            allocator: kCFAllocatorDefault, metadataType: kCMMetadataFormatType_Boxed,
            metadataSpecifications: [spec] as CFArray, formatDescriptionOut: &fd
        )
        guard formatStatus == noErr, let fd else {
            throw LivePhotoMOVError.cannotCreateMetadataFormat
        }
        let mIn = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: fd)
        mIn.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: mIn)
        writer.add(mIn)

        guard reader.startReading(), writer.startWriting() else {
            throw LivePhotoMOVError.videoWriteFailed(writer.error ?? reader.error)
        }
        writer.startSession(atSourceTime: .zero)

        // Still Image Time metadata
        let si = AVMutableMetadataItem()
        si.identifier = AVMetadataIdentifier("mdta/com.apple.quicktime.still-image-time")
        si.value = NSNumber(value: -1)
        si.dataType = kCMMetadataBaseDataType_SInt8 as String
        let stillTime = CMTime(value: stillImageTimeUs, timescale: 1_000_000)
        guard adaptor.append(AVTimedMetadataGroup(
            items: [si],
            timeRange: CMTimeRange(start: stillTime, duration: .invalid)
        )) else {
            throw LivePhotoMOVError.videoWriteFailed(writer.error)
        }
        mIn.markAsFinished()

        // Feed video and audio independently. The writer applies backpressure;
        // temporarily not-ready inputs must be resumed instead of truncated.
        let doneGroup = DispatchGroup()
        let copyState = AssetCopyState()
        AssetCopyLane(input: vIn, output: vOut, group: doneGroup, state: copyState)
            .start(on: DispatchQueue(label: "lp.copy.video"))
        if let aIn, let aOut {
            AssetCopyLane(input: aIn, output: aOut, group: doneGroup, state: copyState)
                .start(on: DispatchQueue(label: "lp.copy.audio"))
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            doneGroup.notify(queue: .global(qos: .userInitiated)) {
                continuation.resume()
            }
        }

        if let copyError = copyState.error {
            reader.cancelReading()
            writer.cancelWriting()
            throw copyError
        }
        guard reader.status == .completed else {
            writer.cancelWriting()
            throw LivePhotoMOVError.videoWriteFailed(reader.error)
        }

        // 等待写入完成
        let writerBox = UncheckedSendableBox(writer)
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            writerBox.value.finishWriting {
                if writerBox.value.status == .completed { c.resume() }
                else { c.resume(throwing: LivePhotoMOVError.videoWriteFailed(writerBox.value.error)) }
            }
        }
    }

    private func getTrack(from asset: AVAsset, mediaType: AVMediaType) async throws -> AVAssetTrack {
        let tracks = try await asset.loadTracks(withMediaType: mediaType)
        guard let track = tracks.first else { throw LivePhotoMOVError.noTrack(mediaType) }
        return track
    }
}

// MARK: - Backpressure-aware media copying

private final class AssetCopyState: @unchecked Sendable {
    private let lock = NSLock()
    private var storedError: Error?

    var error: Error? { lock.withLock { storedError } }

    func record(_ error: Error) {
        lock.withLock {
            if storedError == nil { storedError = error }
        }
    }
}

private final class AssetCopyLane: @unchecked Sendable {
    private let input: AVAssetWriterInput
    private let output: AVAssetReaderOutput
    private let group: DispatchGroup
    private let state: AssetCopyState
    private let finishLock = NSLock()
    private var didFinish = false

    init(
        input: AVAssetWriterInput,
        output: AVAssetReaderOutput,
        group: DispatchGroup,
        state: AssetCopyState
    ) {
        self.input = input
        self.output = output
        self.group = group
        self.state = state
    }

    func start(on queue: DispatchQueue) {
        group.enter()
        input.requestMediaDataWhenReady(on: queue) { [self] in
            while input.isReadyForMoreMediaData {
                guard let sample = output.copyNextSampleBuffer() else {
                    finish()
                    return
                }
                guard input.append(sample) else {
                    finish(error: LivePhotoMOVError.videoWriteFailed(nil))
                    return
                }
            }
        }
    }

    private func finish(error: Error? = nil) {
        let shouldFinish = finishLock.withLock {
            guard !didFinish else { return false }
            didFinish = true
            return true
        }
        guard shouldFinish else { return }
        if let error { state.record(error) }
        input.markAsFinished()
        group.leave()
    }
}

private final class UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

// MARK: - Error

enum LivePhotoMOVError: LocalizedError {
    case noTrack(AVMediaType)
    case cannotCreateMetadataFormat
    case videoWriteFailed(Error?)

    var errorDescription: String? {
        switch self {
        case .noTrack(let t): return "视频文件中没有找到 \(t.rawValue) 轨道"
        case .cannotCreateMetadataFormat: return "无法创建 Live Photo 元数据格式"
        case .videoWriteFailed(let e): return "视频写入失败: \(e?.localizedDescription ?? "未知错误")"
        }
    }
}
