import AVFoundation
import FlutterMacOS

/// Plays one saved recording at a time.
@MainActor
final class Player: NSObject, AVAudioPlayerDelegate {
    private let channel: FlutterMethodChannel
    private var audio: AVAudioPlayer?
    /// Grows with every load, so that a slow one cannot replace a newer one.
    private var request = 0

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "offhand/player", binaryMessenger: messenger)
        super.init()
        channel.setMethodCallHandler { [weak self] call, result in
            MainActor.assumeIsolated { self?.handle(call, result) }
        }
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        switch call.method {
        case "load": load(call.arguments as? String ?? "", result)
        case "play": result(audio?.play() ?? false)
        case "pause": audio?.pause(); result(nil)
        case "stop": stop(); result(nil)
        case "seek": seek(call.arguments as? Double ?? 0); result(nil)
        case "rate": audio?.rate = Float(call.arguments as? Double ?? 1); result(nil)
        case "position": result(audio?.currentTime ?? 0)
        default: result(FlutterMethodNotImplemented)
        }
    }

    /// Sent to its very end, a player starts over instead of finishing.
    private func seek(_ seconds: Double) {
        guard let audio else { return }
        audio.currentTime = min(seconds, max(0, audio.duration - 0.05))
    }

    private func stop() {
        request += 1
        audio?.stop()
        audio = nil
    }

    /// Answers with the length in seconds, or nothing if the recording is gone.
    private func load(_ id: String, _ result: @escaping FlutterResult) {
        stop()
        let current = request
        Task {
            let data = await Task.detached { Self.recording(id) }.value
            guard current == request else { return result(nil) }
            do {
                guard let data else { return result(nil) }
                let next = try AVAudioPlayer(data: data)
                next.enableRate = true
                next.delegate = self
                next.prepareToPlay()
                audio = next
                result(next.duration)
            } catch {
                result(FlutterError(code: "audio", message: error.localizedDescription, details: nil))
            }
        }
    }

    private nonisolated static func recording(_ id: String) -> Data? {
        var length = 0
        guard let bytes = oh_recording(id, &length) else { return nil }
        defer { oh_free_bytes(bytes, length) }
        return Data(bytes: bytes, count: length)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finished = ObjectIdentifier(player)
        DispatchQueue.main.async {
            guard let audio = self.audio, ObjectIdentifier(audio) == finished else { return }
            self.channel.invokeMethod("ended", arguments: nil)
        }
    }
}
