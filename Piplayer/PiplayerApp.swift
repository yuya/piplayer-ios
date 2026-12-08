import AVFoundation
import SwiftUI

@main
struct PiplayerApp: App {
    @State private var engine = PlayerEngine.shared
    @Environment(\.scenePhase) private var phase

    init() {
        // PiP・バックグラウンド再生に必須
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(engine)
                // 共有シートから開かれた / 手動で開いた時に受け箱を確認
                .onOpenURL { _ in engine.playInbox() }
                .onChange(of: phase) { _, p in
                    if p == .active { engine.playInbox() }
                }
        }
    }
}

func formatTime(_ s: Double) -> String {
    guard s.isFinite, s >= 0 else { return "0:00" }
    let t = Int(s)
    return t >= 3600
        ? String(format: "%d:%02d:%02d", t / 3600, t % 3600 / 60, t % 60)
        : String(format: "%d:%02d", t / 60, t % 60)
}
