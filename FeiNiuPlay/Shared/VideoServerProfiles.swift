import SwiftUI

struct VideoServerProfile: Codable, Identifiable, Equatable, Hashable {
    var id: String
    var name: String
    var baseURL: String
}

enum VideoSourceKind: String, CaseIterable, Identifiable {
    case reeldeck
    case tiktoknas
    case tripick

    var id: String { rawValue }

    var title: String {
        switch self {
        case .reeldeck: return "ReelDeck"
        case .tiktoknas: return "NAS片库"
        case .tripick: return "TriPick"
        }
    }

    var placeholderURL: String {
        switch self {
        case .reeldeck: return ReelDeckDefaults.defaultBaseURL
        case .tiktoknas: return NASDefaults.defaultBaseURL
        case .tripick: return TriPickDefaults.defaultBaseURL
        }
    }
}

struct AddVideoServerSourceSheet: View {
    @Environment(\.dismiss) private var dismiss

    let initialKind: VideoSourceKind
    let editingProfile: VideoServerProfile?
    let onSave: (VideoSourceKind, VideoServerProfile) -> Void

    @State private var kind: VideoSourceKind = .reeldeck
    @State private var name: String = ""
    @State private var url: String = ""

    var body: some View {
        NavigationStack {
            Form {
                if editingProfile == nil {
                    Section("视频源类型") {
                        Picker("类型", selection: $kind) {
                            ForEach(VideoSourceKind.allCases) { k in
                                Text(k.title).tag(k)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                }

                Section("名称（便于区分飞牛 / Unraid 等）") {
                    TextField("例如：飞牛 ReelDeck / Unraid ReelDeck", text: $name)
                }

                Section("服务地址") {
                    TextField(kind.placeholderURL, text: $url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .navigationTitle(editingProfile == nil ? "添加刷视频源" : "编辑\(kind.title)源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
                        let profile = VideoServerProfile(
                            id: editingProfile?.id ?? UUID().uuidString,
                            name: cleanName.isEmpty ? kind.title : cleanName,
                            baseURL: cleanURL.isEmpty ? kind.placeholderURL : cleanURL
                        )
                        onSave(kind, profile)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                kind = initialKind
                name = editingProfile?.name ?? ""
                url = editingProfile?.baseURL ?? ""
            }
        }
    }
}

enum VideoServerProfileStore {
    static func load(
        profilesKey: String,
        activeIDKey: String,
        legacyBaseURL: String,
        defaultName: String,
        normalize: (String) -> String
    ) -> (profiles: [VideoServerProfile], activeID: String) {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: profilesKey),
           let decoded = try? JSONDecoder().decode([VideoServerProfile].self, from: data),
           !decoded.isEmpty {
            let savedActive = defaults.string(forKey: activeIDKey)
            let activeID = decoded.contains(where: { $0.id == savedActive }) ? (savedActive ?? decoded[0].id) : decoded[0].id
            return (decoded, activeID)
        }

        let initial = VideoServerProfile(
            id: UUID().uuidString,
            name: defaultName,
            baseURL: normalize(legacyBaseURL)
        )
        save(profiles: [initial], activeID: initial.id, profilesKey: profilesKey, activeIDKey: activeIDKey)
        return ([initial], initial.id)
    }

    static func save(
        profiles: [VideoServerProfile],
        activeID: String,
        profilesKey: String,
        activeIDKey: String
    ) {
        let defaults = UserDefaults.standard
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: profilesKey)
        }
        defaults.set(activeID, forKey: activeIDKey)
    }
}

struct VideoServerProfilesSection: View {
    let title: String
    let placeholderURL: String
    let profiles: [VideoServerProfile]
    let activeID: String
    let onSelect: (VideoServerProfile) -> Void
    let onUpsert: (VideoServerProfile) -> Void
    let onDelete: (VideoServerProfile) -> Void

    @State private var editingProfile: VideoServerProfile?
    @State private var showAddSheet = false

    var body: some View {
        Section {
            ForEach(profiles) { profile in
                let isActive = profile.id == activeID
                HStack(spacing: 10) {
                    Button {
                        onSelect(profile)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isActive ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(profile.baseURL)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        editingProfile = profile
                    } label: {
                        Image(systemName: "pencil")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(6)
                    }
                    .buttonStyle(.plain)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if profiles.count > 1 {
                        Button(role: .destructive) {
                            onDelete(profile)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }

            Button {
                showAddSheet = true
            } label: {
                Label("添加新服务器", systemImage: "plus.circle.fill")
                    .font(.subheadline.weight(.semibold))
            }
        } header: {
            Text(title)
        } footer: {
            Text("可同时保存多台 NAS 或穿透地址，点击即可秒切。")
        }
        .sheet(isPresented: $showAddSheet) {
            VideoServerEditSheet(
                title: "添加服务器",
                placeholderURL: placeholderURL,
                existing: nil,
                onSave: onUpsert
            )
        }
        .sheet(item: $editingProfile) { prof in
            VideoServerEditSheet(
                title: "编辑服务器",
                placeholderURL: placeholderURL,
                existing: prof,
                onSave: onUpsert
            )
        }
    }
}

struct VideoServerEditSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let placeholderURL: String
    let existing: VideoServerProfile?
    let onSave: (VideoServerProfile) -> Void

    @State private var name: String = ""
    @State private var url: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("服务器名称") {
                    TextField("例如：飞牛 NAS / Unraid", text: $name)
                }
                Section("服务地址") {
                    TextField(placeholderURL, text: $url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
                        let prof = VideoServerProfile(
                            id: existing?.id ?? UUID().uuidString,
                            name: cleanName.isEmpty ? "NAS 服务" : cleanName,
                            baseURL: cleanURL.isEmpty ? placeholderURL : cleanURL
                        )
                        onSave(prof)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                name = existing?.name ?? ""
                url = existing?.baseURL ?? ""
            }
        }
    }
}
