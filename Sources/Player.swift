import AVFoundation
import Foundation
import MediaPlayer

enum RepeatMode: Int {
    case off, all, one
}

/// Plays audio through AVAudioEngine so speed and pitch can change separately.
/// Everything here runs on the main thread. Audio callbacks hop to it first.
final class Player: ObservableObject {
    @Published private(set) var current: Track?
    @Published private(set) var isPlaying = false
    @Published private(set) var position: Double = 0
    @Published private(set) var loopA: Double?
    @Published private(set) var loopB: Double?
    @Published private(set) var shuffle = false
    @Published private(set) var repeatMode: RepeatMode = .off
    @Published var errorMessage: String?

    /// 0.5 to 2.0
    @Published var speed: Double {
        didSet {
            timePitch.rate = Float(speed)
            UserDefaults.standard.set(speed, forKey: "speed")
            updateNowPlaying()
        }
    }

    /// Semitones, -12 to 12
    @Published var pitch: Double {
        didSet {
            timePitch.pitch = Float(pitch * 100)
            UserDefaults.standard.set(pitch, forKey: "pitch")
        }
    }

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private var file: AVAudioFile?
    private var connectedFormat: AVAudioFormat?

    private var originalQueue: [Track] = []
    private var queue: [Track] = []
    private var index = 0

    /// Where the scheduled audio began, in seconds.
    private var startTime: Double = 0
    /// Goes up whenever audio is rescheduled, so old callbacks are ignored.
    private var generation = 0
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    private static let shortestLoop = 0.2

    init() {
        let defaults = UserDefaults.standard
        speed = defaults.object(forKey: "speed") as? Double ?? 1
        pitch = defaults.object(forKey: "pitch") as? Double ?? 0
        timePitch.rate = Float(speed)
        timePitch.pitch = Float(pitch * 100)
        engine.attach(node)
        engine.attach(timePitch)
        setUpRemoteCommands()
        observeAudioSession()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    var duration: Double {
        guard let file else { return 0 }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    private var loop: (a: Double, b: Double)? {
        guard let loopA, let loopB, loopB - loopA >= Self.shortestLoop else { return nil }
        return (loopA, loopB)
    }

    // MARK: Queue

    func play(_ tracks: [Track], startingAt track: Track) {
        originalQueue = tracks
        queue = tracks
        index = queue.firstIndex(of: track) ?? 0
        if shuffle { shuffleQueue() }
        openCurrent(andPlay: true)
    }

    func playShuffled(_ tracks: [Track]) {
        guard let first = tracks.randomElement() else { return }
        shuffle = true
        play(tracks, startingAt: first)
    }

    func toggleShuffle() {
        shuffle.toggle()
        guard let current else { return }
        if shuffle {
            shuffleQueue()
        } else {
            queue = originalQueue
            index = queue.firstIndex(of: current) ?? 0
        }
    }

    func cycleRepeat() {
        repeatMode = RepeatMode(rawValue: (repeatMode.rawValue + 1) % 3) ?? .off
    }

    /// Keeps the current track first and shuffles the rest.
    private func shuffleQueue() {
        guard queue.indices.contains(index) else { return }
        let first = queue.remove(at: index)
        queue = [first] + queue.shuffled()
        index = 0
    }

    func next() {
        guard !queue.isEmpty else { return }
        index = (index + 1) % queue.count
        openCurrent(andPlay: true)
    }

    func previous() {
        guard !queue.isEmpty else { return }
        if position > 3 {
            seek(to: 0)
        } else {
            index = (index - 1 + queue.count) % queue.count
            openCurrent(andPlay: true)
        }
    }

    /// Call when tracks are deleted from the library.
    func forget(_ ids: Set<UUID>) {
        let playingIsGone = current.map { ids.contains($0.id) } ?? false
        originalQueue.removeAll { ids.contains($0.id) }
        queue.removeAll { ids.contains($0.id) }
        if playingIsGone {
            stopAudio()
            current = nil
            file = nil
            position = 0
            index = 0
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        } else if let current {
            index = queue.firstIndex(of: current) ?? 0
        }
    }

    private func trackEnded() {
        if repeatMode == .one {
            start(at: 0)
        } else if index + 1 < queue.count || repeatMode == .all {
            next()
        } else {
            stopAudio()
            position = 0
            updateNowPlaying()
        }
    }

    private func openCurrent(andPlay shouldPlay: Bool) {
        guard queue.indices.contains(index) else { return }
        let track = queue[index]
        stopNode()
        loopA = nil
        loopB = nil
        position = 0
        current = track
        do {
            let opened = try AVAudioFile(forReading: track.url)
            file = opened
            let format = opened.processingFormat
            if format != connectedFormat {
                engine.stop()
                engine.disconnectNodeOutput(node)
                engine.disconnectNodeOutput(timePitch)
                engine.connect(node, to: timePitch, format: format)
                engine.connect(timePitch, to: engine.mainMixerNode, format: format)
                connectedFormat = format
            }
            if shouldPlay { start(at: 0) }
        } catch {
            file = nil
            stopAudio()
            errorMessage = "\(track.title) couldn't be opened."
        }
    }

    // MARK: Transport

    func togglePlay() {
        isPlaying ? pause() : resume()
    }

    func resume() {
        guard file != nil, !isPlaying else { return }
        start(at: position)
    }

    func pause() {
        guard isPlaying else { return }
        position = livePosition()
        stopAudio()
        updateNowPlaying()
    }

    func seek(to seconds: Double) {
        guard file != nil else { return }
        let target = min(max(seconds, 0), duration)
        if isPlaying {
            start(at: target)
        } else {
            position = target
            updateNowPlaying()
        }
    }

    // MARK: A/B loop

    func setA() {
        let now = livePosition()
        loopA = now
        if let b = loopB, b - now < Self.shortestLoop { loopB = nil }
        rescheduleIfPlaying(at: now)
    }

    func setB() {
        let now = livePosition()
        let a = loopA ?? 0
        guard now - a >= Self.shortestLoop else { return }
        loopA = a
        loopB = now
        rescheduleIfPlaying(at: a)
    }

    func clearLoop() {
        let now = livePosition()
        loopA = nil
        loopB = nil
        rescheduleIfPlaying(at: now)
    }

    private func rescheduleIfPlaying(at time: Double) {
        if isPlaying { start(at: time) }
    }

    // MARK: Engine

    private func stopNode() {
        generation += 1
        node.stop()
    }

    private func stopAudio() {
        stopNode()
        engine.pause()
        timer?.invalidate()
        timer = nil
        isPlaying = false
    }

    private func start(at time: Double) {
        guard let file else { return }
        stopNode()

        var begin = time
        if let loop {
            if begin >= loop.b { begin = loop.a }
        } else if begin >= duration - 0.05 {
            begin = 0
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
        } catch {
            stopAudio()
            errorMessage = "Audio couldn't start: \(error.localizedDescription)"
            return
        }

        startTime = begin
        position = begin
        let token = generation
        if let loop {
            schedule(file, from: begin, to: loop.b) { [weak self] in
                self?.loopPlayed(loop, token: token)
            }
            // Keep several repeats queued so the loop has no gap.
            for _ in 0..<4 { queueRepeat(of: loop, token: token) }
        } else {
            schedule(file, from: begin, to: duration) { [weak self] in
                guard let self, token == self.generation else { return }
                self.trackEnded()
            }
        }
        node.play()
        isPlaying = true
        startTimer()
        updateNowPlaying()
    }

    private func loopPlayed(_ loop: (a: Double, b: Double), token: Int) {
        guard token == generation else { return }
        queueRepeat(of: loop, token: token)
        position = livePosition()
        updateNowPlaying()
    }

    private func queueRepeat(of loop: (a: Double, b: Double), token: Int) {
        guard let file else { return }
        schedule(file, from: loop.a, to: loop.b) { [weak self] in
            self?.loopPlayed(loop, token: token)
        }
    }

    private func schedule(_ file: AVAudioFile, from: Double, to: Double, done: @escaping () -> Void) {
        let rate = file.processingFormat.sampleRate
        let first = AVAudioFramePosition(from * rate)
        let last = min(AVAudioFramePosition(to * rate), file.length)
        let count = AVAudioFrameCount(max(last - first, 1))
        node.scheduleSegment(
            file,
            startingFrame: first,
            frameCount: count,
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { _ in
            DispatchQueue.main.async { done() }
        }
    }

    /// The position right now, allowing for loops that have wrapped around.
    private func livePosition() -> Double {
        guard isPlaying,
              let rendered = node.lastRenderTime,
              let played = node.playerTime(forNodeTime: rendered) else { return position }
        let elapsed = max(Double(played.sampleTime) / played.sampleRate, 0)
        let time = startTime + elapsed
        if let loop, time >= loop.b {
            return loop.a + (time - loop.b).truncatingRemainder(dividingBy: loop.b - loop.a)
        }
        return min(time, duration)
    }

    private func startTimer() {
        guard timer == nil else { return }
        let ticker = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self, self.isPlaying else { return }
            self.position = self.livePosition()
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
    }

    // MARK: Lock Screen and headphones

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in self?.onMain { $0.resume() } ?? .commandFailed }
        center.pauseCommand.addTarget { [weak self] _ in self?.onMain { $0.pause() } ?? .commandFailed }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.onMain { $0.togglePlay() } ?? .commandFailed
        }
        center.nextTrackCommand.addTarget { [weak self] _ in self?.onMain { $0.next() } ?? .commandFailed }
        center.previousTrackCommand.addTarget { [weak self] _ in
            self?.onMain { $0.previous() } ?? .commandFailed
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = event.positionTime
            return self?.onMain { $0.seek(to: time) } ?? .commandFailed
        }
    }

    private func onMain(_ action: @escaping (Player) -> Void) -> MPRemoteCommandHandlerStatus {
        if Thread.isMainThread {
            action(self)
        } else {
            DispatchQueue.main.async { action(self) }
        }
        return .success
    }

    private func updateNowPlaying() {
        guard let current else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: current.title,
            MPMediaItemPropertyArtist: current.artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: livePosition(),
            MPNowPlayingInfoPropertyDefaultPlaybackRate: speed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? speed : 0
        ]
    }

    // MARK: Calls, unplugged headphones, output changes

    private func observeAudioSession() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            self?.handleInterruption(note)
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            if AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable {
                self?.pause()
            }
        })
        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            // The engine stops itself when the output changes, so start it again.
            guard let self, self.isPlaying, !self.engine.isRunning else { return }
            self.start(at: self.position)
        })
    }

    private var resumeAfterInterruption = false

    private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            resumeAfterInterruption = isPlaying
            pause()
        case .ended:
            let rawOptions = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            if resumeAfterInterruption && options.contains(.shouldResume) { resume() }
            resumeAfterInterruption = false
        @unknown default:
            break
        }
    }
}
