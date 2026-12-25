import Foundation
#if os(watchOS)
import WatchKit
#else
import AVFoundation
#endif

@MainActor
enum TimerFeedback {
    enum Event: String { case start, change, stop }
    static let key = "timer.feedback.enabled"
    #if !os(watchOS)
    private static var player: AVAudioPlayer?
    #endif

    static func play(_ event: Event, defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: key) as? Bool ?? true,
              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              !ScreenshotMode.isEnabled(), !AppModelContainerFactory.usesDemoData else { return }
        #if os(watchOS)
        WKInterfaceDevice.current().play(event == .start ? .start : event == .change ? .click : .stop)
        #else
        guard let url = Bundle.main.url(forResource: "Flow-" + event.rawValue, withExtension: "wav") else { return }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
        #endif
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
        #endif
    }
}
