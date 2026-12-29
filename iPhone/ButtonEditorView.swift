import DeckLinkKit
import PhotosUI
import SwiftUI

struct ButtonEditorView: View {
    let target: EditTarget
    @Environment(DeckClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var photo: PhotosPickerItem?
    @State private var sheet: Sheet?
    @State private var deleting = false
    @State private var confirmTest = false
    @State private var emoji = ""
    @State private var path: [StepRef] = []

    enum Sheet: Identifiable { case symbol, appIcon, add(Bool); var id: String { switch self { case .symbol: "s"; case .appIcon: "a"; case .add(let l): "add\(l)" } } }
    struct StepRef: Hashable { let id: UUID, long: Bool }

    @Environment(\.verticalSizeClass) private var height
    private var wide: Bool { height == .compact }
    private var button: DeckButton? { client.config.profile(target.profileID)?.button(target.buttonID) }
    private func edit(_ body: (inout DeckButton) -> Void) {
        guard var b = button else { return }
        body(&b)
        client.edit(target.profileID) { $0.updateButton(b) }
    }
    private func bind<T>(_ k: WritableKeyPath<DeckButton, T>, _ fallback: T) -> Binding<T> {
        .init(get: { button?[keyPath: k] ?? fallback }, set: { v in edit { $0[keyPath: k] = v } })
    }

    var body: some View {
        NavigationStack(path: $path) {
            if let b = button {
                HStack(spacing: 0) {
                if wide { KeyFace(button: b, size: 150, state: client.runs[b.id]).padding(.leading, 20) }
                List {
                    Section {
                        if !wide { KeyFace(button: b, size: 116, state: client.runs[b.id]).frame(maxWidth: .infinity).listRowBackground(Color.clear) }
                        TextField("Tên nút", text: bind(\.title, "")).accessibilityIdentifier("button-title")
                        Toggle("Hiện tên", isOn: bind(\.showTitle, true))
                    }
                    actions(b, long: false)
                    actions(b, long: true)
                    Section("Biểu tượng") {
                        Button("Chọn biểu tượng", systemImage: "square.grid.2x2") { sheet = .symbol }
                        PhotosPicker(selection: $photo, matching: .images) { Label("Chọn hình ảnh", systemImage: "photo") }
                        Button("Lấy biểu tượng ứng dụng", systemImage: "app.badge") { sheet = .appIcon }
                        HStack {
                            Label("Emoji", systemImage: "face.smiling")
                            TextField("🎬", text: $emoji).multilineTextAlignment(.trailing)
                                .onChange(of: emoji) { _, v in if let c = v.last { if v.count > 1 { emoji = String(c) }; edit { $0.icon = .emoji(String(c)) } } }
                        }
                        Button("Không dùng biểu tượng", systemImage: "nosign") { edit { $0.icon = .none } }
                    }
                    Section("Màu nền") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 38), spacing: 10)], spacing: 10) {
                            ForEach(Theme.palette, id: \.self) { c in
                                Button { edit { $0.color = c } } label: {
                                    Circle().fill(Color(hex: c)).frame(width: 38, height: 38)
                                        .overlay { Circle().strokeBorder(.white.opacity(b.color == c ? 1 : 0.15), lineWidth: b.color == c ? 3 : 1) }
                                }.buttonStyle(.plain).accessibilityLabel("Màu \(c)")
                            }
                        }.padding(.vertical, 4)
                        ColorPicker("Màu khác", selection: .init(get: { Color(hex: b.color) }, set: { v in edit { $0.color = v.hexString } }), supportsOpacity: false)
                    }
                    Section("Tuỳ chọn") {
                        Toggle("Dừng chuỗi khi có lỗi", isOn: bind(\.stopOnError, true))
                        Toggle("Hỏi lại trước khi chạy", isOn: bind(\.confirm, false))
                    }
                    Section {
                        Button("Nhân bản nút", systemImage: "plus.square.on.square") {
                            let c = client.view.container
                            client.edit(target.profileID) { $0.duplicateButton(target.buttonID, in: c) }
                            dismiss()
                        }
                        Button("Xoá nút", systemImage: "trash", role: .destructive) { deleting = true }.accessibilityIdentifier("delete-button")
                    }
                }
                }
                .navigationTitle(target.isNew ? "Nút mới" : "Sửa nút").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Chạy thử", systemImage: "play.fill") {
                            if b.needsConfirmation(longPress: false) { confirmTest = true } else { _ = client.test(b, profileID: target.profileID, confirmed: false) }
                        }.disabled(b.activeActions.isEmpty || !client.isOnline).accessibilityIdentifier("test-run")
                    }
                    ToolbarItem(placement: .confirmationAction) { Button("Xong") { dismiss() }.accessibilityIdentifier("editor-done") }
                }
                .navigationDestination(for: StepRef.self) { r in ActionEditorView(step: stepBinding(r), profileID: target.profileID) }
                .sheet(item: $sheet) { s in
                    switch s {
                    case .symbol: SymbolPicker { n in edit { $0.icon = .symbol(n) } }
                    case .appIcon: AppPicker { a in useIcon(a.path) }
                    case .add(let long): ActionTypePicker { add($0, long: long) }
                    }
                }
                .confirmationDialog("Xoá nút này?", isPresented: $deleting, titleVisibility: .visible) {
                    Button("Xoá", role: .destructive) { client.edit(target.profileID) { $0.deleteButton(target.buttonID) }; dismiss() }
                } message: { if b.folderID != nil { Text("Toàn bộ nút trong thư mục này cũng bị xoá.") } }
                .alert("Chạy thử trên Mac?", isPresented: $confirmTest) {
                    Button("Huỷ", role: .cancel) {}
                    Button("Chạy", role: .destructive) { _ = client.test(b, profileID: target.profileID, confirmed: true) }
                }
                .onChange(of: photo) { _, item in
                    guard let item else { return }
                    Task {
                        guard let d = try? await item.loadTransferable(type: Data.self), let j = UIImage(data: d)?.squareJPEG(384) else { client.toast = "Không đọc được ảnh."; return }
                        let id = client.storeAsset(j)
                        edit { $0.icon = .image(id) }
                        photo = nil
                    }
                }
            } else { ContentUnavailableView("Nút đã bị xoá", systemImage: "trash").onAppear { dismiss() } }
        }
        .interactiveDismissDisabled(false)
        .onDisappear {
            // Nút vừa tạo mà chưa đặt gì thì bỏ đi, tránh để lại nút rỗng.
            if target.isNew, let b = button, b.actions.isEmpty, b.longPress.isEmpty, b.title == "Nút mới" { client.edit(target.profileID) { $0.deleteButton(b.id) } }
        }
    }

    // MARK: Danh sách action

    private func actions(_ b: DeckButton, long: Bool) -> some View {
        let key: WritableKeyPath<DeckButton, [ActionStep]> = long ? \.longPress : \.actions
        return Section {
            ForEach(b[keyPath: key]) { s in
                NavigationLink(value: StepRef(id: s.id, long: long)) {
                    HStack(spacing: 12) {
                        Image(systemName: s.action.icon).frame(width: 26).foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.action.title)
                            Text((s.delayMs > 0 ? "Chờ \(s.delayMs) ms · " : "") + s.action.summary(client.config.profile(target.profileID), client.config)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Toggle("Bật", isOn: .init(get: { s.enabled }, set: { v in edit { x in if let i = x[keyPath: key].firstIndex(where: { $0.id == s.id }) { x[keyPath: key][i].enabled = v } } })).labelsHidden()
                    }.opacity(s.enabled ? 1 : 0.5)
                }
            }
            .onMove { f, t in edit { $0[keyPath: key].move(fromOffsets: f, toOffset: t) } }
            .onDelete { o in edit { $0[keyPath: key].remove(atOffsets: o) }; client.edit(target.profileID) { $0.pruneFolders() } }
            Button("Thêm action", systemImage: "plus.circle.fill") { sheet = .add(long) }.accessibilityIdentifier(long ? "add-long-action" : "add-action")
        } header: { Text(long ? "Khi giữ nút" : "Khi chạm") } footer: {
            if !long, b.actions.count > 1 { Text("Chạy lần lượt từ trên xuống. Giữ và kéo để đổi thứ tự, vuốt trái để xoá.") }
        }
    }

    private func stepBinding(_ r: StepRef) -> Binding<ActionStep> {
        let key: WritableKeyPath<DeckButton, [ActionStep]> = r.long ? \.longPress : \.actions
        return .init(get: { button?[keyPath: key].first { $0.id == r.id } ?? ActionStep(.wait(0)) },
                     set: { v in edit { b in if let i = b[keyPath: key].firstIndex(where: { $0.id == r.id }) { b[keyPath: key][i] = v } } })
    }

    private func add(_ a: DeckAction, long: Bool) {
        var action = a
        if case .navigate(.openFolder) = a { // thư mục mới, rỗng
            let f = Folder(name: button?.title ?? "Thư mục")
            client.edit(target.profileID) { $0.folders.append(f) }
            action = .navigate(.openFolder(f.id))
        }
        let s = ActionStep(action)
        edit { b in
            if long { b.longPress.append(s) } else { b.actions.append(s) }
            if case .symbol("app.dashed") = b.icon { b.icon = .symbol(action.icon) }
        }
        path.append(StepRef(id: s.id, long: long))
    }

    private func useIcon(_ p: String) {
        client.requestIcon(p)
        Task {
            for _ in 0..<40 {
                if let d = client.appIcons[p] {
                    guard !d.isEmpty else { break }
                    let id = client.storeAsset(d)
                    edit { $0.icon = .image(id) }
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            client.toast = "Không lấy được biểu tượng từ Mac."
        }
    }
}
