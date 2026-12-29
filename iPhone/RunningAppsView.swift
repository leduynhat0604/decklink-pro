import DeckLinkKit
import SwiftUI

/// Các ứng dụng đang mở trên Mac, giống những biểu tượng có dấu chấm trên Dock. Chạm để chuyển sang.
struct RunningAppsView: View {
    @Environment(DeckClient.self) private var client
    @Environment(\.scenePhase) private var phase
    /// Ứng dụng vừa chạm, tô sáng ngay trong lúc chờ Mac báo lại.
    @State private var tapped: String?

    private var watching: Bool { client.isOnline && phase == .active }

    var body: some View {
        let apps = client.runningApps
        Group {
            if !client.isOnline {
                ContentUnavailableView("Chưa kết nối Mac", systemImage: "wifi.slash", description: Text("Danh sách ứng dụng đang mở được lấy trực tiếp từ Mac."))
            } else if apps.isEmpty {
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
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Đang mở trên Mac").font(.system(size: 17, weight: .bold)).accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(w), spacing: gap), count: cols), spacing: gap) {
                        ForEach(apps) { a in tile(a, on: tapped.map { $0 == a.path } ?? client.isFront(a), w: w) }
                    }
                }.padding(20)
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
