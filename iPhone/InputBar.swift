import DeckLinkKit
import SwiftUI
import UIKit

enum InputSheet: String, Identifiable { case speak, shortcuts, photo; var id: String { rawValue } }

/// Nói, Phím tắt và Chụp. Máy dọc là một hàng dưới lưới, máy ngang là một cột bên phải.
struct InputBar: View {
    let vertical: Bool
    @Binding var open: InputSheet?
    @Environment(DeckClient.self) private var client
    @State private var asking = false

    private var fresh: Bool { client.isOnline && client.macStatus.updateReady == true }
    private var offlineReason: String? { if case .offline(let why) = client.state { return why } else { return nil } }

    var body: some View {
        if vertical { column } else if let offlineReason { offline(offlineReason) } else {
            VStack(spacing: 6) { if fresh { update }; HStack(spacing: 10) { buttons }.padding(.horizontal, 14) }
        }
    }

    private var column: some View {
        VStack(spacing: 6) {
            if let offlineReason {
                small("Vì sao?", "wifi.exclamationmark", .orange, "offline-reason") { client.toast = offlineReason }
                small("Thử lại", "arrow.clockwise", Theme.accent, "retry") { client.reconnect() }
            } else {
                if fresh { small("Bản mới", "arrow.down.circle.fill", .green, "restart-agent") { asking = true } }
                buttons
            }
        }
        .alert("Khởi động lại DeckLink Pro trên Mac?", isPresented: $asking) {
            Button("Để sau", role: .cancel) {}
            Button("Khởi động lại") { client.restartAgent() }
        } message: { Text("Bản mới đã nằm sẵn trên Mac. Chỉ ứng dụng DeckLink Pro khởi động lại, không phải máy Mac.") }
    }

    /// Mất kết nối thì hai nút này vô dụng, nên chỗ này nói lý do và cho thử lại.
    private func offline(_ why: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange)
            Text(why).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.85)).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
            Button("Thử lại") { client.reconnect() }.font(.system(size: 13, weight: .semibold)).buttonStyle(.bordered)
        }
        .padding(.horizontal, 14).frame(minHeight: 52).background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 14).accessibilityIdentifier("offline-reason")
    }

    private var update: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(.green)
            Text("DeckLink Pro trên Mac có bản mới").font(.system(size: 12.5)).frame(maxWidth: .infinity, alignment: .leading)
            Button("Khởi động lại") { client.restartAgent() }.font(.system(size: 13, weight: .semibold)).buttonStyle(.bordered).accessibilityIdentifier("restart-agent")
        }
        .padding(.horizontal, 14).frame(minHeight: 44).background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).padding(.horizontal, 14)
    }

    @ViewBuilder private var buttons: some View {
        button("Nói", "mic.fill", .speak)
        button("Phím tắt", "command", .shortcuts)
        button("Chụp", "camera.fill", .photo)
    }

    @ViewBuilder private func button(_ title: String, _ icon: String, _ kind: InputSheet) -> some View {
        let act = {
            guard client.isOnline else { client.toast = "Đang ngoại tuyến. Hãy kết nối Mac trước."; return }
            if kind == .photo, client.macStatus.canPasteImage != true { client.toast = "Hãy thoát DeckLink Pro trên Mac rồi mở lại để dùng nút Chụp."; return }
            open = kind
        }
        if vertical { small(title, icon, Theme.accent, "input-\(kind.rawValue)", act) } else {
            Button { Haptics.press(); act() } label: {
                HStack(spacing: 8) {
                    Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.accent)
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1).fixedSize()
                }
                .frame(maxWidth: .infinity).frame(height: 44)
                .background(Theme.surface, in: Capsule()).contentShape(Capsule())
            }
            .buttonStyle(PressStyle()).accessibilityLabel(title).accessibilityIdentifier("input-\(kind.rawValue)")
        }
    }

    private func small(_ title: String, _ icon: String, _ tint: Color, _ id: String, _ act: @escaping () -> Void) -> some View {
        Button { Haptics.press(); act() } label: {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(tint).frame(height: 19)
                Text(title).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.white.opacity(0.85)).lineLimit(1).fixedSize()
            }
            .frame(width: 58, height: 44).background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle()).accessibilityLabel(title).accessibilityIdentifier(id)
    }
}

extension View {
    /// Gắn ở màn hình gốc để xoay máy không đóng bảng đang mở.
    func inputSheets(_ open: Binding<InputSheet?>) -> some View { modifier(InputSheets(open: open)) }
}

private struct InputSheets: ViewModifier {
    @Binding var open: InputSheet?
    @Environment(DeckClient.self) private var client

    private func shown(_ k: InputSheet) -> Binding<Bool> { .init(get: { open == k }, set: { if !$0, open == k { open = nil } }) }
    func body(content: Content) -> some View {
        content
            .sheet(isPresented: shown(.shortcuts)) { AppShortcutsView() }
            .sheet(isPresented: shown(.speak)) { DictationView().staysAwake() }
            .fullScreenCover(isPresented: shown(.photo)) {
                #if targetEnvironment(simulator)
                Button("Gửi ảnh thử") { open = nil; paste(Self.sample()) }.accessibilityIdentifier("photo-sample")
                #else
                CameraPicker { img in open = nil; if let img { paste(img) } }.ignoresSafeArea().staysAwake()
                #endif
            }
    }

    private func paste(_ img: UIImage) {
        guard let d = Self.jpeg(img) else { client.toast = "Không xử lý được ảnh."; return }
        client.pasteImage(d)
    }

    /// Thu nhỏ và nén: đủ nét để đọc chữ, đủ nhẹ để gửi ngay.
    static func jpeg(_ img: UIImage, maxSide: CGFloat = 2000) -> Data? {
        let k = min(1, maxSide / max(img.size.width, img.size.height, 1))
        let size = CGSize(width: floor(img.size.width * k), height: floor(img.size.height * k))
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        let small = UIGraphicsImageRenderer(size: size, format: f).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        for q in [0.8, 0.6, 0.4] { if let d = small.jpegData(compressionQuality: q), d.count <= DeckLinkInfo.maxPhotoBytes { return d } }
        return nil
    }

    #if targetEnvironment(simulator)
    static func sample() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200)).image { c in UIColor.systemTeal.setFill(); c.fill(CGRect(x: 0, y: 0, width: 300, height: 200)) }
    }
    #endif
}

struct DictationView: View {
    /// Ứng dụng cần đưa ra trước khi gõ; nil là ứng dụng đang ở phía trước.
    var into: String? = nil
    @Environment(DeckClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage("dictationLocale") private var locale = "vi-VN"
    @State private var dictation = Dictation()
    @FocusState private var typing: Bool

    @Environment(\.verticalSizeClass) private var height
    private var wide: Bool { height == .compact }
    private var trimmed: String { dictation.text.full.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            // Máy ngang: chữ bên trái, nút bên phải để bàn phím không che.
            let split = wide ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 14))
            split {
                if !wide { language }
                TextEditor(text: .init(get: { dictation.text.full }, set: { if !dictation.listening { dictation.text = DictationText($0) } }))
                    .font(.system(size: 20)).scrollContentBackground(.hidden).padding(10)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .focused($typing).accessibilityIdentifier("dictation-text")
                if wide { ScrollView { VStack(spacing: 12) { if typing { sending } else { language; tools } } }.scrollBounceBehavior(.basedOnSize).frame(width: 280) } else { tools }
            }
            .padding(wide ? 10 : 18)
            .navigationTitle(dictation.listening ? "Đang nghe…" : "Nói").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Huỷ") { dismiss() } } }
        }
        .presentationDetents([.medium, .large]).presentationBackground(Color(white: 0.09))
        .task(id: locale) { await dictation.start(locale: locale) }
        .onChange(of: typing) { _, on in if on { dictation.stop() } }
        .onChange(of: phase) { _, p in if p == .background { dictation.stop() } }
        .onDisappear { dictation.stop() }
    }

    private var language: some View {
        Picker("Ngôn ngữ", selection: $locale) { Text("Tiếng Việt").tag("vi-VN"); Text("日本語").tag("ja-JP"); Text("English").tag("en-US") }.pickerStyle(.segmented)
    }

    @ViewBuilder private var tools: some View {
        if dictation.listening {
            Label(dictation.onDevice ? "Nhận dạng ngay trên iPhone" : "Âm thanh được gửi tới Apple để nhận dạng", systemImage: dictation.onDevice ? "iphone" : "cloud")
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
        if let e = dictation.error { Text(e).font(.footnote).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading) }
        HStack(spacing: 12) {
            Button { toggle() } label: {
                Label(dictation.listening ? "Dừng" : "Nói tiếp", systemImage: dictation.listening ? "stop.fill" : "mic.fill").frame(maxWidth: .infinity, minHeight: 34)
            }.buttonStyle(.bordered).tint(dictation.listening ? .red : Theme.accent).accessibilityIdentifier("dictation-toggle")
            Button { dictation.stop(); dictation.text = DictationText() } label: { Label("Xoá", systemImage: "trash").frame(minHeight: 34) }
                .buttonStyle(.bordered).disabled(trimmed.isEmpty)
        }
        sending
    }

    private var sending: some View {
        HStack(spacing: 12) {
            Button { send(false) } label: { Text("Gõ vào Mac").frame(maxWidth: .infinity, minHeight: 38) }.buttonStyle(.bordered).accessibilityIdentifier("dictation-type")
            Button { send(true) } label: { Text("Gõ và gửi").bold().frame(maxWidth: .infinity, minHeight: 38) }.buttonStyle(.borderedProminent).accessibilityIdentifier("dictation-send")
        }.disabled(trimmed.isEmpty || !client.isOnline)
    }

    private func toggle() {
        if dictation.listening { dictation.stop() } else { typing = false; Task { await dictation.start(locale: locale) } }
    }

    private func send(_ andReturn: Bool) {
        let t = trimmed
        dictation.stop()
        if client.typeText(t, pressReturn: andReturn, into: into) { dismiss() }
    }
}

private struct CameraPicker: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(done) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(_ d: @escaping (UIImage?) -> Void) { done = d }
        func imagePickerController(_ p: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) { done(info[.originalImage] as? UIImage) }
        func imagePickerControllerDidCancel(_ p: UIImagePickerController) { done(nil) }
    }
}
