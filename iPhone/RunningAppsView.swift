import DeckLinkKit
import SwiftUI

/// Mọi ứng dụng cài trên Mac: đang mở, hay dùng, rồi tất cả. Danh sách do Mac gửi nên app mới cài tự hiện ra. Chạm để mở hoặc chuyển sang.
struct RunningAppsView: View {
    @Environment(DeckClient.self) private var client
    @Environment(\.scenePhase) private var phase
    /// Ứng dụng vừa chạm, tô sáng ngay trong lúc chờ Mac báo lại.
    @State private var tapped: String?
    @State private var query = ""

    private var watching: Bool { client.isOnline && phase == .active }

    var body: some View {
        let apps = client.runningApps
        Group {
            if !client.isOnline {
                ContentUnavailableView("Chưa kết nối Mac", systemImage: "wifi.slash", description: Text("Danh sách ứng dụng đang mở được lấy trực tiếp từ Mac."))
            } else if client.apps.isEmpty {
                ProgressView("Đang lấy danh sách từ Mac…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { grid(apps) }
        }
        .task(id: watching) {
            guard watching else { return }
            while !Task.isCancelled { client.requestApps(); try? await Task.sleep(for: .seconds(2)) }
        }
        .onChange(of: client.macStatus.frontApp) { client.requestApps() }
        .onChange(of: client.apps) { tapped = nil }
    }

    private func grid(_ apps: [AppInfo]) -> some View {
        GeometryReader { g in
            let wide = g.size.width > g.size.height, cols = wide ? 6 : 3, gap: CGFloat = 12
            let w = floor((g.size.width - 40 - gap * CGFloat(cols - 1)) / CGFloat(cols))
            let found = client.apps.filter { $0.name.localizedStandardContains(query) || $0.bundleID.localizedStandardContains(query) }
            let often = client.frequentApps.filter { !$0.running }.prefix(cols * 3)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Tìm trong \(client.apps.count) ứng dụng", text: $query).autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityIdentifier("app-search")
                        if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.foregroundStyle(.secondary).accessibilityLabel("Xoá") }
                    }.padding(12).background(Theme.surface, in: Capsule())
                    if query.isEmpty {
                        section("Đang mở", apps, w, cols, gap)
                        section("Hay dùng", Array(often), w, cols, gap)
                        section("Tất cả", client.apps, w, cols, gap)
                    } else if found.isEmpty { Text("Không có ứng dụng nào khớp.").foregroundStyle(.secondary) }
                    else { section("Kết quả", found, w, cols, gap) }
                }.padding(20)
            }.scrollDismissesKeyboard(.immediately)
        }
    }

    @ViewBuilder private func section(_ t: String, _ list: [AppInfo], _ w: CGFloat, _ cols: Int, _ gap: CGFloat) -> some View {
        if !list.isEmpty {
            Text(t).font(.system(size: 17, weight: .bold)).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(w), spacing: gap), count: cols), spacing: gap) {
                ForEach(list) { a in tile(a, on: tapped.map { $0 == a.path } ?? client.isFront(a), w: w).id(t + a.path) }
            }
        }
    }

    private func tile(_ a: AppInfo, on: Bool, w: CGFloat) -> some View {
        Button { Haptics.press(); tapped = a.path; client.switchTo(a) } label: {
            VStack(spacing: 8) {
                AppIconView(path: a.path, size: w * 0.52)
                Text(a.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(on ? .white : .white.opacity(0.7)).lineLimit(1).padding(.horizontal, 6)
            }
            .frame(width: w, height: w)
            .background(on ? Theme.accent.opacity(0.25) : Theme.surface, in: RoundedRectangle(cornerRadius: w * 0.2, style: .continuous))
            .overlay { if on { RoundedRectangle(cornerRadius: w * 0.2, style: .continuous).strokeBorder(Theme.accent, lineWidth: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(a.name).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("running-\(a.name)")
    }
}
