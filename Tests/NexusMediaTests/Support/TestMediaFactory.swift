import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

/// Generates tiny real media files at test time with AVAssetWriter.
enum TestMediaFactory {
    struct GenerationError: Error, CustomStringConvertible {
        var description: String
    }

    /// H.264 video-only `.mp4` (64×64, 10 fps).
    static func makeH264Video(at url: URL, frames: Int = 10) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: any Sendable] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 64,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64,
            kCVPixelBufferHeightKey as String: 64,
        ])
        guard writer.canAdd(input) else { throw GenerationError(description: "cannot add video input") }
        writer.add(input)
        guard writer.startWriting() else {
            throw GenerationError(description: "startWriting: \(writer.error?.localizedDescription ?? "?")")
        }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<frames {
            try await waitReady(input)
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let pb = buffer else { throw GenerationError(description: "pixel buffer") }
            CVPixelBufferLockBaseAddress(pb, [])
            if let base = CVPixelBufferGetBaseAddress(pb) {
                memset(base, Int32(frame * 20 % 255), CVPixelBufferGetDataSize(pb))
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            guard adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)) else {
                throw GenerationError(description: "append frame: \(writer.error?.localizedDescription ?? "?")")
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw GenerationError(description: "video writer: \(writer.error?.localizedDescription ?? "?")")
        }
    }

    /// AAC audio-only `.m4a` (44.1 kHz mono sine, ~1 s).
    static func makeAACAudio(at url: URL, seconds: Double = 1) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        let settings: [String: any Sendable] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
        ]
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw GenerationError(description: "cannot add audio input") }
        writer.add(input)
        guard writer.startWriting() else {
            throw GenerationError(description: "startWriting: \(writer.error?.localizedDescription ?? "?")")
        }
        writer.startSession(atSourceTime: .zero)

        var asbd = AudioStreamBasicDescription(
            mSampleRate: 44_100, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1,
            mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
                                       magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                       formatDescriptionOut: &format)
        guard let format else { throw GenerationError(description: "audio format") }

        let framesPerBuffer = 1024
        let totalFrames = Int(seconds * 44_100)
        var offset = 0
        while offset < totalFrames {
            try await waitReady(input)
            let count = min(framesPerBuffer, totalFrames - offset)
            var samples = [Int16](repeating: 0, count: count)
            for i in 0..<count {
                samples[i] = Int16(sin(Double(offset + i) * 2 * .pi * 440 / 44_100) * 8_000)
            }
            let length = count * 2
            var block: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: length,
                                               blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                                               offsetToData: 0, dataLength: length, flags: 0, blockBufferOut: &block)
            guard let block else { throw GenerationError(description: "block buffer") }
            samples.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: length)
                }
            }
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 44_100),
                                            presentationTimeStamp: CMTime(value: CMTimeValue(offset), timescale: 44_100),
                                            decodeTimeStamp: .invalid)
            var sampleSize = 2
            var sample: CMSampleBuffer?
            CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
                                      sampleCount: count, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                      sampleSizeEntryCount: 1, sampleSizeArray: &sampleSize, sampleBufferOut: &sample)
            guard let sample, input.append(sample) else {
                throw GenerationError(description: "append audio: \(writer.error?.localizedDescription ?? "?")")
            }
            offset += count
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw GenerationError(description: "audio writer: \(writer.error?.localizedDescription ?? "?")")
        }
    }

    private static func waitReady(_ input: AVAssetWriterInput) async throws {
        var spins = 0
        while !input.isReadyForMoreMediaData {
            spins += 1
            guard spins < 2_000 else { throw GenerationError(description: "writer input never became ready") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Track counts of a media file.
    static func trackCounts(of url: URL) async throws -> (video: Int, audio: Int) {
        let asset = AVURLAsset(url: url)
        let video = try await asset.loadTracks(withMediaType: .video).count
        let audio = try await asset.loadTracks(withMediaType: .audio).count
        return (video, audio)
    }
}
