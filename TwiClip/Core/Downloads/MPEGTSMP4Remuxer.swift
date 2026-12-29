import AudioToolbox
import AVFoundation
import CoreMedia
import Foundation

enum MPEGTSRemuxError: LocalizedError {
    case unreadableInput
    case noVideoSamplesFound
    case writerSetupFailed(String)
    case writerFailed(String)

    var errorDescription: String? {
        switch self {
        case .unreadableInput:
            return "无法读取下载的 TS 分片文件"
        case .noVideoSamplesFound:
            return "分片流中未检测到有效的 H.264 视频帧"
        case .writerSetupFailed(let detail):
            return "初始化 MP4 封装器失败：\(detail)"
        case .writerFailed(let detail):
            return "封装 MP4 视频失败：\(detail)"
        }
    }
}

/// Losslessly remuxes an MPEG-2 Transport Stream (H.264 Annex-B video + ADTS AAC audio) into an ISO-BMFF `.mp4` container using native CoreMedia & AVAssetWriter passthrough.
enum MPEGTSMP4Remuxer {
    private static let tsPacketSize = 188
    private static let aacSampleRates: [Int] = [
        96000, 88200, 64000, 48000, 44100, 32000,
        24000, 22050, 16000, 12000, 11025, 8000, 7350
    ]

    private struct VideoAccessUnit {
        let pts90k: Int64
        let dts90k: Int64
        let isKeyframe: Bool
        let avccPayload: Data
    }

    private struct AudioAACFrame {
        let pts90k: Int64
        let rawAAC: Data
    }

    static func remuxFile(at inputTSURL: URL, to outputMP4URL: URL) async throws {
        guard let handle = try? FileHandle(forReadingFrom: inputTSURL) else {
            throw MPEGTSRemuxError.unreadableInput
        }
        defer { try? handle.close() }

        var demuxer = DemuxState()
        let chunkByteCount = tsPacketSize * 512 // ~96 KB streaming chunks
        var carry = Data()

        while true {
            let chunk = (try? handle.read(upToCount: chunkByteCount)) ?? Data()
            if chunk.isEmpty { break }

            var buffer: Data
            if carry.isEmpty {
                buffer = chunk
            } else {
                buffer = carry
                buffer.append(chunk)
                carry.removeAll(keepingCapacity: true)
            }

            let syncOff = PinseHLSResourceLoader.detectMPEGTSSyncOffset(in: buffer)
            var offset = syncOff
            while offset + tsPacketSize <= buffer.count {
                if buffer[offset] == 0x47 {
                    demuxer.consumePacket(buffer, offset: offset)
                    offset += tsPacketSize
                } else {
                    offset += 1
                }
            }
            if offset < buffer.count {
                carry = buffer.subdata(in: offset..<buffer.count)
            }
        }
        demuxer.flushRemaining()

        try await writeMP4(state: demuxer, to: outputMP4URL)
    }

    static func remuxData(_ rawTSData: Data, to outputMP4URL: URL) async throws {
        let tsData = Data(rawTSData)
        var demuxer = DemuxState()
        let syncOff = PinseHLSResourceLoader.detectMPEGTSSyncOffset(in: tsData)
        var offset = syncOff
        while offset + tsPacketSize <= tsData.count {
            if tsData[offset] == 0x47 {
                demuxer.consumePacket(tsData, offset: offset)
                offset += tsPacketSize
            } else {
                offset += 1
            }
        }
        demuxer.flushRemaining()
        try await writeMP4(state: demuxer, to: outputMP4URL)
    }

    // MARK: - AVAssetWriter Passthrough Output

    private static func writeMP4(state: DemuxState, to outputMP4URL: URL) async throws {
        guard let sps = state.sps, let pps = state.pps, !state.videoUnits.isEmpty else {
            throw MPEGTSRemuxError.noVideoSamplesFound
        }

        var videoFormatDesc: CMFormatDescription?
        let statusV: OSStatus = sps.withUnsafeBytes { spsRaw in
            pps.withUnsafeBytes { ppsRaw in
                guard let spsBase = spsRaw.bindMemory(to: UInt8.self).baseAddress,
                      let ppsBase = ppsRaw.bindMemory(to: UInt8.self).baseAddress else {
                    return -1
                }
                let pointers: [UnsafePointer<UInt8>] = [spsBase, ppsBase]
                let sizes: [Int] = [sps.count, pps.count]
                return pointers.withUnsafeBufferPointer { ptrBuf in
                    sizes.withUnsafeBufferPointer { sizeBuf in
                        CMVideoFormatDescriptionCreateFromH264ParameterSets(
                            allocator: kCFAllocatorDefault,
                            parameterSetCount: 2,
                            parameterSetPointers: ptrBuf.baseAddress!,
                            parameterSetSizes: sizeBuf.baseAddress!,
                            nalUnitHeaderLength: 4,
                            formatDescriptionOut: &videoFormatDesc
                        )
                    }
                }
            }
        }

        guard statusV == noErr, let validVideoDesc = videoFormatDesc else {
            throw MPEGTSRemuxError.writerSetupFailed("H.264 FormatDescription OSStatus \(statusV)")
        }

        var audioFormatDesc: CMAudioFormatDescription?
        if !state.audioFrames.isEmpty, state.audioSampleRate > 0, state.audioChannels > 0 {
            audioFormatDesc = makeAACFormatDescription(
                objectType: state.audioObjectType,
                sampleRateIndex: state.audioSampleRateIndex,
                sampleRate: state.audioSampleRate,
                channels: state.audioChannels
            )
        }

        if FileManager.default.fileExists(atPath: outputMP4URL.path) {
            try? FileManager.default.removeItem(at: outputMP4URL)
        }

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputMP4URL, fileType: .mp4)
        } catch {
            throw MPEGTSRemuxError.writerSetupFailed(error.localizedDescription)
        }
        writer.shouldOptimizeForNetworkUse = true

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: validVideoDesc)
        videoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput) else {
            throw MPEGTSRemuxError.writerSetupFailed("无法添加 H.264 视频轨")
        }
        writer.add(videoInput)

        var optionalAudioInput: AVAssetWriterInput?
        if let validAudioDesc = audioFormatDesc {
            let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: validAudioDesc)
            aInput.expectsMediaDataInRealTime = false
            if writer.canAdd(aInput) {
                writer.add(aInput)
                optionalAudioInput = aInput
            }
        }

        guard writer.startWriting() else {
            throw MPEGTSRemuxError.writerFailed(writer.error?.localizedDescription ?? "startWriting failed")
        }

        // Normalize timestamps so track starts cleanly at 0
        let minVideoTime = state.videoUnits.map { min($0.pts90k, $0.dts90k) }.min() ?? 0
        let minAudioTime = state.audioFrames.map(\.pts90k).min() ?? minVideoTime
        let base90k = min(minVideoTime, minAudioTime)

        writer.startSession(atSourceTime: .zero)

        // Feed video access units
        for i in 0..<state.videoUnits.count {
            let unit = state.videoUnits[i]
            while !videoInput.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 2_000_000)
                if writer.status == .failed {
                    throw MPEGTSRemuxError.writerFailed(writer.error?.localizedDescription ?? "Video write error")
                }
            }

            let nextDTS = (i + 1 < state.videoUnits.count) ? state.videoUnits[i + 1].dts90k : (unit.dts90k + 3000)
            let durTicks = max(1, nextDTS - unit.dts90k)

            if let sampleBuf = makeVideoSampleBuffer(
                unit: unit,
                base90k: base90k,
                duration90k: durTicks,
                formatDescription: validVideoDesc
            ) {
                videoInput.append(sampleBuf)
            }
        }
        videoInput.markAsFinished()

        // Feed audio AAC frames if present
        if let audioInput = optionalAudioInput, let validAudioDesc = audioFormatDesc {
            let sr = Int32(state.audioSampleRate)
            for frame in state.audioFrames {
                while !audioInput.isReadyForMoreMediaData {
                    try await Task.sleep(nanoseconds: 2_000_000)
                    if writer.status == .failed {
                        break
                    }
                }
                if writer.status == .failed { break }

                if let sampleBuf = makeAudioSampleBuffer(
                    frame: frame,
                    base90k: base90k,
                    sampleRate: sr,
                    formatDescription: validAudioDesc
                ) {
                    audioInput.append(sampleBuf)
                }
            }
            audioInput.markAsFinished()
        }

        await writer.finishWriting()
        if writer.status == .failed {
            throw MPEGTSRemuxError.writerFailed(writer.error?.localizedDescription ?? "finishWriting failed")
        }
    }

    // MARK: - CoreMedia SampleBuffer Builders

    private static func makeVideoSampleBuffer(
        unit: VideoAccessUnit,
        base90k: Int64,
        duration90k: Int64,
        formatDescription: CMFormatDescription
    ) -> CMSampleBuffer? {
        let len = unit.avccPayload.count
        guard len > 0 else { return nil }

        var blockBuffer: CMBlockBuffer?
        let status1 = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: len,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: len,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard status1 == kCMBlockBufferNoErr, let validBlock = blockBuffer else { return nil }

        let status2 = unit.avccPayload.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: validBlock,
                offsetIntoDestination: 0,
                dataLength: len
            )
        }
        guard status2 == kCMBlockBufferNoErr else { return nil }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: duration90k, timescale: 90_000),
            presentationTimeStamp: CMTime(value: max(0, unit.pts90k - base90k), timescale: 90_000),
            decodeTimeStamp: (unit.dts90k != unit.pts90k)
                ? CMTime(value: max(0, unit.dts90k - base90k), timescale: 90_000)
                : .invalid
        )
        var sampleSize = len
        var sampleBuffer: CMSampleBuffer?

        let status3 = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: validBlock,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard status3 == noErr, let validSample = sampleBuffer else { return nil }

        if !unit.isKeyframe,
           let attachments = CMSampleBufferGetSampleAttachmentsArray(validSample, createIfNecessary: true) as? [NSMutableDictionary],
           let first = attachments.first {
            first[kCMSampleAttachmentKey_NotSync] = true
        }
        return validSample
    }

    private static func makeAudioSampleBuffer(
        frame: AudioAACFrame,
        base90k: Int64,
        sampleRate: Int32,
        formatDescription: CMAudioFormatDescription
    ) -> CMSampleBuffer? {
        let len = frame.rawAAC.count
        guard len > 0 else { return nil }

        var blockBuffer: CMBlockBuffer?
        let status1 = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: len,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: len,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard status1 == kCMBlockBufferNoErr, let validBlock = blockBuffer else { return nil }

        let status2 = frame.rawAAC.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: validBlock,
                offsetIntoDestination: 0,
                dataLength: len
            )
        }
        guard status2 == kCMBlockBufferNoErr else { return nil }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1024, timescale: sampleRate),
            presentationTimeStamp: CMTime(value: max(0, frame.pts90k - base90k), timescale: 90_000),
            decodeTimeStamp: .invalid
        )
        var sampleSize = len
        var sampleBuffer: CMSampleBuffer?
        let status3 = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: validBlock,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        return status3 == noErr ? sampleBuffer : nil
    }

    private static func makeAACFormatDescription(
        objectType: Int,
        sampleRateIndex: Int,
        sampleRate: Int,
        channels: Int
    ) -> CMAudioFormatDescription? {
        var inASBD = AudioStreamBasicDescription(
            mSampleRate: Float64(sampleRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: UInt32(2 * channels),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(2 * channels),
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var outASBD = AudioStreamBasicDescription(
            mSampleRate: Float64(sampleRate),
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: UInt32(MPEG4ObjectID.AAC_LC.rawValue),
            mBytesPerPacket: 0,
            mFramesPerPacket: 1024,
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 0,
            mReserved: 0
        )

        var converter: AudioConverterRef?
        guard AudioConverterNew(&inASBD, &outASBD, &converter) == noErr,
              let validConverter = converter else {
            return nil
        }
        defer { AudioConverterDispose(validConverter) }

        var actualSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        AudioConverterGetProperty(validConverter, kAudioConverterCurrentOutputStreamDescription, &actualSize, &outASBD)

        var cookieSize: UInt32 = 0
        guard AudioConverterGetPropertyInfo(validConverter, kAudioConverterCompressionMagicCookie, &cookieSize, nil) == noErr,
              cookieSize > 0 else {
            return nil
        }
        var cookie = [UInt8](repeating: 0, count: Int(cookieSize))
        guard AudioConverterGetProperty(validConverter, kAudioConverterCompressionMagicCookie, &cookieSize, &cookie) == noErr else {
            return nil
        }

        var desc: CMAudioFormatDescription?
        let status = cookie.withUnsafeBytes { cookieRaw -> OSStatus in
            CMAudioFormatDescriptionCreate(
                allocator: kCFAllocatorDefault,
                asbd: &outASBD,
                layoutSize: 0,
                layout: nil,
                magicCookieSize: Int(cookieSize),
                magicCookie: cookieRaw.baseAddress,
                extensions: nil,
                formatDescriptionOut: &desc
            )
        }
        return status == noErr ? desc : nil
    }

    // MARK: - Stateful MPEG-TS Demuxer

    private struct DemuxState {
        var pmtPID: Int = 0x1000
        var videoPID: Int = 0x0100
        var audioPID: Int = 0x0101

        var videoPESBuffer = Data()
        var audioPESBuffer = Data()

        var sps: Data?
        var pps: Data?
        var videoUnits: [VideoAccessUnit] = []

        var audioObjectType: Int = 2
        var audioSampleRateIndex: Int = 4
        var audioSampleRate: Int = 44100
        var audioChannels: Int = 2
        var audioFrames: [AudioAACFrame] = []

        mutating func consumePacket(_ buf: Data, offset: Int) {
            let b1 = Int(buf[offset + 1])
            let b2 = Int(buf[offset + 2])
            let b3 = Int(buf[offset + 3])

            let pusi = (b1 & 0x40) != 0
            let pid = ((b1 & 0x1F) << 8) | b2
            let afc = (b3 >> 4) & 0x03
            if afc == 2 { return } // adaptation field only, no payload

            var payloadStart = offset + 4
            if afc == 3 {
                let adaptLen = Int(buf[payloadStart])
                payloadStart += 1 + adaptLen
            }
            let packetEnd = offset + tsPacketSize
            guard payloadStart < packetEnd else { return }

            if pid == 0x0000 && pusi {
                parsePAT(buf, start: payloadStart, end: packetEnd)
            } else if pid == pmtPID && pusi {
                parsePMT(buf, start: payloadStart, end: packetEnd)
            } else if pid == videoPID {
                if pusi && !videoPESBuffer.isEmpty {
                    processVideoPES(videoPESBuffer)
                    videoPESBuffer.removeAll(keepingCapacity: true)
                }
                videoPESBuffer.append(buf.subdata(in: payloadStart..<packetEnd))
            } else if pid == audioPID {
                if pusi && !audioPESBuffer.isEmpty {
                    processAudioPES(audioPESBuffer)
                    audioPESBuffer.removeAll(keepingCapacity: true)
                }
                audioPESBuffer.append(buf.subdata(in: payloadStart..<packetEnd))
            }
        }

        mutating func flushRemaining() {
            if !videoPESBuffer.isEmpty {
                processVideoPES(videoPESBuffer)
                videoPESBuffer.removeAll()
            }
            if !audioPESBuffer.isEmpty {
                processAudioPES(audioPESBuffer)
                audioPESBuffer.removeAll()
            }
        }

        private mutating func parsePAT(_ buf: Data, start: Int, end: Int) {
            let ptr = Int(buf[start])
            let secStart = start + 1 + ptr
            guard secStart + 12 <= end else { return }
            let secLen = ((Int(buf[secStart + 1]) & 0x0F) << 8) | Int(buf[secStart + 2])
            let progEnd = min(end, secStart + 3 + secLen - 4)
            var pos = secStart + 8
            while pos + 4 <= progEnd {
                let progNum = (Int(buf[pos]) << 8) | Int(buf[pos + 1])
                let pid = ((Int(buf[pos + 2]) & 0x1F) << 8) | Int(buf[pos + 3])
                if progNum != 0 {
                    pmtPID = pid
                    return
                }
                pos += 4
            }
        }

        private mutating func parsePMT(_ buf: Data, start: Int, end: Int) {
            let ptr = Int(buf[start])
            let secStart = start + 1 + ptr
            guard secStart + 16 <= end else { return }
            let secLen = ((Int(buf[secStart + 1]) & 0x0F) << 8) | Int(buf[secStart + 2])
            let pInfoLen = ((Int(buf[secStart + 10]) & 0x0F) << 8) | Int(buf[secStart + 11])
            var pos = secStart + 12 + pInfoLen
            let streamsEnd = min(end, secStart + 3 + secLen - 4)
            while pos + 5 <= streamsEnd {
                let streamType = Int(buf[pos])
                let elemPID = ((Int(buf[pos + 1]) & 0x1F) << 8) | Int(buf[pos + 2])
                let esInfoLen = ((Int(buf[pos + 3]) & 0x0F) << 8) | Int(buf[pos + 4])
                if streamType == 0x1B {
                    videoPID = elemPID
                } else if streamType == 0x0F {
                    audioPID = elemPID
                }
                pos += 5 + esInfoLen
            }
        }

        private mutating func processVideoPES(_ pes: Data) {
            guard pes.count > 14, pes[0] == 0x00, pes[1] == 0x00, pes[2] == 0x01 else { return }
            let ptsDtsFlags = (Int(pes[7]) >> 6) & 0x03
            let headerDataLen = Int(pes[8])
            let esStart = 9 + headerDataLen
            guard esStart < pes.count else { return }

            var pts: Int64 = 0
            var dts: Int64 = 0
            if ptsDtsFlags >= 2 && pes.count >= 14 {
                pts = Self.readTimestamp90k(pes, at: 9)
                dts = pts
            }
            if ptsDtsFlags == 3 && pes.count >= 19 {
                dts = Self.readTimestamp90k(pes, at: 14)
            }

            let nalus = Self.splitAnnexBNALUs(pes, from: esStart)
            var avcc = Data()
            var isIDR = false
            var hasSlice = false

            for nalu in nalus where !nalu.isEmpty {
                let nalType = Int(nalu[nalu.startIndex] & 0x1F)
                switch nalType {
                case 7:
                    if sps == nil { sps = nalu }
                case 8:
                    if pps == nil { pps = nalu }
                case 5:
                    isIDR = true
                    hasSlice = true
                    Self.appendLengthPrefixedNALU(nalu, to: &avcc)
                case 1:
                    hasSlice = true
                    Self.appendLengthPrefixedNALU(nalu, to: &avcc)
                default:
                    break // Skip AUD (9), SEI (6), and filler NALUs
                }
            }

            if hasSlice && !avcc.isEmpty {
                videoUnits.append(VideoAccessUnit(pts90k: pts, dts90k: dts, isKeyframe: isIDR, avccPayload: avcc))
            }
        }

        private mutating func processAudioPES(_ pes: Data) {
            guard pes.count > 14, pes[0] == 0x00, pes[1] == 0x00, pes[2] == 0x01 else { return }
            let ptsDtsFlags = (Int(pes[7]) >> 6) & 0x03
            let headerDataLen = Int(pes[8])
            var pos = 9 + headerDataLen
            guard pos + 7 <= pes.count else { return }

            let basePTS: Int64 = (ptsDtsFlags >= 2) ? Self.readTimestamp90k(pes, at: 9) : (audioFrames.last?.pts90k ?? 0)
            var frameIndexInPES: Int64 = 0

            while pos + 7 <= pes.count {
                // Syncword 0xFFF (12 bits)
                if pes[pos] != 0xFF || (pes[pos + 1] & 0xF0) != 0xF0 {
                    pos += 1
                    continue
                }
                let protectionAbsent = (pes[pos + 1] & 0x01) != 0
                let headerSize = protectionAbsent ? 7 : 9

                let profile = Int((pes[pos + 2] >> 6) & 0x03)
                let freqIdx = Int((pes[pos + 2] >> 2) & 0x0F)
                let cTop: Int = Int(pes[pos + 2] & 0x01) << 2
                let cBot: Int = Int(pes[pos + 3] >> 6) & 0x03
                let chanCfg: Int = cTop | cBot

                let fHigh: Int = Int(pes[pos + 3] & 0x03) << 11
                let fMid: Int = Int(pes[pos + 4]) << 3
                let fLow: Int = Int(pes[pos + 5] >> 5) & 0x07
                let frameLen: Int = fHigh | fMid | fLow

                guard frameLen > headerSize, pos + frameLen <= pes.count else {
                    break
                }

                if freqIdx < aacSampleRates.count {
                    audioObjectType = profile + 1
                    audioSampleRateIndex = freqIdx
                    audioSampleRate = aacSampleRates[freqIdx]
                    if chanCfg > 0 { audioChannels = chanCfg }
                }

                let rawStart = pos + headerSize
                let rawEnd = pos + frameLen
                let rawAAC = pes.subdata(in: rawStart..<rawEnd)
                let offset90k = (frameIndexInPES * 1024 * 90_000) / Int64(max(1, audioSampleRate))
                audioFrames.append(AudioAACFrame(pts90k: basePTS + offset90k, rawAAC: rawAAC))

                frameIndexInPES += 1
                pos += frameLen
            }
        }

        private static func readTimestamp90k(_ data: Data, at idx: Int) -> Int64 {
            let b0 = Int64(data[idx])
            let b1 = Int64(data[idx + 1])
            let b2 = Int64(data[idx + 2])
            let b3 = Int64(data[idx + 3])
            let b4 = Int64(data[idx + 4])
            let p0: Int64 = ((b0 >> 1) & 0x07) << 30
            let p1: Int64 = b1 << 22
            let p2: Int64 = ((b2 >> 1) & 0x7F) << 15
            let p3: Int64 = b3 << 7
            let p4: Int64 = (b4 >> 1) & 0x7F
            return p0 | p1 | p2 | p3 | p4
        }

        private static func appendLengthPrefixedNALU(_ nalu: Data, to out: inout Data) {
            var bigLen = UInt32(nalu.count).bigEndian
            withUnsafeBytes(of: &bigLen) { out.append(contentsOf: $0) }
            out.append(nalu)
        }

        private static func splitAnnexBNALUs(_ data: Data, from startOffset: Int) -> [Data] {
            var results: [Data] = []
            let end = data.count
            var nalStart: Int? = nil

            data.withUnsafeBytes { raw in
                guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return }
                var i = startOffset
                while i + 3 <= end {
                    if ptr[i] == 0 && ptr[i + 1] == 0 {
                        if ptr[i + 2] == 1 {
                            if let s = nalStart, s < i {
                                results.append(data.subdata(in: s..<i))
                            }
                            i += 3
                            nalStart = i
                            continue
                        } else if i + 4 <= end && ptr[i + 2] == 0 && ptr[i + 3] == 1 {
                            if let s = nalStart, s < i {
                                results.append(data.subdata(in: s..<i))
                            }
                            i += 4
                            nalStart = i
                            continue
                        }
                    }
                    i += 1
                }
                if let s = nalStart, s < end {
                    results.append(data.subdata(in: s..<end))
                }
            }
            return results
        }
    }
}
