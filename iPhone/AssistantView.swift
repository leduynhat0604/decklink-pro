import DeckLinkKit
import SwiftUI

/// Tab Trợ lý: giờ, thời tiết, tình trạng Mac, lưu lượng AI và màn hình Claude thu nhỏ.
struct AssistantView: View {
    @Environment(DeckClient.self) private var client
    @Environment(\.scenePhase) private var phase
    @State private var weather = Weather()
    @State private var showClaude = false
    @State private var oldMac = false
    private static let vi = Locale(identifier: "vi_VN")

    var body: some View {
        GeometryReader { g in
            let wide = g.size.width > g.size.height
            ScrollView {
                if wide {
                    HStack(alignment: .top, spacing: 14) { VStack(spacing: 14) { clock; claude }; VStack(spacing: 14) { usage; mac } }.padding(16)
                } else { VStack(spacing: 14) { clock; claude; usage; mac }.padding(16) }
            }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled { weather.refresh(); try? await Task.sleep(for: .seconds(60)) }
        }
        .task(id: client.isOnline && phase == .active) {
            guard client.isOnline, phase == .active else { return }
            let t = Date()
            while !Task.isCancelled {
                client.requestMacInfo()
                try? await Task.sleep(for: .seconds(3))
                oldMac = client.macInfo == nil && Date().timeIntervalSince(t) > 5
            }
        }
        .fullScreenCover(isPresented: $showClaude) { ClaudeScreenView() }
    }

    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12, content: c).padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
    private func title(_ s: String) -> some View { Text(s).font(.system(size: 15, weight: .bold)).accessibilityAddTraits(.isHeader) }

    // MARK: Giờ và thời tiết

    private var clock: some View {
        card {
            HStack(alignment: .top) {
                TimelineView(.everyMinute) { c in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute()).font(.system(size: 56, weight: .semibold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                        Text(c.date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Self.vi))).font(.system(size: 14)).foregroundStyle(.white.opacity(0.7))
                    }
                }.accessibilityIdentifier("assistant-clock")
                Spacer(minLength: 8)
                if let w = weather.now {
                    let look = Weather.look(w.code, day: w.day)
                    VStack(alignment: .trailing, spacing: 3) {
                        HStack(spacing: 6) { Image(systemName: look.1).symbolRenderingMode(.multicolor); Text("\(Int(w.temperature.rounded()))°") }.font(.system(size: 34, weight: .semibold, design: .rounded))
                        Text(look.0).font(.system(size: 13, weight: .medium))
                        if let h = w.high, let l = w.low { Text("Cao \(Int(h.rounded()))° · Thấp \(Int(l.rounded()))°").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)) }
                        if let p = weather.place { Text(p).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)) }
                    }.accessibilityElement(children: .combine).accessibilityIdentifier("assistant-weather")
                } else if weather.needsPermission {
                    Button { weather.allow() } label: { Label("Bật thời tiết", systemImage: "location.fill").font(.system(size: 13, weight: .semibold)) }.buttonStyle(.bordered).accessibilityIdentifier("weather-allow")
                } else if weather.problem == nil { ProgressView() }
            }
            if weather.now == nil, let p = weather.problem { Text(p).font(.system(size: 12.5)).foregroundStyle(.orange) }
            if weather.now != nil { Link("Dữ liệu: Open-Meteo.com", destination: URL(string: "https://open-meteo.com/")!).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5)) }
        }
    }

    // MARK: Claude

    private var claude: some View {
        Button { Haptics.press(); showClaude = true } label: {
            card {
                HStack(spacing: 14) {
                    Image(systemName: "macwindow").font(.system(size: 26, weight: .medium)).foregroundStyle(Theme.accent).frame(width: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Mở màn hình Claude").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                        Text("Xem Claude trên Mac đang làm gì, chạm để điều khiển và nói với nó").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(.white.opacity(0.4))
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(PressStyle()).disabled(!client.isOnline || oldMac).opacity(client.isOnline && !oldMac ? 1 : 0.45).accessibilityIdentifier("open-claude")
    }

    // MARK: Lưu lượng

    private var missing: String? {
        if !client.isOnline { return "Chưa kết nối Mac." }
        if oldMac { return "Hãy thoát DeckLink Pro trên Mac rồi mở lại để dùng bản mới." }
        return nil
    }

    private var usage: some View {
        card {
            title("Lưu lượng còn lại")
            if let missing { note(missing) } else if let i = client.macInfo {
                let now = Date().timeIntervalSince1970
                ForEach(["Claude", "Codex"], id: \.self) { s in
                    let list = i.usage.filter { $0.service == s }
                    if list.isEmpty { note("\(s == "Codex" ? "Codex (GPT)" : s): chưa có số liệu trên Mac.") }
                    ForEach(list) { limit($0, now) }
                }
                note("ChatGPT không ghi lưu lượng trò chuyện trên Mac nên chưa hiện được.")
            } else { ProgressView() }
        }.accessibilityIdentifier("assistant-usage")
    }

    private func limit(_ u: UsageLimit, _ now: Double) -> some View {
        let left = max(0, min(100, 100 - u.usedPercent)), old = u.isExpired(now: now)
        // Claude chỉ thỉnh thoảng ghi số này và nó đổi theo mọi thiết bị, nên quá một giờ thì không coi là số hiện tại.
        let stale = !old && u.resetsAt == nil && now - u.measuredAt > 3600, dim = old || stale
        let span = switch u.windowMinutes { case 300: "5 giờ"; case 10080: "tuần"; case 40000...46000: "tháng"; default: "\(u.windowMinutes / 60) giờ" }
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("\(u.service == "Codex" ? "Codex (GPT)" : u.service) · \(span)").font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(old ? "Chưa có số mới" : stale ? "Số cũ: \(Int(left.rounded()))%" : "Còn \(Int(left.rounded()))%").font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(dim ? .white.opacity(0.5) : left < 15 ? .orange : .white)
            }
            GeometryReader { g in
                Capsule().fill(.white.opacity(0.12)).overlay(alignment: .leading) { if !old { Capsule().fill(stale ? Color.white.opacity(0.3) : left < 15 ? Color.orange : Theme.accent).frame(width: g.size.width * left / 100) } }
            }.frame(height: 6)
            HStack {
                Text("Ghi lúc \(day(u.measuredAt))")
                Spacer()
                if let r = u.resetsAt, !old { Text("Làm mới \(day(r))") }
            }.font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
        }.accessibilityElement(children: .combine)
    }
    private func day(_ t: Double) -> String {
        let d = Date(timeIntervalSince1970: t), hm = d.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        return Calendar.current.isDateInToday(d) ? hm : hm + " " + d.formatted(.dateTime.day().month(.defaultDigits).locale(Self.vi))
    }
    private func note(_ s: String) -> some View { Text(s).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.65)) }

    // MARK: Mac

    private var mac: some View {
        card {
            title(client.mac?.name ?? "Mac")
            if let missing { note(missing) } else if let i = client.macInfo {
                HStack { stat("CPU", i.cpuPercent.map { "\(Int($0.rounded()))%" }); stat("Bộ nhớ", i.memoryPercent.map { "\(Int($0.rounded()))%" }); stat("Nhiệt độ chip", i.chipTemperature.map { "\(Int($0.rounded()))°C" }) }
            } else { ProgressView() }
        }.accessibilityIdentifier("assistant-mac")
    }
    private func stat(_ t: String, _ v: String?) -> some View {
        VStack(spacing: 3) { Text(v ?? "—").font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit(); Text(t).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.65)) }
            .frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }
}

/// Cửa sổ Claude trên Mac, truyền trực tiếp. Chạm là bấm, vuốt là cuộn, chụm để phóng to.
struct ClaudeScreenView: View {
    static let app = "com.anthropic.claudefordesktop"
    @Environment(DeckClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage("claudeFit") private var fit = true
    @State private var speaking = false
    @State private var zoom: CGFloat = 1
    @State private var pinch: CGFloat = 1
    @State private var anchor = UnitPoint.center
    @State private var lastY: CGFloat?
    @State private var dot: CGPoint?

    private var live: Bool { client.isOnline && phase == .active }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button { dismiss() } label: { Image(systemName: "chevron.down").frame(width: 40, height: 36) }.accessibilityLabel("Đóng").accessibilityIdentifier("claude-close")
                Text("Claude trên Mac").font(.headline)
                Spacer()
                if zoom > 1 { Button("Thu lại") { zoom = 1 }.font(.footnote.bold()) }
                Toggle(isOn: $fit) { Image(systemName: "rectangle.portrait") }.toggleStyle(.button).accessibilityLabel("Thu cửa sổ Claude về khổ dọc")
            }.padding(.horizontal, 14).padding(.top, 10)
            screen.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 10) {
                Button { client.screen(.escape) } label: { Text("Esc").frame(width: 48, height: 40) }.buttonStyle(.bordered)
                Button { Haptics.press(); speaking = true } label: { Label("Nói hoặc gõ cho Claude", systemImage: "mic.fill").frame(maxWidth: .infinity, minHeight: 40) }
                    .buttonStyle(.borderedProminent).disabled(!client.isOnline).accessibilityIdentifier("claude-speak")
            }.padding(.horizontal, 14).padding(.bottom, 10)
        }
        .background(Color.black.ignoresSafeArea()).preferredColorScheme(.dark).statusBarHidden()
        .sheet(isPresented: $speaking) { DictationView(into: Self.app) }
        .onChange(of: live, initial: true) { _, on in if on { client.screen(.start(fit: fit)) } }
        .onChange(of: fit) { client.screen(.start(fit: fit)) }
        .onDisappear { client.screen(.stop) }
    }

    @ViewBuilder private var screen: some View {
        if !client.isOnline {
            ContentUnavailableView("Mất kết nối Mac", systemImage: "wifi.slash", description: Text("Hình sẽ hiện lại khi nối được."))
        } else if let why = client.screenProblem {
            VStack(spacing: 14) {
                ContentUnavailableView("Chưa xem được Claude", systemImage: "rectangle.dashed", description: Text(why)).fixedSize(horizontal: false, vertical: true)
                Button("Thử lại") { client.screen(.start(fit: fit)) }.buttonStyle(.bordered)
            }.accessibilityIdentifier("claude-problem")
        } else if let d = client.screenFrame, let img = UIImage(data: d) {
            GeometryReader { g in
                let k = min(g.size.width / img.size.width, g.size.height / img.size.height), w = img.size.width * k, h = img.size.height * k
                Image(uiImage: img).resizable().interpolation(.high).frame(width: w, height: h)
                    .overlay { if let dot { Circle().fill(Theme.accent.opacity(0.5)).frame(width: 26, height: 26).position(dot).allowsHitTesting(false) } }
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { t in
                        Haptics.press()
                        client.screen(.tap(x: t.location.x / w, y: t.location.y / h))
                        dot = t.location
                        Task { try? await Task.sleep(for: .milliseconds(250)); dot = nil }
                    })
                    .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { v in
                        let y = v.translation.height, dy = y - (lastY ?? 0)
                        guard pinch == 1, abs(dy) >= 4 else { return }
                        lastY = y
                        client.screen(.scroll(x: min(1, max(0, v.startLocation.x / w)), y: min(1, max(0, v.startLocation.y / h)), dy: dy * 2.5))
                    }.onEnded { _ in lastY = nil })
                    .simultaneousGesture(MagnifyGesture().onChanged { if zoom == 1 { anchor = $0.startAnchor }; pinch = $0.magnification }.onEnded { zoom = min(4, max(1, zoom * $0.magnification)); pinch = 1 })
                    .scaleEffect(max(1, zoom * pinch), anchor: anchor)
                    .frame(width: g.size.width, height: g.size.height)
            }.clipped().accessibilityElement().accessibilityLabel("Màn hình Claude").accessibilityIdentifier("claude-frame")
        } else { ProgressView("Đang mở màn hình Claude…") }
    }
}
