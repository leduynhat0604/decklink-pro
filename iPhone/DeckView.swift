import DeckLinkKit
import SwiftUI

struct EditTarget: Identifiable, Equatable { let profileID: UUID, buttonID: UUID; var isNew = false; var id: UUID { buttonID } }

struct DeckView: View {
    @Environment(DeckClient.self) private var client
    @AppStorage("autoSwitch") private var autoSwitch = true
    @State private var editing = false
    @State private var target: EditTarget?
    @State private var sheet: SheetKind?
    @State private var confirming: (DeckButton, Bool)?
    @State private var renaming: Page?
    @State private var newName = ""

    enum SheetKind: String, Identifiable { case profiles, settings, profileSettings; var id: String { rawValue } }

    private var profile: Profile? { client.config.profile(client.view.profileID) ?? client.config.profiles.first }
    private var container: PageContainer { client.view.container }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            ZStack {
                if let profile {
                    ProfileBackground(profile: profile).animation(.easeInOut(duration: 0.25), value: profile.id)
                    if wide {
                        HStack(spacing: 10) {
                            rail(profile)
                            VStack(spacing: 4) { pager(profile, wide: true); pageBar(profile) }
                        }
                    } else {
                        VStack(spacing: 6) {
                            header(profile)
                            pager(profile, wide: false)
                            pageBar(profile)
                            strip(profile, axis: .horizontal)
                        }
                    }
                } else {
                    empty
                }
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .sheet(item: $target, onDismiss: nil) { t in ButtonEditorView(target: t) }
        .sheet(item: $sheet) { s in
            switch s {
            case .profiles: ProfilesView()
            case .settings: SettingsView()
            case .profileSettings: if let profile { NavigationStack { ProfileSettingsView(id: profile.id, showsDone: true) } }
            }
        }
        .alert(confirming.map { "Chạy “\($0.0.title)”?" } ?? "", isPresented: .init(get: { confirming != nil }, set: { if !$0 { confirming = nil } })) {
            Button("Huỷ", role: .cancel) {}
            Button("Chạy", role: .destructive) { if let (b, long) = confirming { client.press(b, gesture: long ? .long : .tap, confirmed: true) } }
        } message: { Text("Thao tác này sẽ được thực hiện ngay trên Mac.") }
        .alert("Tên trang", isPresented: .init(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Tên trang", text: $newName)
            Button("Huỷ", role: .cancel) {}
            Button("Lưu") { if let r = renaming { editPages { if let i = $0.firstIndex(where: { $0.id == r.id }) { $0[i].name = newName } } } }
        }
        .onAppear {
            client.onNavigate = { navigate($0) }
            client.onRunFinished = { Haptics.result($0) }
            client.onFrontApp = { switchTo(app: $0) }
        }
    }

    private var empty: some View {
        VStack(spacing: 16) {
            if client.isOnline {
                ContentUnavailableView("Chưa có profile", systemImage: "square.grid.3x3", description: Text("Tạo profile đầu tiên để bắt đầu."))
                Button("Tạo profile") { client.update(Profile(name: "Profile mới")) }.buttonStyle(.borderedProminent)
            } else {
                ProgressView()
                Text(statusText).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Button("Cài đặt") { sheet = .settings }
        }
        .padding().frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Thanh trên

    private var statusText: String {
        switch client.state {
        case .online: client.macStatus.accessibility ? (client.mac?.name ?? "") : "Mac chưa cấp quyền Accessibility"
        case .connecting: "Đang kết nối…"
        case .offline(let r): "Ngoại tuyến · \(r)"
        case .rejected(let r): r
        case .unpaired: "Chưa ghép đôi"
        }
    }
    private var statusColor: Color {
        switch client.state {
        case .online: client.macStatus.accessibility ? .green : .orange
        case .connecting: .yellow
        default: .red
        }
    }

    private func header(_ p: Profile) -> some View {
        HStack(spacing: 10) {
            if container != .root { backButton }
            Button { sheet = .settings } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(p)).font(.headline).lineLimit(1)
                    HStack(spacing: 5) {
                        Circle().fill(statusColor).frame(width: 7, height: 7)
                        Text(statusText).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel(client.isOnline ? "Online" : "Offline").accessibilityValue("\(title(p)), \(statusText)").accessibilityIdentifier("status")
            Spacer(minLength: 4)
            if editing { pageMenu(p) }
            editToggle
            if !editing { settingsButton }
        }
        .padding(.horizontal, 16).frame(height: 46)
    }

    private func title(_ p: Profile) -> String {
        if case .folder(let id) = container, let f = p.folders.first(where: { $0.id == id }) { return f.name }
        return p.name
    }

    private var backButton: some View {
        CircleButton(icon: "chevron.left", label: "Quay lại") { navigate(.back) }.accessibilityIdentifier("back")
    }
    private var settingsButton: some View {
        CircleButton(icon: "gearshape.fill", label: "Cài đặt") { sheet = .settings }.accessibilityIdentifier("settings")
    }
    private var editToggle: some View {
        CircleButton(icon: editing ? "checkmark" : "pencil", label: editing ? "Xong" : "Sửa", active: editing) {
            withAnimation(.snappy) { editing.toggle() }
        }.accessibilityIdentifier("edit")
    }

    private func pageMenu(_ p: Profile) -> some View {
        let pages = p.pages(in: container), i = min(client.view.page, pages.count - 1)
        return Menu {
            Button("Thêm trang", systemImage: "plus.rectangle") {
                editPages { $0.insert(Page(), at: min(i + 1, $0.count)) }
                withAnimation { client.view.page = i + 1 }
            }
            Button("Đổi tên trang", systemImage: "character.cursor.ibeam") { newName = pages[i].name; renaming = pages[i] }
            if i > 0 { Button("Đưa trang sang trái", systemImage: "arrow.left") { editPages { $0.swapAt(i, i - 1) }; client.view.page = i - 1 } }
            if i < pages.count - 1 { Button("Đưa trang sang phải", systemImage: "arrow.right") { editPages { $0.swapAt(i, i + 1) }; client.view.page = i + 1 } }
            Divider()
            Button("Cài đặt profile", systemImage: "slider.horizontal.3") { sheet = .profileSettings }
            if pages.count > 1 {
                Divider()
                Button("Xoá trang này", systemImage: "trash", role: .destructive) {
                    editPages { $0.remove(at: i) }
                    client.edit(p.id) { $0.pruneFolders() }
                }
            }
        } label: { Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).frame(width: 38, height: 38).background(Theme.surface, in: Circle()) }
            .accessibilityLabel("Trang").accessibilityIdentifier("page-menu")
    }

    private func editPages(_ body: (inout [Page]) -> Void) {
        guard let p = profile else { return }
        client.edit(p.id) { var l = $0.pages(in: container); body(&l); $0.setPages(l, in: container) }
    }

    // MARK: Chiều ngang

    private func rail(_ p: Profile) -> some View {
        VStack(spacing: 8) {
            if container != .root { backButton } else { settingsButton }
            strip(p, axis: .vertical)
            Circle().fill(statusColor).frame(width: 8, height: 8).accessibilityLabel(client.isOnline ? "Online" : "Offline")
            if editing { pageMenu(p) }
            editToggle
        }
        .frame(width: 50).padding(.vertical, 6)
    }

    // MARK: Lưới

    private func pager(_ p: Profile, wide: Bool) -> some View {
        let pages = p.pages(in: container)
        return GeometryReader { g in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { i, page in
                        grid(p, page, in: g.size, wide: wide).frame(width: g.size.width, height: g.size.height).id(i)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: .init(get: { client.view.page }, set: { if let v = $0 { client.view.page = v } }))
            .scrollDisabled(pages.count < 2)
        }
        .id(container) // vào/ra thư mục là một lưới mới
        .id(p.id)
    }

    private func grid(_ p: Profile, _ page: Page, in size: CGSize, wide: Bool) -> some View {
        // Xoay ngang thì hàng và cột hoán đổi, thứ tự nút giữ nguyên.
        let cols = wide ? p.rows : p.columns, rows = wide ? p.columns : p.rows
        let gap: CGFloat = max(cols, rows) > 5 ? 8 : 12, margin: CGFloat = wide ? 4 : 14
        let side = floor(min((size.width - 2 * margin - gap * CGFloat(cols - 1)) / CGFloat(cols),
                             (size.height - 8 - gap * CGFloat(rows - 1)) / CGFloat(rows), 150))
        return VStack(spacing: gap) {
            ForEach(0..<rows, id: \.self) { r in
                HStack(spacing: gap) { ForEach(0..<cols, id: \.self) { c in cell(p, page, slot: r * cols + c, side: max(side, 20)) } }
            }
        }
    }

    @ViewBuilder private func cell(_ p: Profile, _ page: Page, slot: Int, side: CGFloat) -> some View {
        if let b = page.button(at: slot) {
            if editing { editKey(p, page, b, side) } else { LiveKey(button: b, size: side) { long in run(b, long: long) } }
        } else {
            EmptyKey(size: side, editing: editing) { create(p, page, slot) }
                .dropDestination(for: String.self) { ids, _ in drop(ids, p, page, slot) }
                .accessibilityIdentifier("empty-\(slot)")
        }
    }

    private func editKey(_ p: Profile, _ page: Page, _ b: DeckButton, _ side: CGFloat) -> some View {
        Button { target = EditTarget(profileID: p.id, buttonID: b.id) } label: {
            KeyFace(button: b, size: side)
                .overlay(alignment: .topLeading) {
                    Image(systemName: "pencil").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).padding(5)
                        .background(Theme.accent, in: Circle()).offset(x: -4, y: -4)
                }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Sửa", systemImage: "pencil") { target = EditTarget(profileID: p.id, buttonID: b.id) }
            if let f = b.folderID { Button("Mở thư mục", systemImage: "folder") { navigate(.openFolder(f)) } }
            Button("Nhân bản", systemImage: "plus.square.on.square") { client.edit(p.id) { $0.duplicateButton(b.id, in: container) } }
            let pages = p.pages(in: container)
            if pages.count > 1 {
                Menu("Chuyển sang trang", systemImage: "arrow.right.square") {
                    ForEach(Array(pages.enumerated()), id: \.offset) { i, dest in
                        if dest.id != page.id {
                            Button("Trang \(i + 1)\(dest.name.isEmpty ? "" : " · \(dest.name)")") {
                                guard let free = dest.firstFreeSlot(capacity: p.capacity) else { client.toast = "Trang \(i + 1) đã đầy."; return }
                                client.edit(p.id) { $0.moveButton(b.id, toPage: dest.id, slot: free) }
                            }
                        }
                    }
                }
            }
            Divider()
            Button("Xoá", systemImage: "trash", role: .destructive) { client.edit(p.id) { $0.deleteButton(b.id) } }
        }
        .draggable(b.id.uuidString) { KeyFace(button: b, size: side).environment(client) }
        .dropDestination(for: String.self) { ids, _ in drop(ids, p, page, b.slot) }
        .accessibilityLabel("Sửa \(b.title)")
        .accessibilityIdentifier("editkey-\(b.title)")
    }

    private func drop(_ ids: [String], _ p: Profile, _ page: Page, _ slot: Int) -> Bool {
        guard editing, let id = ids.first.flatMap(UUID.init), p.button(id) != nil else { return false }
        withAnimation(.snappy) { client.edit(p.id) { $0.moveButton(id, toPage: page.id, slot: slot) } }
        Haptics.press()
        return true
    }

    private func create(_ p: Profile, _ page: Page, _ slot: Int) {
        Haptics.long()
        let b = DeckButton(slot: slot, title: "Nút mới", icon: .symbol("app.dashed"))
        client.edit(p.id) { $0.addButton(b, pageID: page.id) }
        target = EditTarget(profileID: p.id, buttonID: b.id, isNew: true)
    }

    // MARK: Trang và profile

    @ViewBuilder private func pageBar(_ p: Profile) -> some View {
        let pages = p.pages(in: container), i = min(client.view.page, pages.count - 1)
        HStack(spacing: 14) {
            if pages.count > 1 {
                Button { navigate(.previousPage) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 28) }
                    .disabled(i == 0).accessibilityLabel("Trang trước").accessibilityIdentifier("page-prev")
                HStack(spacing: 6) {
                    ForEach(pages.indices, id: \.self) { k in
                        Capsule().fill(.white.opacity(k == i ? 0.9 : 0.25)).frame(width: k == i ? 16 : 6, height: 6)
                    }
                    if !pages[i].name.isEmpty { Text(pages[i].name).font(.caption2.weight(.medium)).foregroundStyle(.secondary).lineLimit(1) }
                }
                .animation(.snappy(duration: 0.2), value: i)
                .accessibilityElement(children: .ignore).accessibilityLabel("Trang \(i + 1) trên \(pages.count)").accessibilityIdentifier("page-indicator")
                Button { navigate(.nextPage) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 28) }
                    .disabled(i == pages.count - 1).accessibilityLabel("Trang sau").accessibilityIdentifier("page-next")
            }
        }
        .font(.system(size: 13, weight: .bold)).foregroundStyle(.white).frame(height: 28)
    }

    private func strip(_ p: Profile, axis: Axis.Set) -> some View {
        ScrollViewReader { proxy in
            ScrollView(axis) {
                let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
                layout {
                    ForEach(client.config.profiles) { q in
                        Button { Haptics.press(); select(q.id) } label: {
                            Image(systemName: q.symbol).font(.system(size: 18, weight: .medium))
                                .foregroundStyle(q.id == p.id ? .white : .white.opacity(0.6)).frame(width: 46, height: 46)
                                .background(q.id == p.id ? Color(hex: q.accent).opacity(0.55) : Theme.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                        .buttonStyle(PressStyle()).id(q.id)
                        .accessibilityLabel(q.name).accessibilityAddTraits(q.id == p.id ? .isSelected : []).accessibilityIdentifier("profile-\(q.name)")
                    }
                    Button { sheet = .profiles } label: {
                        Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white.opacity(0.6)).frame(width: 46, height: 46)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }.accessibilityLabel("Quản lý profile").accessibilityIdentifier("profiles")
                }
                .padding(axis == .horizontal ? .horizontal : .vertical, axis == .horizontal ? 14 : 2)
            }
            .scrollIndicators(.hidden)
            .onChange(of: p.id, initial: true) { _, id in withAnimation { proxy.scrollTo(id, anchor: .center) } }
        }
        .frame(height: axis == .horizontal ? 50 : nil)
    }

    // MARK: Hành vi

    private func select(_ id: UUID) {
        guard client.view.profileID != id || container != .root else { return }
        client.view = ViewState(profileID: id)
    }

    private func switchTo(app: String) {
        guard autoSwitch, !editing, target == nil, sheet == nil else { return }
        let a = app.lowercased()
        let match = client.config.profiles.first { p in
            guard let l = p.linkedApp?.lowercased(), !l.isEmpty else { return false }
            return a == l || a.hasPrefix(l + ".")
        }
        if let match, match.id != client.view.profileID { select(match.id) }
    }

    private func run(_ b: DeckButton, long: Bool) {
        let steps = long ? b.activeLongPress : b.activeActions
        guard !steps.isEmpty else { client.toast = "Nút này chưa có action. Bấm bút chì để sửa."; return }
        if case .running = client.runs[b.id] { client.cancel(button: b.id); return }
        if steps.allSatisfy(\.action.isNavigation) { // không cần Mac, chạy được cả khi ngoại tuyến
            for s in steps { if case .navigate(let n) = s.action { navigate(n) } }
            return
        }
        if b.needsConfirmation(longPress: long) { confirming = (b, long); return }
        client.press(b, gesture: long ? .long : .tap)
    }

    private func navigate(_ n: Navigation) {
        guard let p = profile else { return }
        let last = p.pages(in: container).count - 1
        withAnimation(.snappy(duration: 0.28)) {
            switch n {
            case .nextPage: client.view.page = min(client.view.page + 1, last)
            case .previousPage: client.view.page = max(client.view.page - 1, 0)
            case .page(let i): client.view.page = i.clamped(to: 0...last)
            case .back: if !client.view.folderPath.isEmpty { client.view = ViewState(profileID: p.id, folderPath: client.view.folderPath.dropLast()) }
            case .openFolder(let id):
                guard p.folders.contains(where: { $0.id == id }) else { client.toast = "Thư mục không còn tồn tại."; return }
                client.view = ViewState(profileID: p.id, folderPath: client.view.folderPath + [id])
            case .profile(let id):
                if client.config.profile(id) != nil { select(id) } else { client.toast = "Profile không còn tồn tại." }
            }
        }
    }
}

private struct EmptyKey: View {
    let size: CGFloat, editing: Bool, create: () -> Void
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
            .fill(.white.opacity(editing ? 0.05 : 0.025))
            .overlay {
                if editing {
                    RoundedRectangle(cornerRadius: size * 0.2, style: .continuous).strokeBorder(.white.opacity(0.18), style: .init(lineWidth: 1.5, dash: [5, 5]))
                    Image(systemName: "plus").font(.system(size: size * 0.2, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(width: size, height: size)
            .contentShape(Rectangle())
            .onTapGesture { if editing { create() } }
            .onLongPressGesture(minimumDuration: 0.5, perform: create)
            .accessibilityElement().accessibilityLabel("Ô trống").accessibilityHint("Giữ để tạo nút").accessibilityAddTraits(.isButton)
    }
}

struct CircleButton: View {
    let icon: String, label: String
    var active = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 38, height: 38).background(active ? Theme.accent : Theme.surface, in: Circle())
                .padding(3).contentShape(Rectangle()) // vùng chạm 44pt
        }
        .buttonStyle(PressStyle()).accessibilityLabel(label)
    }
}
