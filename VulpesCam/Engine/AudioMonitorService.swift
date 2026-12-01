import AVFoundation
import Foundation

struct AudioInputSource: Identifiable, Equatable, Sendable {
    let uid: String
    let name: String
    let portType: AVAudioSession.Port

    var id: String { uid }
}

/// Real-time stereo PPM/VU audio meter (-40dB to 0dB), input source selector, and gain controller.
@MainActor
final class AudioMonitorService: ObservableObject {
    @Published private(set) var leftDB: Float = -40.0
    @Published private(set) var rightDB: Float = -40.0
    @Published private(set) var leftPeakDB: Float = -40.0
    @Published private(set) var rightPeakDB: Float = -40.0
    @Published private(set) var availableInputs: [AudioInputSource] = []
    @Published var selectedInputUID: String?
    @Published var inputGain: Float = 0.75
    @Published private(set) var isGainSupported: Bool = false

    private nonisolated let meterLock = NSLock()
    private nonisolated(unsafe) var lastPublishTime: CFAbsoluteTime = 0

    func refreshAudioInputs() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
        } catch {
            // Audio session may be unavailable in headless Simulator
        }

        let inputs = (session.availableInputs ?? []).map {
            AudioInputSource(uid: $0.uid, name: $0.portName, portType: $0.portType)
        }
        availableInputs = inputs
        if selectedInputUID == nil {
            selectedInputUID = session.currentRoute.inputs.first?.uid ?? inputs.first?.uid
        }
        isGainSupported = session.isInputGainSettable
        if session.isInputGainSettable {
            inputGain = session.inputGain
        }
    }

    func selectInput(uid: String) {
        selectedInputUID = uid
        let session = AVAudioSession.sharedInstance()
        guard let port = session.availableInputs?.first(where: { $0.uid == uid }) else { return }
        do {
            try session.setPreferredInput(port)
            isGainSupported = session.isInputGainSettable
        } catch {
            // Ignore transient route error
        }
    }

    func setInputGain(_ gain: Float) {
        let clamped = min(max(gain, 0.0), 1.0)
        inputGain = clamped
        let session = AVAudioSession.sharedInstance()
        if session.isInputGainSettable {
            try? session.setInputGain(clamped)
        }
    }

    /// Computes stereo RMS dBFS (-40dB..0dB) from a live `AVCaptureAudioDataOutput` sample buffer.
    nonisolated func processAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        let now = CFAbsoluteTimeGetCurrent()
        meterLock.lock()
        let shouldPublish = (now - lastPublishTime) >= (1.0 / 18.0)
        if shouldPublish {
            lastPublishTime = now
        }
        meterLock.unlock()

        guard shouldPublish else { return }
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }

        var length = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let status = CMBlockBufferGetDataPointer(
            blockBuffer,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &length,
            dataPointerOut: &dataPointer
        )
        guard status == kCMBlockBufferNoErr, let dataPointer, length >= 2 else { return }

        let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer)
        let asbd = formatDesc.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
        let channels = Int(asbd?.mChannelsPerFrame ?? 1)
        let isFloat = (asbd?.mFormatFlags ?? 0) & kAudioFormatFlagIsFloat != 0

        let (lDB, rDB): (Float, Float)
        if isFloat {
            let sampleCount = length / MemoryLayout<Float>.size
            let samples = UnsafeRawPointer(dataPointer).bindMemory(to: Float.self, capacity: sampleCount)
            (lDB, rDB) = Self.computeFloatDB(samples: samples, count: sampleCount, channels: max(channels, 1))
        } else {
            let sampleCount = length / MemoryLayout<Int16>.size
            let samples = UnsafeRawPointer(dataPointer).bindMemory(to: Int16.self, capacity: sampleCount)
            (lDB, rDB) = Self.computeInt16DB(samples: samples, count: sampleCount, channels: max(channels, 1))
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.leftDB = lDB
            self.rightDB = rDB
            self.leftPeakDB = max(lDB, self.leftPeakDB - 0.6)
            self.rightPeakDB = max(rDB, self.rightPeakDB - 0.6)
        }
    }

    private nonisolated static func computeInt16DB(
        samples: UnsafePointer<Int16>,
        count: Int,
        channels: Int
    ) -> (Float, Float) {
        var sumL: Double = 0
        var sumR: Double = 0
        let step = max(channels, 1)
        var frames = 0
        var idx = 0
        while idx < count {
            let l = Double(samples[idx]) / 32768.0
            sumL += l * l
            if channels > 1, idx + 1 < count {
                let r = Double(samples[idx + 1]) / 32768.0
                sumR += r * r
            } else {
                sumR += l * l
            }
            frames += 1
            idx += step
        }
        guard frames > 0 else { return (-40.0, -40.0) }
        let rmsL = sqrt(sumL / Double(frames))
        let rmsR = sqrt(sumR / Double(frames))
        return (rmsToDB(rmsL), rmsToDB(rmsR))
    }

    private nonisolated static func computeFloatDB(
        samples: UnsafePointer<Float>,
        count: Int,
        channels: Int
    ) -> (Float, Float) {
        var sumL: Double = 0
        var sumR: Double = 0
        let step = max(channels, 1)
        var frames = 0
        var idx = 0
        while idx < count {
            let l = Double(samples[idx])
            sumL += l * l
            if channels > 1, idx + 1 < count {
                let r = Double(samples[idx + 1])
                sumR += r * r
            } else {
                sumR += l * l
            }
            frames += 1
            idx += step
        }
        guard frames > 0 else { return (-40.0, -40.0) }
        let rmsL = sqrt(sumL / Double(frames))
        let rmsR = sqrt(sumR / Double(frames))
        return (rmsToDB(rmsL), rmsToDB(rmsR))
    }

    private nonisolated static func rmsToDB(_ rms: Double) -> Float {
        guard rms > 0.00001 else { return -40.0 }
        let db = Float(20.0 * log10(rms))
        return min(max(db, -40.0), 0.0)
    }
}
