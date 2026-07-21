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

        await export.export()

        guard export.status == .completed else {
            try? FileManager.default.removeItem(at: tmpMOV)
            throw LivePhotoMOVError.videoWriteFailed(export.error)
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

        let videoDesc = try await videoTrack.load(.formatDescriptions).first!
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
        CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
            allocator: kCFAllocatorDefault, metadataType: kCMMetadataFormatType_Boxed,
            metadataSpecifications: [spec] as CFArray, formatDescriptionOut: &fd
        )
        let mIn = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: fd!)
        mIn.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: mIn)
        writer.add(mIn)

        reader.startReading()
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        // Still Image Time metadata
        let si = AVMutableMetadataItem()
        si.identifier = AVMetadataIdentifier("mdta/com.apple.quicktime.still-image-time")
        si.value = NSNumber(value: -1)
        si.dataType = kCMMetadataBaseDataType_SInt8 as String
        let stillTime = CMTime(value: stillImageTimeUs, timescale: 1_000_000)
        _ = adaptor.append(AVTimedMetadataGroup(items: [si], timeRange: CMTimeRange(start: stillTime, duration: .invalid)))
        mIn.markAsFinished()

        // 同步读写（避免 dispatch queue 竞态）
        let readQueue = DispatchQueue(label: "lp.copy")
        let doneGroup = DispatchGroup()

        doneGroup.enter()
        readQueue.async {
            defer { doneGroup.leave() }
            while vIn.isReadyForMoreMediaData || aIn?.isReadyForMoreMediaData == true {
                var didWork = false
                if vIn.isReadyForMoreMediaData, let s = vOut.copyNextSampleBuffer() {
                    vIn.append(s); didWork = true
                }
                if aIn?.isReadyForMoreMediaData == true, let s = aOut?.copyNextSampleBuffer() {
                    aIn?.append(s); didWork = true
                }
                if !didWork { break }
            }
            vIn.markAsFinished()
            aIn?.markAsFinished()
        }

        doneGroup.wait()

        // 等待写入完成
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            writer.finishWriting {
                if writer.status == .completed { c.resume() }
                else { c.resume(throwing: LivePhotoMOVError.videoWriteFailed(writer.error)) }
            }
        }
    }

    private func getTrack(from asset: AVAsset, mediaType: AVMediaType) async throws -> AVAssetTrack {
        let tracks = try await asset.loadTracks(withMediaType: mediaType)
        guard let track = tracks.first else { throw LivePhotoMOVError.noTrack(mediaType) }
        return track
    }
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
