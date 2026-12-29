import DeckLinkKit
import SwiftUI
import UIKit

/// Hai nút Nói và Chụp: đưa giọng nói và ảnh từ iPhone vào ứng dụng đang ở phía trước trên Mac.
struct InputBar: View {
    let compact: Bool
    @Environment(DeckClient.self) private var client
    @State private var speaking = false
    @State private var shooting = false
    @State private var shortcuts = false

    var body: some View {
        if case .offline(let why) = client.state, !compact { offline(why) } else {
            VStack(spacing: 6) { if !compact, client.isOnline, client.macStatus.updateReady == true { update }; buttons }
        }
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

    private var buttons: some View {
        HStack(spacing: 10) {
            button("Nói", "mic.fill", "speak") { speaking = true }
            button("Phím tắt", "command", "shortcuts") { shortcuts = true }
            button("Chụp", "camera.fill", "photo") {
                if client.macStatus.canPasteImage == true { shooting = true }
                else { client.toast = "Hãy thoát DeckLink Pro trên Mac rồi mở lại để dùng nút Chụp." }
            }
        }
        .padding(.horizontal, compact ? 0 : 14)
        .sheet(isPresented: $shortcuts) { AppShortcutsView() }
        .sheet(isPresented: $speaking) { DictationView() }
        .fullScreenCover(isPresented: $shooting) {
            #if targetEnvironment(simulator)
            Button("Gửi ảnh thử") { shooting = false; paste(Self.sample()) }.accessibilityIdentifier("photo-sample")
            #else
            CameraPicker { img in shooting = false; if let img { paste(img) } }.ignoresSafeArea()
            #endif
        }
    }

    private func button(_ title: String, _ icon: String, _ id: String, _ act: @escaping () -> Void) -> some View {
        Button {
            guard client.isOnline else { client.toast = "Đang ngoại tuyến. Hãy kết nối Mac trước."; return }
            Haptics.press(); act()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.accent)
                if !compact { Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1).fixedSize() }
            }
            .frame(maxWidth: compact ? 46 : .infinity).frame(width: compact ? 46 : nil, height: compact ? 36 : 44)
            .background(Theme.surface, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(PressStyle()).accessibilityLabel(title).accessibilityIdentifier("input-\(id)")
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

    private var trimmed: String { dictation.text.full.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Picker("Ngôn ngữ", selection: $locale) { Text("Tiếng Việt").tag("vi-VN"); Text("日本語").tag("ja-JP"); Text("English").tag("en-US") }
                    .pickerStyle(.segmented)
                TextEditor(text: .init(get: { dictation.text.full }, set: { if !dictation.listening { dictation.text = DictationText($0) } }))
                    .font(.system(size: 20)).scrollContentBackground(.hidden).padding(10)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .focused($typing).accessibilityIdentifier("dictation-text")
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
                HStack(spacing: 12) {
                    Button { send(false) } label: { Text("Gõ vào Mac").frame(maxWidth: .infinity, minHeight: 38) }.buttonStyle(.bordered).accessibilityIdentifier("dictation-type")
                    Button { send(true) } label: { Text("Gõ và gửi").bold().frame(maxWidth: .infinity, minHeight: 38) }.buttonStyle(.borderedProminent).accessibilityIdentifier("dictation-send")
                }.disabled(trimmed.isEmpty || !client.isOnline)
            }
            .padding(18)
            .navigationTitle(dictation.listening ? "Đang nghe…" : "Nói").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Huỷ") { dismiss() } } }
        }
        .presentationDetents([.medium, .large]).presentationBackground(Color(white: 0.09))
        .task(id: locale) { await dictation.start(locale: locale) }
        .onChange(of: typing) { _, on in if on { dictation.stop() } }
        .onChange(of: phase) { _, p in if p == .background { dictation.stop() } }
        .onDisappear { dictation.stop() }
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
