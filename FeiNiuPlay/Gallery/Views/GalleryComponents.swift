import SwiftUI

/// Strictly constrained thumbnail view: `GeometryReader` inside `.overlay` guarantees
/// `.scaledToFill()` NEVER expands parent grid column widths or causes side clipping.
struct GalleryThumbView: View {
    let url: URL?
    let authHeaders: [String: String]
    var aspectRatio: CGFloat = 3.0 / 4.0
    @State private var image: UIImage?

    var body: some View {
        let displayImage = image ?? GalleryImagePipeline.shared.cachedThumb(for: url)
        Color.clear
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    ZStack {
                        Color(.secondarySystemBackground)
                        if let displayImage {
                            Image(uiImage: displayImage)
                                .resizable()
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                        } else {
                            Image(systemName: "photo")
                                .font(.title3)
                                .foregroundStyle(.secondary.opacity(0.45))
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: url) {
                guard let url else {
                    image = nil
                    return
                }
                if let cached = GalleryImagePipeline.shared.cachedThumb(for: url) {
                    image = cached
                    return
                }
                image = await GalleryImagePipeline.shared.loadThumbnail(url: url, authHeaders: authHeaders)
            }
    }
}

/// Strictly screen-bounded frosted cover ambient backdrop (safe to place inside `.background {}`).
struct GalleryAmbientBackdrop: View {
    let url: URL?
    let authHeaders: [String: String]
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(.systemGroupedBackground)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(1.2)
                        .blur(radius: 52)
                        .saturation(1.3)
                        .opacity(0.42)
                        .clipped()
                }
                Rectangle()
                    .fill(.ultraThinMaterial)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .task(id: url) {
            guard let url else {
                image = nil
                return
            }
            image = await GalleryImagePipeline.shared.loadThumbnail(url: url, authHeaders: authHeaders)
        }
    }
}

struct GalleryMemoryPageView: View {
    let url: URL
    let authHeaders: [String: String]
    let contentMode: ContentMode
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        let displayImage = image ?? GalleryImagePipeline.shared.cachedPage(for: url)
        let knownRatio: CGFloat? = {
            if let displayImage, displayImage.size.height > 0 {
                return displayImage.size.width / displayImage.size.height
            }
            return GalleryImagePipeline.shared.cachedAspectRatio(for: url)
        }()

        Group {
            if let displayImage {
                Image(uiImage: displayImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if failed {
                ZStack {
                    Color.black
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text("加载失败")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .aspectRatio(knownRatio ?? 0.72, contentMode: .fit)
            } else {
                ZStack {
                    Color.black
                    ProgressView()
                        .tint(.white.opacity(0.7))
                }
                .aspectRatio(knownRatio ?? 0.72, contentMode: .fit)
            }
        }
        .task(id: url) {
            if let cached = GalleryImagePipeline.shared.cachedPage(for: url) {
                image = cached
                return
            }
            failed = false
            let loaded = await GalleryImagePipeline.shared.loadFullPageInMemory(url: url, authHeaders: authHeaders)
            if let loaded {
                image = loaded
            } else {
                failed = true
            }
        }
    }
}

struct GalleryAddEditSourceSheet: View {
    @Environment(\.dismiss) private var dismiss
    let existing: GalleryPluginSource?
    let onSave: (GalleryPluginSource) -> Void

    @State private var name: String
    @State private var kind: GallerySourceKind
    @State private var baseURL: String
    @State private var username: String
    @State private var password: String
    @State private var apiKey: String
    @State private var preferredMode: GalleryReadingMode

    init(existing: GalleryPluginSource? = nil, onSave: @escaping (GalleryPluginSource) -> Void) {
        self.existing = existing
        self.onSave = onSave
        _name = State(initialValue: existing?.name ?? "")
        _kind = State(initialValue: existing?.kind ?? .localGallery)
        _baseURL = State(initialValue: existing?.baseURL ?? "http://192.168.1.")
        _username = State(initialValue: existing?.username ?? "")
        _password = State(initialValue: existing?.password ?? "")
        _apiKey = State(initialValue: existing?.apiKey ?? "")
        _preferredMode = State(initialValue: existing?.preferredMode ?? .strip)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("插件基本信息") {
                    TextField("显示名称（如：飞牛新图库）", text: $name)
                    Picker("协议类型", selection: $kind) {
                        ForEach(GallerySourceKind.allCases) { k in
                            Text(k.displayName).tag(k)
                        }
                    }
                    TextField("服务器地址 (http://IP:端口)", text: $baseURL)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Picker("默认阅读模式", selection: $preferredMode) {
                        ForEach(GalleryReadingMode.allCases) { m in
                            Text(m.label).tag(m)
                        }
                    }
                }

                if kind == .komga {
                    Section("Komga 免密凭证（保存后无需重复输入）") {
                        TextField("API Key (推荐，X-API-Key)", text: $apiKey)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        TextField("或账号邮箱", text: $username)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        SecureField("密码", text: $password)
                    }
                }
            }
            .navigationTitle(existing == nil ? "添加本地插件" : "编辑插件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleanName.isEmpty, !cleanURL.isEmpty else { return }
                        let item = GalleryPluginSource(
                            id: existing?.id ?? UUID().uuidString,
                            name: cleanName,
                            kind: kind,
                            baseURL: cleanURL,
                            username: username,
                            password: password,
                            apiKey: apiKey,
                            preferredMode: preferredMode,
                            isBuiltIn: existing?.isBuiltIn ?? false
                        )
                        onSave(item)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || baseURL.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
