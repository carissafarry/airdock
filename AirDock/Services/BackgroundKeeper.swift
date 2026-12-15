import AVFoundation
import Foundation

/// Menjaga AirDock tetap hidup di background dengan memutar audio senyap (mode background "audio").
/// iPadOS tidak punya izin background untuk server; selama audio diputar, aplikasi tidak dibekukan.
/// Memakai `.mixWithOthers`, jadi musik / video aplikasi lain tetap bisa diputar.
@MainActor
final class BackgroundKeeper {
    private var player: AVAudioPlayer?
    private var observers: [NSObjectProtocol] = []
    /// Dipanggil kalau audio terhenti dan tidak bisa dilanjutkan (misalnya sistem menolak sesi audio).
    var onFailure: ((String) -> Void)?

    private(set) var isActive = false

    func start() {
        guard !isActive else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let player = try AVAudioPlayer(data: Self.silentWAV(seconds: 2))
            player.numberOfLoops = -1
            player.volume = 0.01
            player.prepareToPlay()
            guard player.play() else {
                onFailure?("Audio senyap tidak bisa diputar")
                return
            }
            self.player = player
            isActive = true
            observeSession()
        } catch {
            onFailure?("Mode background gagal: \(error.localizedDescription)")
        }
    }

    func stop() {
        guard isActive else { return }
        isActive = false
        player?.stop()
        player = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    /// Lanjutkan audio setelah disela (telepon, FaceTime, Siri, aplikasi lain yang mengambil alih audio).
    private func resume() {
        guard isActive, let player else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            if !player.isPlaying { player.play() }
        } catch {
            onFailure?("Mode background terhenti: \(error.localizedDescription)")
        }
    }

    private func observeSession() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            Task { @MainActor in self?.resume() }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isActive else { return }
                self.isActive = false
                self.player = nil
                self.start()
            }
        })
    }

    /// WAV PCM 16-bit mono berisi keheningan.
    static func silentWAV(seconds: Double, sampleRate: Int = 8000) -> Data {
        let samples = Int(Double(sampleRate) * seconds)
        let dataSize = samples * 2
        var d = Data()
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append(Data("RIFF".utf8)); u32(36 + dataSize); d.append(Data("WAVE".utf8))
        d.append(Data("fmt ".utf8)); u32(16); u16(1); u16(1); u32(sampleRate); u32(sampleRate * 2); u16(2); u16(16)
        d.append(Data("data".utf8)); u32(dataSize)
        d.append(Data(count: dataSize))
        return d
    }
}
