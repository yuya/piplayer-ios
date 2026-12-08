import AVFoundation
import AVKit
import Observation
import Photos
import UIKit

enum RepeatMode: String, CaseIterable, Identifiable {
    case off, one, sequence
    var id: Self { self }
    var label: String {
        switch self {
        case .off: "1回"
        case .one: "1本リピート"
        case .sequence: "順繰り"
        }
    }
}

/// AVPlayerLayer を持つだけの UIView。アプリ全体で1つだけ使い回す(PiP を切らさないため)
final class PlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

@MainActor
@Observable
final class PlayerEngine: NSObject {
    static let shared = PlayerEngine()

    // MARK: 画面に出す状態
    var isPresented = false
    private(set) var hasItem = false
    private(set) var isPlaying = false
    private(set) var isPiPActive = false
    private(set) var isPiPPossible = false
    private(set) var title = ""
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0

    // MARK: 設定(保存される)
    var repeatMode: RepeatMode {
        didSet { UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeatMode") }
    }
    /// 0.1〜3.0倍
    var rate: Float {
        didSet { applyRate(); UserDefaults.standard.set(rate, forKey: "rate") }
    }
    /// 一覧で動画をタップしたら即 PiP にする
    var autoPiP: Bool {
        didSet { UserDefaults.standard.set(autoPiP, forKey: "autoPiP") }
    }

    // MARK: 内部
    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored let videoView = PlayerUIView()
    @ObservationIgnored private var pip: AVPictureInPictureController?
    @ObservationIgnored private var queue: [PHAsset] = []
    @ObservationIgnored private var index = 0
    @ObservationIgnored private var request: PHImageRequestID?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var itemObservation: NSKeyValueObservation?
    @ObservationIgnored private var pendingPiP = false

    private override init() {
        let d = UserDefaults.standard
        repeatMode = RepeatMode(rawValue: d.string(forKey: "repeatMode") ?? "") ?? .one
        let savedRate = d.float(forKey: "rate")
        rate = savedRate == 0 ? 1 : savedRate
        autoPiP = d.bool(forKey: "autoPiP")
        super.init()

        player.actionAtItemEnd = .none          // 終端の処理は自前で
        player.defaultRate = rate               // PiP の再生ボタンもこの速度になる
        videoView.backgroundColor = .black
        videoView.playerLayer.player = player
        videoView.playerLayer.videoGravity = .resizeAspect

        if AVPictureInPictureController.isPictureInPictureSupported(),
           let c = AVPictureInPictureController(playerLayer: videoView.playerLayer) {
            c.canStartPictureInPictureAutomaticallyFromInline = true  // ホームに戻ると自動で PiP
            c.delegate = self
            pip = c
            observations.append(c.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] c, _ in
                let possible = c.isPictureInPicturePossible
                Task { @MainActor in
                    self?.isPiPPossible = possible
                    self?.startPendingPiP()
                }
            })
        }

        observations.append(player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] p, _ in
            let playing = p.timeControlStatus != .paused
            Task { @MainActor in self?.isPlaying = playing }
        })

        player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.currentTime = t.seconds.isFinite ? t.seconds : 0
                if let d = self.player.currentItem?.duration.seconds, d.isFinite { self.duration = d }
            }
        }

        NotificationCenter.default.addObserver(
            self, selector: #selector(itemDidEnd(_:)),
            name: AVPlayerItem.didPlayToEndTimeNotification, object: nil)
    }

    // MARK: 再生の入口

    /// 写真ライブラリから(queue = 一覧の並び。順繰りモードで次へ進む)
    func play(queue assets: [PHAsset], index i: Int) {
        queue = assets
        index = i
        pendingPiP = autoPiP
        isPresented = true
        loadCurrent()
    }

    /// 共有シートから受け取ったファイル
    func play(url: URL) {
        queue = []
        pendingPiP = autoPiP
        isPresented = true
        setItem(AVPlayerItem(url: url), title: url.deletingPathExtension().lastPathComponent)
    }

    func playInbox() {
        if let url = Inbox.consume() { play(url: url) }
    }

    // MARK: 操作

    func togglePlay() {
        if isPlaying {
            player.pause()
        } else {
            if duration > 0, currentTime >= duration - 0.05 { player.seek(to: .zero) }
            player.play()
        }
    }

    func seek(to s: Double) {
        player.seek(to: CMTime(seconds: s, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = s
    }

    func next() {
        guard queue.count > 1 else { return restart() }
        index = (index + 1) % queue.count
        loadCurrent()
    }

    func previous() {
        guard queue.count > 1, currentTime < 3 else { return seek(to: 0) }
        index = (index - 1 + queue.count) % queue.count
        loadCurrent()
    }

    func togglePiP() {
        guard let pip else { return }
        if pip.isPictureInPictureActive { pip.stopPictureInPicture() } else { pip.startPictureInPicture() }
    }

    // MARK: 内部処理

    private func loadCurrent() {
        guard queue.indices.contains(index) else { return }
        let asset = queue[index]
        if let r = request { PHImageManager.default().cancelImageRequest(r) }

        let opts = PHVideoRequestOptions()
        opts.isNetworkAccessAllowed = true   // iCloud 上の動画も取得
        opts.deliveryMode = .automatic
        let t = asset.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "動画"
        title = t

        request = PHImageManager.default().requestPlayerItem(forVideo: asset, options: opts) { [weak self] item, _ in
            guard let item else { return }
            Task { @MainActor in
                guard let self, self.queue.indices.contains(self.index),
                      self.queue[self.index].localIdentifier == asset.localIdentifier else { return }
                self.setItem(item, title: t)
            }
        }
    }

    private func setItem(_ item: AVPlayerItem, title: String) {
        item.audioTimePitchAlgorithm = .timeDomain   // 0.1x〜3x でも音程を保つ
        self.title = title
        currentTime = 0
        duration = 0
        hasItem = true
        itemObservation = item.observe(\.status, options: [.new]) { [weak self] it, _ in
            guard it.status == .readyToPlay else { return }
            Task { @MainActor in self?.startPendingPiP() }
        }
        player.replaceCurrentItem(with: item)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()   // defaultRate(= 設定速度)で再生
    }

    private func applyRate() {
        player.defaultRate = rate
        if player.rate != 0 { player.rate = rate }
    }

    private func restart() {
        player.seek(to: .zero)
        player.play()
    }

    private func startPendingPiP() {
        guard pendingPiP, let pip, pip.isPictureInPicturePossible,
              player.currentItem?.status == .readyToPlay else { return }
        pendingPiP = false
        if !pip.isPictureInPictureActive { pip.startPictureInPicture() }
    }

    @objc nonisolated private func itemDidEnd(_ n: Notification) {
        guard let item = n.object as? AVPlayerItem else { return }
        let id = ObjectIdentifier(item)
        Task { @MainActor in
            guard let cur = self.player.currentItem, ObjectIdentifier(cur) == id else { return }
            switch self.repeatMode {
            case .off: self.player.pause()
            case .one: self.restart()
            case .sequence: self.next()   // 最後まで行ったら先頭に戻る
            }
        }
    }
}

// MARK: - PiP

extension PlayerEngine: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ c: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            isPiPActive = true
            isPresented = false   // PiP 中は一覧に戻って別の動画を探せる
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
        MainActor.assumeIsolated { isPiPActive = false }
    }

    nonisolated func pictureInPictureController(
        _ c: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        MainActor.assumeIsolated { isPresented = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { completionHandler(true) }
    }
}
