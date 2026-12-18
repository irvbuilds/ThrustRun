import AVFoundation
import Foundation
import Synchronization
import ThrustRunCore

/// Lock-free bridge between the main thread and the audio render thread.
/// The main thread stores mix targets and pushes one-shots; the render thread reads them.
/// Nothing here allocates or locks after initialization.
nonisolated final class AudioBridge: @unchecked Sendable {
    private let enginePitch = Atomic<UInt32>(Float(1).bitPattern)
    private let engineGain = Atomic<UInt32>(0)
    private let thrusterGain = Atomic<UInt32>(0)
    private let musicGain = Atomic<UInt32>(0)
    private let musicCutoff = Atomic<UInt32>(Float(3_000).bitPattern)
    private let dangerGain = Atomic<UInt32>(0)
    private let dangerRate = Atomic<UInt32>(Float(1).bitPattern)
    private let outputGain = Atomic<UInt32>(0)
    private let sfxOutput = Atomic<UInt32>(0)
    private let sfxLevel = Atomic<UInt32>(Float(1).bitPattern)
    private let musicLevel = Atomic<UInt32>(Float(1).bitPattern)
    private let tempo = Atomic<UInt32>(Float(116).bitPattern)
    private let mood = Atomic<UInt32>(0)

    // Single-producer (main), single-consumer (render) ring of packed one-shots.
    private static let queueCapacity = 64
    private let queue: UnsafeMutablePointer<Atomic<UInt32>>
    private let head = Atomic<UInt32>(0) // written by consumer
    private let tail = Atomic<UInt32>(0) // written by producer

    private var synth: ProceduralSynth

    init(sampleRate: Double) {
        synth = ProceduralSynth(sampleRate: sampleRate)
        queue = .allocate(capacity: Self.queueCapacity)
        for i in 0..<Self.queueCapacity { (queue + i).initialize(to: Atomic<UInt32>(0)) }
    }

    deinit {
        queue.deinitialize(count: Self.queueCapacity)
        queue.deallocate()
    }

    // MARK: Main thread

    func publish(_ mix: AudioMixState) {
        enginePitch.store(Float(mix.enginePitchRatio.isFinite ? mix.enginePitchRatio : 0).bitPattern, ordering: .relaxed)
        engineGain.store(Float(mix.engineGain.isFinite ? mix.engineGain : 0).bitPattern, ordering: .relaxed)
        thrusterGain.store(Float(mix.thrusterGain.isFinite ? mix.thrusterGain : 0).bitPattern, ordering: .relaxed)
        musicGain.store(Float(mix.musicGain.isFinite ? mix.musicGain : 0).bitPattern, ordering: .relaxed)
        musicCutoff.store(Float(mix.musicFilterCutoff.isFinite ? mix.musicFilterCutoff : 0).bitPattern, ordering: .relaxed)
        dangerGain.store(Float(mix.dangerPulseGain.isFinite ? mix.dangerPulseGain : 0).bitPattern, ordering: .relaxed)
        dangerRate.store(Float(max(mix.dangerPulseRateHz, 0.3).isFinite ? max(mix.dangerPulseRateHz, 0.3) : 0).bitPattern, ordering: .relaxed)
        outputGain.store(Float(mix.outputGain.isFinite ? mix.outputGain : 0).bitPattern, ordering: .relaxed)
        sfxOutput.store(Float(mix.sfxOutputGain.isFinite ? mix.sfxOutputGain : 0).bitPattern, ordering: .relaxed)
        sfxLevel.store(Float(mix.soundEffectsEnabled ? 1 : 0).bitPattern, ordering: .relaxed)
        musicLevel.store(Float(mix.musicEnabled ? 1 : 0).bitPattern, ordering: .relaxed)
        tempo.store(Float(mix.musicTempoBPM.isFinite ? mix.musicTempoBPM : 0).bitPattern, ordering: .relaxed)
        mood.store(mix.musicScaleMood == .warm ? 0 : 1, ordering: .relaxed)
        if mix.soundEffectsEnabled {
            for sfx in mix.sfxTriggers { push(sfx) }
        }
    }

    private func push(_ sfx: AudioSFX) {
        let t = tail.load(ordering: .relaxed)
        let h = head.load(ordering: .acquiring)
        guard t &- h < UInt32(Self.queueCapacity) else { return } // full: drop
        queue[Int(t % UInt32(Self.queueCapacity))].store(Self.pack(sfx), ordering: .relaxed)
        tail.store(t &+ 1, ordering: .releasing)
    }

    static func pack(_ sfx: AudioSFX) -> UInt32 {
        switch sfx {
        case .laneDash(let direction, let airborne):
            return 1 | (direction < 0 ? 0x100 : 0x200) | (airborne ? 0x400 : 0)
        case .jump: return 2
        case .landed: return 3
        case .ringCollected(let streak): return 4 | (UInt32(min(max(streak, 0), 255)) << 8)
        case .crash: return 5
        case .milestone: return 6
        case .runStarted: return 7
        case .gameOver: return 8
        }
    }

    static func unpack(_ code: UInt32) -> AudioSFX? {
        switch code & 0xFF {
        case 1: return .laneDash(direction: code & 0x100 != 0 ? -1 : 1, airborne: code & 0x400 != 0)
        case 2: return .jump
        case 3: return .landed
        case 4: return .ringCollected(streak: Int((code >> 8) & 0xFF))
        case 5: return .crash
        case 6: return .milestone
        case 7: return .runStarted
        case 8: return .gameOver
        default: return nil
        }
    }

    // MARK: Render thread

    func render(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        var mix = AudioMixState()
        mix.enginePitchRatio = Double(Float(bitPattern: enginePitch.load(ordering: .relaxed)))
        mix.engineGain = Double(Float(bitPattern: engineGain.load(ordering: .relaxed)))
        mix.thrusterGain = Double(Float(bitPattern: thrusterGain.load(ordering: .relaxed)))
        mix.musicGain = Double(Float(bitPattern: musicGain.load(ordering: .relaxed)))
        mix.musicFilterCutoff = Double(Float(bitPattern: musicCutoff.load(ordering: .relaxed)))
        mix.dangerPulseGain = Double(Float(bitPattern: dangerGain.load(ordering: .relaxed)))
        mix.dangerPulseRateHz = Double(Float(bitPattern: dangerRate.load(ordering: .relaxed)))
        mix.outputGain = Double(Float(bitPattern: outputGain.load(ordering: .relaxed)))
        mix.sfxOutputGain = Double(Float(bitPattern: sfxOutput.load(ordering: .relaxed)))
        mix.soundEffectsEnabled = Double(Float(bitPattern: sfxLevel.load(ordering: .relaxed))) > 0.5
        mix.musicEnabled = Double(Float(bitPattern: musicLevel.load(ordering: .relaxed))) > 0.5
        mix.musicTempoBPM = Double(Float(bitPattern: tempo.load(ordering: .relaxed)))
        mix.musicScaleMood = mood.load(ordering: .relaxed) == 0 ? .warm : .moody
        synth.setTargets(mix)

        var h = head.load(ordering: .relaxed)
        let t = tail.load(ordering: .acquiring)
        while h != t {
            let code = queue[Int(h % UInt32(Self.queueCapacity))].load(ordering: .relaxed)
            if let sfx = Self.unpack(code) { synth.trigger(sfx) }
            h &+= 1
        }
        head.store(h, ordering: .releasing)

        synth.render(frames: frames, left: left, right: right)
    }
}

/// Owns the `AVAudioEngine` and a single procedural source node.
final class GameAudio {
    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private let bridge: AudioBridge
    private(set) var isAvailable = false
    private var interrupted = false
    private var observers: [NSObjectProtocol] = []
    /// Called on the main actor when audio is interrupted (phone call, Siri), so the game can pause.
    var onInterruptionBegan: (() -> Void)?

    init() {
        bridge = AudioBridge(sampleRate: 48_000)
    }

    /// Configures the session and starts the engine. Any failure (for example no audio hardware)
    /// leaves audio silently disabled; the game keeps running.
    func start() {
        guard sourceNode == nil else { resumeEngineIfNeeded(); return }
        #if os(iOS)
        do {
            let session = AVAudioSession.sharedInstance()
            // Ambient: silenced by the ring/silent switch and mixed with other apps' audio.
            try session.setCategory(.ambient, mode: .default)
            try session.setActive(true)
        } catch {
            return
        }
        #endif
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2) else { return }
        let node = Self.makeSourceNode(format: format, bridge: bridge)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        sourceNode = node
        do {
            try engine.start()
            isAvailable = true
        } catch {
            isAvailable = false
            return
        }
        installObservers()
    }

    func publish(_ mix: AudioMixState) {
        bridge.publish(mix)
    }

    /// Builds the source node outside the main actor. The app target defaults to MainActor isolation,
    /// which would make the render block assert it is on the main thread and trap on the audio thread.
    private nonisolated static func makeSourceNode(format: AVAudioFormat, bridge: AudioBridge) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let frames = Int(frameCount)
            guard buffers.count >= 1, let first = buffers[0].mData else { return noErr }
            let left = first.assumingMemoryBound(to: Float.self)
            if buffers.count >= 2, let second = buffers[1].mData {
                bridge.render(frames: frames, left: left, right: second.assumingMemoryBound(to: Float.self))
            } else {
                bridge.render(frames: frames, left: left, right: left)
            }
            return noErr
        }
    }

    /// Stops rendering when the app leaves the foreground.
    func suspend() {
        guard isAvailable else { return }
        engine.pause()
    }

    func resumeEngineIfNeeded() {
        guard sourceNode != nil, !interrupted, !engine.isRunning else { return }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        if (try? engine.start()) != nil { isAvailable = true }
    }

    private func installObservers() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        #if os(iOS)
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            MainActor.assumeIsolated { self?.handleInterruption(raw: raw) }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.resumeEngineIfNeeded() }
        })
        #endif
        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.resumeEngineIfNeeded() }
        })
    }

    #if os(iOS)
    private func handleInterruption(raw: UInt?) {
        guard let raw, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            interrupted = true
            engine.pause()
            onInterruptionBegan?()
        case .ended:
            interrupted = false
            resumeEngineIfNeeded()
        @unknown default:
            break
        }
    }
    #endif
}

/// Persisted Sound Effects / Music toggles. Both default to on.
@Observable
final class AudioSettingsStore {
    static let soundEffectsKey = "audio.soundEffectsEnabled"
    static let musicKey = "audio.musicEnabled"

    var soundEffectsEnabled: Bool {
        didSet { defaults.set(soundEffectsEnabled, forKey: Self.soundEffectsKey) }
    }
    var musicEnabled: Bool {
        didSet { defaults.set(musicEnabled, forKey: Self.musicKey) }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        soundEffectsEnabled = defaults.object(forKey: Self.soundEffectsKey) as? Bool ?? true
        musicEnabled = defaults.object(forKey: Self.musicKey) as? Bool ?? true
    }

    var settings: AudioSettings {
        AudioSettings(soundEffectsEnabled: soundEffectsEnabled, musicEnabled: musicEnabled)
    }
}
