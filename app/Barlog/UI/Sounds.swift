import AVFoundation

/// Short app sounds (files in Sounds/, made for this app). The audio session is `.ambient`:
/// - the Ring/Silent switch mutes them on the phone speaker, but earphones still play them;
/// - they mix with music from other apps instead of stopping it.
/// Turned off with Settings → Sounds (stored on this device only).
@MainActor
enum Sounds {
    enum Cue: String, CaseIterable {
        case tick, saved, record, streak
        case restDone = "rest_done"
        case sessionStart = "session_start"
        case sessionFinish = "session_finish"
        case delete, undo
    }

    static let enabledKey = StoredNames.base + ".sounds"
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    private static var players: [Cue: AVAudioPlayer] = [:]
    private static var configured = false

    static func play(_ cue: Cue, after delay: Double = 0) {
        guard enabled else { return }
        if delay > 0 {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(delay))
                play(cue)
            }
            return
        }
        configure()
        guard let player = player(cue) else { return }
        player.currentTime = 0
        player.play()
    }

    private static func configure() {
        guard !configured else { return }
        configured = true
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    private static func player(_ cue: Cue) -> AVAudioPlayer? {
        if let player = players[cue] { return player }
        guard let url = Bundle.main.url(forResource: cue.rawValue, withExtension: "wav"),
              let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        player.volume = cue == .tick ? 0.5 : 0.8
        player.prepareToPlay()
        players[cue] = player
        return player
    }
}
