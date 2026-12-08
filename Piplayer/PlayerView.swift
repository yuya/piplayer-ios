import SwiftUI

struct VideoSurface: UIViewRepresentable {
    let view: PlayerUIView
    func makeUIView(context: Context) -> PlayerUIView { view }
    func updateUIView(_ uiView: PlayerUIView, context: Context) {}
}

struct PlayerView: View {
    @Environment(PlayerEngine.self) private var engine
    @State private var scrubbing: Double?

    var body: some View {
        VStack(spacing: 12) {
            header
            VideoSurface(view: engine.videoView)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { engine.togglePlay() }
            controls
        }
        .padding(.bottom, 8)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(.white)
    }

    private var header: some View {
        HStack {
            Button { engine.isPresented = false } label: {
                Image(systemName: "chevron.down").font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            Spacer()
            Text(engine.title).font(.subheadline).lineLimit(1)
            Spacer()
            Button { engine.togglePiP() } label: {
                Image(systemName: engine.isPiPActive ? "pip.exit" : "pip.enter").font(.title3)
                    .frame(width: 44, height: 44)
            }
            .disabled(!engine.isPiPPossible && !engine.isPiPActive)
        }
        .padding(.horizontal, 8)
    }

    private var controls: some View {
        VStack(spacing: 16) {
            // シークバー
            VStack(spacing: 2) {
                Slider(
                    value: Binding(get: { scrubbing ?? engine.currentTime }, set: { scrubbing = $0 }),
                    in: 0...max(engine.duration, 0.1)
                ) { editing in
                    if !editing, let s = scrubbing {
                        engine.seek(to: s)
                        scrubbing = nil
                    }
                }
                HStack {
                    Text(formatTime(scrubbing ?? engine.currentTime))
                    Spacer()
                    Text(formatTime(engine.duration))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            // 再生ボタン
            HStack(spacing: 48) {
                Button { engine.previous() } label: { Image(systemName: "backward.fill") }
                Button { engine.togglePlay() } label: {
                    Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 40))
                        .frame(width: 50)
                }
                Button { engine.next() } label: { Image(systemName: "forward.fill") }
            }
            .font(.title2)

            // リピート
            Picker("リピート", selection: Binding(get: { engine.repeatMode }, set: { engine.repeatMode = $0 })) {
                ForEach(RepeatMode.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)

            // 速度 0.1〜3.0(0.1刻み)
            HStack(spacing: 12) {
                Button { step(-0.1) } label: { Image(systemName: "minus") }
                Slider(
                    value: Binding(get: { Double(engine.rate) }, set: { setRate($0) }),
                    in: 0.1...3.0, step: 0.1
                )
                Button { step(0.1) } label: { Image(systemName: "plus") }
                Text(String(format: "%.1fx", engine.rate))
                    .monospacedDigit()
                    .frame(width: 48, alignment: .trailing)
                    .onTapGesture { engine.rate = 1 }   // タップで等速に戻す
            }
        }
        .padding(.horizontal)
    }

    private func step(_ d: Double) { setRate(Double(engine.rate) + d) }

    private func setRate(_ v: Double) {
        let r = (v * 10).rounded() / 10
        engine.rate = Float(min(3.0, max(0.1, r)))
    }
}
