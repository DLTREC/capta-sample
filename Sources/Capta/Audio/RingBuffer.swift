import Foundation
import os

/// Buffer circular estéreo (intercalado L,R) que guarda siempre los últimos N segundos.
/// Se escribe desde el hilo de audio y se lee desde la app.
final class RingBuffer: @unchecked Sendable {
    let sampleRate: Double
    let seconds: Double
    private var data: [Float]
    private var writeIndex = 0      // en frames
    private var filled = 0          // frames válidos
    private let capacity: Int       // en frames
    private let lock = OSAllocatedUnfairLock()

    // Grabación hacia adelante (Rec)
    private var recording = false
    private var recorded: [Float] = []

    init(sampleRate: Double, seconds: Double) {
        self.sampleRate = sampleRate
        self.seconds = seconds
        self.capacity = max(1, Int(sampleRate * seconds))
        self.data = [Float](repeating: 0, count: capacity * 2)
    }

    /// Escribe frames estéreo. `left` y `right` pueden apuntar al mismo buffer (mono).
    func write(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int) {
        lock.lock()
        defer { lock.unlock() }
        data.withUnsafeMutableBufferPointer { buf in
            for i in 0..<frames {
                let idx = writeIndex * 2
                buf[idx] = left[i]
                buf[idx + 1] = right[i]
                writeIndex += 1
                if writeIndex == capacity { writeIndex = 0 }
            }
        }
        filled = min(capacity, filled + frames)
        if recording {
            recorded.reserveCapacity(recorded.count + frames * 2)
            for i in 0..<frames {
                recorded.append(left[i])
                recorded.append(right[i])
            }
        }
    }

    /// Escribe frames estéreo ya intercalados.
    func writeInterleaved(_ ptr: UnsafePointer<Float>, frames: Int, channels: Int) {
        if channels == 2 {
            var l = [Float](repeating: 0, count: frames)
            var r = [Float](repeating: 0, count: frames)
            for i in 0..<frames { l[i] = ptr[i * 2]; r[i] = ptr[i * 2 + 1] }
            l.withUnsafeBufferPointer { lp in r.withUnsafeBufferPointer { rp in
                write(left: lp.baseAddress!, right: rp.baseAddress!, frames: frames)
            }}
        } else if channels > 2 {
            // Multicanal: canales 1-2 (L/R)
            var l = [Float](repeating: 0, count: frames)
            var r = [Float](repeating: 0, count: frames)
            for i in 0..<frames { l[i] = ptr[i * channels]; r[i] = ptr[i * channels + 1] }
            l.withUnsafeBufferPointer { lp in r.withUnsafeBufferPointer { rp in
                write(left: lp.baseAddress!, right: rp.baseAddress!, frames: frames)
            }}
        } else {
            var l = [Float](repeating: 0, count: frames)
            for i in 0..<frames { l[i] = ptr[i * channels] }
            l.withUnsafeBufferPointer { lp in
                write(left: lp.baseAddress!, right: lp.baseAddress!, frames: frames)
            }
        }
    }

    /// Copia los últimos `seconds` segundos (o lo que haya) como intercalado estéreo.
    func snapshot(lastSeconds: Double? = nil) -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        let want = min(filled, Int(sampleRate * (lastSeconds ?? seconds)))
        var out = [Float](repeating: 0, count: want * 2)
        var start = writeIndex - want
        if start < 0 { start += capacity }
        for i in 0..<want {
            let src = ((start + i) % capacity) * 2
            out[i * 2] = data[src]
            out[i * 2 + 1] = data[src + 1]
        }
        return out
    }

    var secondsFilled: Double {
        lock.lock(); defer { lock.unlock() }
        return Double(filled) / sampleRate
    }

    func startRecording() {
        lock.lock(); recorded = []; recording = true; lock.unlock()
    }

    func stopRecording() -> [Float] {
        lock.lock(); defer { lock.unlock() }
        recording = false
        let out = recorded
        recorded = []
        return out
    }

    var isRecording: Bool {
        lock.lock(); defer { lock.unlock() }
        return recording
    }
}
