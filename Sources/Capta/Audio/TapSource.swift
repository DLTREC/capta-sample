import Foundation
import CoreAudio

/// Captura digital de lo que suena en la Mac (todo el sistema o una app),
/// usando los "process taps" de Core Audio (macOS 14.2+). No pasa por micrófono.
final class TapSource {
    enum Target: Equatable {
        case system
        case app(bundleID: String)
    }

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "capta.tap", qos: .userInteractive)
    private weak var ring: RingBuffer?

    private(set) var sampleRate: Double = 48_000
    private(set) var channels = 2
    private var interleaved = false
    private(set) var info = ""

    /// Crea el tap y el dispositivo agregado. Devuelve la frecuencia de muestreo real.
    /// `direct`: sin mezcla estéreo de macOS. Con placas de muchos canales (Apollo) la mezcla
    /// promedia todos los canales y baja el nivel ~14 dB; en directo tomamos los canales 1-2.
    func prepare(_ target: Target, direct: Bool = true) throws -> Double {
        do {
            return try makeTap(target, direct: direct)
        } catch {
            guard direct else { throw error }
            stop()
            return try makeTap(target, direct: false)   // si el modo directo falla, mezcla estéreo
        }
    }

    private func makeTap(_ target: Target, direct: Bool) throws -> Double {
        let outputDevice = AudioSys.defaultOutputDevice
        let outputUID = AudioSys.deviceUID(outputDevice) ?? ""
        let description: CATapDescription
        switch target {
        case .system:
            let exclude = AudioSys.ownProcessObject.map { [$0] } ?? []
            description = CATapDescription(stereoGlobalTapButExcludeProcesses: exclude)
            if direct {
                description.isMixdown = false
                description.isMono = false
                description.deviceUID = outputUID
                description.stream = 0
            }
        case .app(let bundleID):
            let processes = AudioSys.processObjects(matching: bundleID)
            guard !processes.isEmpty else {
                throw CAError.message("\(AudioSys.appName(for: bundleID)) todavía no está sonando. Abrila, dale play y probá de nuevo.")
            }
            description = CATapDescription(stereoMixdownOfProcesses: processes)
        }
        description.uuid = UUID()
        description.name = "Capta"
        description.isPrivate = true
        description.muteBehavior = .unmuted

        try check(AudioHardwareCreateProcessTap(description, &tapID),
                  "No se pudo crear la captura. Revisá el permiso de grabación de audio en Ajustes del Sistema")

        var addr = AudioSys.address(kAudioTapPropertyFormat)
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioObjectGetPropertyData(tapID, &addr, 0, nil, &size, &asbd), "No se pudo leer el formato del audio")
        sampleRate = asbd.mSampleRate > 0 ? asbd.mSampleRate : 48_000
        channels = max(1, Int(asbd.mChannelsPerFrame))
        interleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
        info = "\(AudioSys.deviceName(outputDevice)) · \(channels) canales · \(Int(sampleRate)) Hz · "
            + (direct ? "directo (canales 1-2)" : "mezcla estéreo de macOS")

        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Capta",
            kAudioAggregateDeviceUIDKey: "capta-" + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString
            ]]
        ]
        try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregateID),
                  "No se pudo crear el dispositivo de captura")
        return sampleRate
    }

    func start(into ring: RingBuffer) throws {
        self.ring = ring
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { [weak self] _, input, _, _, _ in
            self?.handle(input)
        }, "No se pudo arrancar la captura")
        try check(AudioDeviceStart(aggregateID, procID), "No se pudo arrancar la captura")
    }

    /// El tap va al final de la lista de buffers (antes pueden venir entradas del dispositivo de salida,
    /// por ejemplo las de una Apollo). Por eso leemos los últimos buffers.
    private func handle(_ input: UnsafePointer<AudioBufferList>) {
        guard let ring else { return }
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard abl.count > 0 else { return }

        if interleaved || channels == 1 {
            let buf = abl[abl.count - 1]
            guard let data = buf.mData else { return }
            let ch = max(1, Int(buf.mNumberChannels))
            let frames = Int(buf.mDataByteSize) / (MemoryLayout<Float>.size * ch)
            ring.writeInterleaved(data.assumingMemoryBound(to: Float.self), frames: frames, channels: ch)
        } else {
            // Los buffers del tap son los últimos `channels`; usamos los dos primeros de esos (L/R)
            let first = max(0, abl.count - channels)
            let l = abl[first]
            let r = abl[min(abl.count - 1, first + 1)]
            guard let ld = l.mData, let rd = r.mData else { return }
            let frames = Int(l.mDataByteSize) / MemoryLayout<Float>.size
            ring.write(left: ld.assumingMemoryBound(to: Float.self),
                       right: rd.assumingMemoryBound(to: Float.self),
                       frames: frames)
        }
    }

    func stop() {
        if aggregateID != AudioObjectID(kAudioObjectUnknown) {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyProcessTap(tapID)
        }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    deinit { stop() }
}
