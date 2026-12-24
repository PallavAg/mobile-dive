import AVFAudio
import Speech

/// CLIProxyAPI handles chat completions. Transcribe the existing microphone
/// stream on this phone, without a second account or a second audio session.
enum CPASpeech {
    static func transcriber() async throws -> SpeechTranscriber {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else {
            throw CocoaError(.featureUnsupported)
        }
        return SpeechTranscriber(locale: locale, preset: .transcription)
    }

    static func prepare() async throws {
        let module = try await transcriber()
        let request = try await AssetInventory.assetInstallationRequest(supporting: [module])
        try await request?.downloadAndInstall()
    }

    static func inputs(_ microphone: LiveVoice, module: SpeechTranscriber) async throws -> AsyncThrowingStream<AnalyzerInput, Error> {
        let converter = try await AnalyzerInputConverter.converter(compatibleWith: [module])
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: false)!
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(40)) { stream in
            microphone.send = { data in
                let frames = AVAudioFrameCount(data.count / 2)
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
                buffer.frameLength = frames
                data.copyBytes(to: UnsafeMutableRawBufferPointer(start: buffer.int16ChannelData![0], count: data.count))
                do {
                    for input in try converter.convert(buffer, at: nil) { stream.yield(input) }
                } catch { stream.finish(throwing: error) }
            }
            stream.onTermination = { [weak microphone] _ in microphone?.send = nil }
        }
    }
}
