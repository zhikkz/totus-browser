// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import AudioToolbox
import CoreMedia
import Foundation

/// Core Media descriptions and sample buffers for what `TotusTSDemuxer` reads, so it can be written into an MP4 as it
/// is.
enum TotusMP4Formats {
    enum Error: Swift.Error, Equatable, Sendable {
        case unreadableParameterSets(OSStatus)
        case unsupportedAudio(String)
        case sampleBuffer(OSStatus)
    }

    /// Video with 4-byte NAL unit lengths, from `TotusTSDemuxer.parameterSets`.
    static func video(_ codec: TotusTSDemuxer.Codec, parameterSets: [Data]) throws -> CMFormatDescription {
        let bytes = parameterSets.flatMap { [UInt8]($0) }
        let sizes = parameterSets.map(\.count)
        let offsets = sizes.dropLast().reduce(into: [0]) { offsets, size in
            offsets.append(offsets[offsets.count - 1] + size)
        }
        var format: CMFormatDescription?
        let status = bytes.withUnsafeBufferPointer { buffer -> OSStatus in
            guard let base = buffer.baseAddress, !sizes.contains(0) else {
                return kCMFormatDescriptionError_InvalidParameter
            }
            let pointers = offsets.map { base + $0 }
            switch codec {
            case .h264:
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault,
                    parameterSetCount: sizes.count,
                    parameterSetPointers: pointers,
                    parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4,
                    formatDescriptionOut: &format
                )
            case .hevc:
                return CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                    allocator: kCFAllocatorDefault,
                    parameterSetCount: sizes.count,
                    parameterSetPointers: pointers,
                    parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4,
                    extensions: nil,
                    formatDescriptionOut: &format
                )
            case .aac, .other:
                return kCMFormatDescriptionError_InvalidParameter
            }
        }
        guard status == noErr, let format else { throw Error.unreadableParameterSets(status) }
        return format
    }

    static func audio(_ configuration: TotusAACConfiguration) throws -> CMFormatDescription {
        guard let sampleRate = configuration.sampleRate else {
            throw Error.unsupportedAudio("AAC sampling frequency index \(configuration.frequencyIndex)")
        }
        guard let channels = channelCount(configuration.channelConfiguration) else {
            throw Error.unsupportedAudio("AAC channel configuration \(configuration.channelConfiguration)")
        }
        var description = AudioStreamBasicDescription(
            mSampleRate: Float64(sampleRate),
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: AudioFormatFlags(configuration.objectType),
            mBytesPerPacket: 0,
            mFramesPerPacket: 1024,
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 0,
            mReserved: 0
        )
        let cookie = [UInt8](elementaryStreamDescriptor(configuration.audioSpecificConfig))
        var format: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &description,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: cookie.count,
            magicCookie: cookie,
            extensions: nil,
            formatDescriptionOut: &format
        )
        guard status == noErr, let format else { throw Error.unsupportedAudio("Core Media status \(status)") }
        return format
    }

    /// The MPEG-4 `ES_Descriptor` around an AudioSpecificConfig: the magic cookie Core Media keeps for AAC, and the
    /// body of an MP4's `esds` box.
    static func elementaryStreamDescriptor(_ audioSpecificConfig: Data) -> Data {
        let decoderSpecificInfo = descriptor(tag: 0x05, [UInt8](audioSpecificConfig))
        // MPEG-4 audio, an audio stream, then a zero buffer size, maximum and average bitrate.
        let decoderConfig = descriptor(tag: 0x04, [0x40, 0x15] + [UInt8](repeating: 0, count: 11) + decoderSpecificInfo)
        let slConfig = descriptor(tag: 0x06, [0x02])
        return Data(descriptor(tag: 0x03, [0, 0, 0] + decoderConfig + slConfig))
    }

    /// One sample, marked as not a sync sample unless `isSync`.
    static func sampleBuffer(_ data: Data,
                             format: CMFormatDescription,
                             timing: CMSampleTimingInfo,
                             isSync: Bool) throws -> CMSampleBuffer {
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: data.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: data.count,
            flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block
        )
        guard status == kCMBlockBufferNoErr, let block else { throw Error.sampleBuffer(status) }
        status = data.withUnsafeBytes { bytes -> OSStatus in
            guard let base = bytes.baseAddress else { return kCMBlockBufferBadLengthParameterErr }
            return CMBlockBufferReplaceDataBytes(with: base,
                                                 blockBuffer: block,
                                                 offsetIntoDestination: 0,
                                                 dataLength: data.count)
        }
        guard status == kCMBlockBufferNoErr else { throw Error.sampleBuffer(status) }

        var timing = timing
        var size = data.count
        var buffer: CMSampleBuffer?
        status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: format,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &size,
            sampleBufferOut: &buffer
        )
        guard status == noErr, let buffer else { throw Error.sampleBuffer(status) }
        if !isSync,
           let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: NSMutableDictionary.self)
            first[kCMSampleAttachmentKey_NotSync] = true
        }
        return buffer
    }

    private static func descriptor(tag: UInt8, _ body: [UInt8]) -> [UInt8] {
        [tag, UInt8(body.count)] + body
    }

    private static func channelCount(_ configuration: Int) -> Int? {
        switch configuration {
        case 1...6: return configuration
        case 7: return 8
        default: return nil
        }
    }
}
