import Foundation
import AVFoundation
import AudioToolbox

/// Captura desde una entrada física: la placa de audio (ej. Apollo Twin) o un micrófono.
final class InputSource {
    private let engine = AVAudioEngine()
    private(set) var sampleRate: Double = 48_000

    static func requestMicPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    /// Elige el dispositivo de entrada (nil = el predeterminado del sistema).
    func prepare(deviceUID: String?) throws -> Double {
        let input = engine.inputNode
        if let uid = deviceUID, var device = AudioSys.device(withUID: uid) {
            guard let unit = input.audioUnit else { throw CAError.message("No se pudo abrir la entrada de audio") }
            try check(AudioUnitSetProperty(unit,
                                           kAudioOutputUnitProperty_CurrentDevice,
                                           kAudioUnitScope_Global, 0,
                                           &device, UInt32(MemoryLayout<AudioDeviceID>.size)),
                      "No se pudo usar ese dispositivo de entrada")
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw CAError.message("La entrada elegida no tiene canales disponibles")
        }
        sampleRate = format.sampleRate
        return sampleRate
    }

    func start(into ring: RingBuffer) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let data = buffer.floatChannelData else { return }
            let frames = Int(buffer.frameLength)
            let channels = Int(buffer.format.channelCount)
            // Entradas 1-2 (o la 1 duplicada si es mono)
            ring.write(left: data[0], right: channels > 1 ? data[1] : data[0], frames: frames)
        }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}
