import DeckLinkKit
import SwiftUI

/// Mặt nút: màu nền, biểu tượng, tên và trạng thái chạy.
struct KeyFace: View {
    let button: DeckButton
    let frame: CGSize
    var state: RunState?
    var dimmed = false
    @Environment(DeckClient.self) private var client

    init(button: DeckButton, size: CGFloat, state: RunState? = nil) { self.init(button: button, frame: CGSize(width: size, height: size), state: state) }
    init(button: DeckButton, frame: CGSize, state: RunState? = nil, dimmed: Bool = false) {
        self.button = button; self.frame = frame; self.state = state; self.dimmed = dimmed
    }

    static func radius(_ f: CGSize) -> CGFloat { min(f.width, f.height) * 0.2 }
    private var size: CGFloat { min(frame.width, frame.height) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Self.radius(frame), style: .continuous) }
    private var accent: Color { Color(uiColor: Neon.accent(button.color)) }
    private var image: UIImage? { if case .image(let id) = button.icon { return ImageCache.image(id, client) } else { return nil } }
    private var photo: Bool { image.map { !$0.hasTransparency } ?? false }
    private var hasTitle: Bool { button.showTitle && !button.title.isEmpty }

    var body: some View {
        ZStack {
            if RGBController.shared.settings.buttonGlow, !dimmed { GlowLayer(hex: button.color, radius: Self.radius(frame)) }
            shape.fill(Color(hex: "#0A0C12"))
            if photo, let image {
                Image(uiImage: image).resizable().scaledToFill().frame(width: frame.width, height: frame.height).clipShape(shape)
                if hasTitle { LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom).clipShape(shape) }
            } else {
                shape.fill(LinearGradient(colors: [accent.opacity(0.30), accent.opacity(0.09)], startPoint: .top, endPoint: .bottom))
            }
            VStack(spacing: size * 0.06) {
                if photo { Spacer(minLength: 0) } else { glyph.foregroundStyle(LinearGradient(colors: [.white, accent.mix(.white, 0.45)], startPoint: .top, endPoint: .bottom)) }
                if hasTitle {
                    Text(button.title)
                        .font(.system(size: min(max(size * 0.118, 10), 16), weight: .semibold))
                        .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                }
            }
            .foregroundStyle(.white)
            .padding(size * 0.07)
            shape.strokeBorder(LinearGradient(colors: [accent, accent.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
            overlay
        }
        .frame(width: frame.width, height: frame.height)
        .opacity(dimmed ? 0.45 : 1)
        .contentShape(shape)
    }

    @ViewBuilder private var glyph: some View {
        let g = size * (hasTitle ? 0.3 : 0.42)
        switch button.icon {
        case .symbol(let n): Image(systemName: n).font(.system(size: g * 0.86, weight: .medium)).frame(height: g)
        case .emoji(let e): Text(e).font(.system(size: g)).frame(height: g)
        case .image:
            if let image { Image(uiImage: image).resizable().scaledToFit().frame(height: g * 1.35) }
            else { ProgressView().frame(height: g) }
        case .none: EmptyView()
        }
    }

    @ViewBuilder private var overlay: some View {
        switch state {
        case .running(let i, let n):
            shape.strokeBorder(Theme.accent, lineWidth: 2.5)
            badge { HStack(spacing: 3) { Image(systemName: "stop.fill"); Text("\(i)/\(n)").monospacedDigit() } }
        case .waitingApproval:
            shape.strokeBorder(.orange, lineWidth: 2.5)
            badge { Text("Duyệt trên Mac") }
        case .done: shape.strokeBorder(.green, lineWidth: 2.5)
        case .failed:
            shape.strokeBorder(.red, lineWidth: 2.5)
            badge { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow) }
        case .cancelled: badge { Text("Đã dừng") }
        case nil:
            if !button.activeLongPress.isEmpty {
                Circle().fill(.white.opacity(0.55)).frame(width: 5, height: 5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(size * 0.1)
            }
        }
    }

    private func badge<V: View>(@ViewBuilder _ v: () -> V) -> some View {
        v().font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(.black.opacity(0.72), in: Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(5)
    }

    var accessibilityState: String {
        switch state {
        case .running: "Đang chạy"
        case .waitingApproval: "Chờ duyệt trên Mac"
        case .done: "Xong"
        case .failed(let m): "Lỗi: \(m)"
        case .cancelled: "Đã dừng"
        case nil: ""
        }
    }
}

struct PressStyle: ButtonStyle {
    var onPress: (Bool) -> Void = { _ in }
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .brightness(c.isPressed ? 0.12 : 0)
            .scaleEffect(c.isPressed ? 0.93 : 1)
            .animation(c.isPressed ? .easeOut(duration: 0.04) : .spring(duration: 0.25, bounce: 0.35), value: c.isPressed)
            .onChange(of: c.isPressed) { _, p in onPress(p) }
    }
}

/// Nút ở chế độ sử dụng: chạm, giữ, hoặc giữ phím trên Mac.
struct LiveKey: View {
    let button: DeckButton
    let frame: CGSize
    var owner: UUID?
    let run: (Bool) -> Void // true = giữ lâu
    @Environment(DeckClient.self) private var client
    @State private var longTask: Task<Void, Never>?
    @State private var consumed = false

    private var isLocal: Bool { let a = button.activeActions; return !a.isEmpty && a.allSatisfy(\.action.isNavigation) }

    var body: some View {
        let face = KeyFace(button: button, frame: frame, state: client.runs[button.id], dimmed: !client.isOnline && !isLocal)
        Button {
            if consumed { consumed = false; return }
            if button.holdHotkey == nil { run(false) }
        } label: { face }
        .buttonStyle(NeonPressStyle(hex: button.color, radius: KeyFace.radius(frame)) { down in down ? began() : ended() })
        .onDisappear { ended() }
        .accessibilityLabel(button.title.isEmpty ? "Nút" : button.title)
        .accessibilityValue(face.accessibilityState)
        .accessibilityIdentifier("key-\(button.title)")
        .accessibilityAction(named: "Giữ") { if !button.activeLongPress.isEmpty { run(true) } }
    }

    private func began() {
        Haptics.press()
        consumed = false
        if button.holdHotkey != nil { client.press(button, gesture: .down, in: owner) }
        RGBController.shared.pulse()
        guard !button.activeLongPress.isEmpty else { return }
        longTask = Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            consumed = true
            Haptics.long()
            run(true)
        }
    }
    private func ended() {
        longTask?.cancel()
        longTask = nil
        if button.holdHotkey != nil, client.isOnline { client.press(button, gesture: .up, in: owner) }
    }
}
