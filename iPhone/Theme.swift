import DeckLinkKit
import SwiftUI
import UIKit

enum Theme {
    static let base = Color(hex: "#0B0C0F")
    static let accent = Color(hex: "#4C8DFF")
    static let surface = Color.white.opacity(0.07)

    static let palette = ["#24272E", "#3A3F4A", "#1F4E8C", "#2F6FE0", "#17616B", "#1E9AA8", "#1E6B45", "#2FA866", "#8A5A12", "#D98A1F",
                          "#8A2A2A", "#D64545", "#8A2F5E", "#D9508F", "#54368C", "#8A5BE0", "#5B4636", "#E8E8EC"]
}

extension Color {
    init(hex: String) {
        let (r, g, b) = Self.components(hex)
        self.init(.sRGB, red: r, green: g, blue: b)
    }
    static func components(_ hex: String) -> (Double, Double, Double) {
        let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x24272E
        return (Double(v >> 16 & 255) / 255, Double(v >> 8 & 255) / 255, Double(v & 255) / 255)
    }
    /// Nền sáng cần chữ tối để đủ tương phản.
    static func isLight(_ hex: String) -> Bool {
        let (r, g, b) = components(hex)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.6
    }
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: nil)
        func c(_ x: CGFloat) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", c(r), c(g), c(b))
    }
}

@MainActor
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let note = UINotificationFeedbackGenerator()
    private static var on: Bool { UserDefaults.standard.object(forKey: "haptics") as? Bool ?? true }
    static func press() { if on { light.impactOccurred(); light.prepare() } }
    static func long() { if on { rigid.impactOccurred() } }
    static func result(_ ok: Bool) { if on, !ok { note.notificationOccurred(.error) } }
}

@MainActor
enum ImageCache {
    private static let cache = NSCache<NSString, UIImage>()
    static func image(_ id: String, _ client: DeckClient) -> UIImage? {
        _ = client.assetsRevision // vẽ lại khi ảnh từ Mac về tới
        if let i = cache.object(forKey: id as NSString) { return i }
        guard let d = client.asset(id), let i = UIImage(data: d)?.preparingForDisplay() else { return nil }
        cache.setObject(i, forKey: id as NSString)
        return i
    }
}

extension UIImage {
    var hasTransparency: Bool {
        switch cgImage?.alphaInfo { case .none?, .noneSkipFirst?, .noneSkipLast?: return false; default: return true }
    }
    /// Cắt vuông giữa ảnh, dùng cho nút.
    func squareJPEG(_ side: CGFloat) -> Data? {
        let k = side / min(size.width, size.height)
        return drawn(CGSize(width: side, height: side), CGSize(width: size.width * k, height: size.height * k)).jpegData(compressionQuality: 0.85)
    }
    func fittedJPEG(_ maxSide: CGFloat) -> Data? {
        let k = min(1, maxSide / max(size.width, size.height)), s = CGSize(width: size.width * k, height: size.height * k)
        return drawn(s, s).jpegData(compressionQuality: 0.75)
    }
    private func drawn(_ canvas: CGSize, _ s: CGSize) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = true
        return UIGraphicsImageRenderer(size: canvas, format: f).image { _ in
            draw(in: CGRect(x: (canvas.width - s.width) / 2, y: (canvas.height - s.height) / 2, width: s.width, height: s.height))
        }
    }
}

struct ProfileBackground: View {
    let profile: Profile
    @Environment(DeckClient.self) private var client
    var body: some View {
        ZStack {
            Color(hex: profile.background.color)
            switch profile.background.style {
            case .plain: EmptyView()
            case .glow:
                LinearGradient(colors: [Color(hex: profile.accent).opacity(0.22), .clear], startPoint: .top, endPoint: .center)
            case .image:
                if let id = profile.background.asset, let img = ImageCache.image(id, client) {
                    Color.clear.overlay { Image(uiImage: img).resizable().scaledToFill() }.clipped().overlay(Color.black.opacity(0.35))
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
