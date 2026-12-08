import Observation
import Photos
import SwiftUI

// MARK: - 写真ライブラリ(動画だけ)

@MainActor
@Observable
final class Library {
    struct Album: Identifiable, Hashable {
        let id: String
        let title: String
        let collection: PHAssetCollection?
        static let all = Album(id: "all", title: "すべての動画", collection: nil)
    }

    private(set) var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    private(set) var albums: [Album] = [.all]
    private(set) var assets: [PHAsset] = []
    var album: Album = .all { didSet { loadAssets() } }

    var canRead: Bool { status == .authorized || status == .limited }

    private var videoOptions: PHFetchOptions {
        let o = PHFetchOptions()
        o.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        return o
    }

    func prepare() async {
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        reload()
    }

    func reload() {
        status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard canRead else { return }
        loadAlbums()
        loadAssets()
    }

    private func loadAlbums() {
        var list: [Album] = [.all]
        let opts = videoOptions
        func add(_ r: PHFetchResult<PHAssetCollection>) {
            r.enumerateObjects { c, _, _ in
                if PHAsset.fetchAssets(in: c, options: opts).count > 0 {
                    list.append(Album(id: c.localIdentifier, title: c.localizedTitle ?? "アルバム", collection: c))
                }
            }
        }
        for sub: PHAssetCollectionSubtype in [.smartAlbumFavorites, .smartAlbumSlomoVideos, .smartAlbumTimelapses] {
            add(PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: sub, options: nil))
        }
        add(PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil))
        albums = list
        if !list.contains(album) { album = .all }
    }

    private func loadAssets() {
        let opts = videoOptions
        let result = album.collection.map { PHAsset.fetchAssets(in: $0, options: opts) }
            ?? PHAsset.fetchAssets(with: opts)
        var arr: [PHAsset] = []
        arr.reserveCapacity(result.count)
        result.enumerateObjects { a, _, _ in arr.append(a) }
        assets = arr
    }
}

// MARK: - 一覧画面

struct LibraryView: View {
    @Environment(PlayerEngine.self) private var engine
    @Environment(\.scenePhase) private var phase
    @State private var library = Library()
    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 2)]

    var body: some View {
        NavigationStack {
            Group {
                if library.canRead {
                    grid
                } else if library.status == .notDetermined {
                    ProgressView()
                } else {
                    denied
                }
            }
            .navigationTitle(library.album.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { albumMenu }
                ToolbarItem(placement: .topBarTrailing) { settingsMenu }
            }
            .safeAreaInset(edge: .bottom) {
                if engine.hasItem && !engine.isPresented { miniBar }
            }
        }
        .fullScreenCover(isPresented: Binding(get: { engine.isPresented }, set: { engine.isPresented = $0 })) {
            PlayerView().environment(engine)
        }
        .task { await library.prepare() }
        .onChange(of: phase) { _, p in
            if p == .active { library.reload() }
        }
    }

    private var grid: some View {
        ScrollView {
            if library.assets.isEmpty {
                ContentUnavailableView("動画がありません", systemImage: "video.slash")
                    .padding(.top, 80)
            }
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(Array(library.assets.enumerated()), id: \.element.localIdentifier) { i, asset in
                    Button { engine.play(queue: library.assets, index: i) } label: {
                        Thumbnail(asset: asset)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .refreshable { library.reload() }
    }

    private var albumMenu: some View {
        Menu {
            Picker("アルバム", selection: Binding(get: { library.album }, set: { library.album = $0 })) {
                ForEach(library.albums) { Text($0.title).tag($0) }
            }
        } label: {
            Image(systemName: "rectangle.stack")
        }
    }

    private var settingsMenu: some View {
        Menu {
            Toggle("タップで即PiP", isOn: Binding(get: { engine.autoPiP }, set: { engine.autoPiP = $0 }))
            Button("写真へのアクセス設定") { openSettings() }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
    }

    private var miniBar: some View {
        HStack(spacing: 20) {
            Image(systemName: engine.isPiPActive ? "pip" : "play.rectangle")
                .foregroundStyle(.secondary)
            Text(engine.title).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { engine.togglePlay() } label: {
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
            }
            Button { engine.next() } label: { Image(systemName: "forward.fill") }
        }
        .font(.body)
        .padding()
        .background(.bar)
        .contentShape(Rectangle())
        .onTapGesture {
            // PiP 中なら PiP を閉じて全画面に戻す
            if engine.isPiPActive { engine.togglePiP() } else { engine.isPresented = true }
        }
    }

    private var denied: some View {
        ContentUnavailableView {
            Label("写真へのアクセスが必要です", systemImage: "photo.on.rectangle")
        } description: {
            Text("設定で写真へのアクセスを許可してください。共有シートからの再生は許可なしでも使えます。")
        } actions: {
            Button("設定を開く") { openSettings() }
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

// MARK: - サムネイル

struct Thumbnail: View {
    let asset: PHAsset
    @State private var image: UIImage?
    @State private var requestID: PHImageRequestID?

    private static let manager = PHCachingImageManager()

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                Text(formatTime(asset.duration))
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
                    .shadow(radius: 2)
                    .padding(4)
            }
            .onAppear {
                let opts = PHImageRequestOptions()
                opts.deliveryMode = .opportunistic
                opts.resizeMode = .fast
                opts.isNetworkAccessAllowed = true
                requestID = Self.manager.requestImage(
                    for: asset, targetSize: CGSize(width: 240, height: 240),
                    contentMode: .aspectFill, options: opts
                ) { img, _ in
                    if let img { image = img }
                }
            }
            .onDisappear {
                if let requestID { Self.manager.cancelImageRequest(requestID) }
            }
    }
}
