import AVFoundation
import Foundation
import Capacitor

@objc(MgtVoicePlugin)
public class MgtVoicePlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "MgtVoicePlugin"
    public let jsName = "MgtVoice"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "speak", returnType: CAPPluginReturnPromise),
    ]

    private let synthesizer = AVSpeechSynthesizer()

    @objc func speak(_ call: CAPPluginCall) {
        let text = (call.getString("text") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            call.resolve()
            return
        }
        DispatchQueue.main.async {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, options: [.duckOthers])
            try? session.setActive(true, options: [])
            if self.synthesizer.isSpeaking {
                self.synthesizer.stopSpeaking(at: .immediate)
            }
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = AVSpeechSynthesisVoice(language: "tr-TR")
            self.synthesizer.speak(utterance)
        }
        call.resolve()
    }
}
