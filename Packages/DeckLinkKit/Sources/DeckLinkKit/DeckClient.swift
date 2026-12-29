import CryptoKit
import Foundation
import Network
import Observation

public struct PairedMac: Codable, Equatable, Sendable {
    public var serverID: String
    public var name: String
    public var host: String?
    public var port: UInt16
    /// Người dùng đã nhập IP thủ công: luôn thử địa chỉ này trước.
    public var manual: Bool
}

public struct DiscoveredMac: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let endpoint: NWEndpoint
}

public enum LinkState: Equatable, Sendable {
    case unpaired, connecting, online
    case offline(String)
    case rejected(String)
}

/// Toàn bộ logic phía iPhone: tìm Mac, ghép đôi, kết nối, tự nối lại, đồng bộ cấu hình và gửi lệnh.
@MainActor
@Observable
public final class DeckClient {
    // Trạng thái hiển thị
    public private(set) var state: LinkState = .unpaired
    public private(set) var mac: PairedMac?
    public private(set) var discovered: [DiscoveredMac] = []
    public private(set) var macStatus = MacStatus()
    public private(set) var agentVersion = ""
    public private(set) var replica = ConfigReplica()
    public private(set) var runs: [UUID: RunState] = [:]      // theo mã nút (hoặc mã lần chạy thử)
    public private(set) var latencyMs: [Double] = []
    public private(set) var reconnects = 0
    public private(set) var events: [String] = []
    public private(set) var apps: [AppInfo] = []
    public private(set) var appIcons: [String: Data] = [:]
    public private(set) var shortcuts: [String] = []
    public private(set) var backups: [BackupInfo] = []
    public private(set) var recording = false
    public private(set) var assetsRevision = 0
    public private(set) var browserDenied = false
    public var view = ViewState() { didSet { if view != oldValue { viewChanged() } } }
    public var toast: String?

    @ObservationIgnored public var onNavigate: ((Navigation) -> Void)?
    @ObservationIgnored public var onRunFinished: ((Bool) -> Void)?
    @ObservationIgnored public var onFrontApp: ((String) -> Void)?
    @ObservationIgnored private var onRecorded: ((Hotkey?) -> Void)?

    public var config: DeckConfig { replica.config }
    public var isOnline: Bool { state == .online }

    // Nội bộ
    private let directory: URL
    private let secrets: SecretStore
    public let deviceID: String
    public let deviceName: String
    private let model: String
    private let appVersion: String
    @ObservationIgnored private var peer: WebSocketPeer?
    @ObservationIgnored private var channel: SecureChannel?
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var pushTask: Task<Void, Never>?
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private var active = false
    @ObservationIgnored private var clockOffset: Double = 0
    @ObservationIgnored private var bestRTT = Double.infinity
    @ObservationIgnored private var lastHeard = Date()
    @ObservationIgnored private var inFlight: [UUID: Profile] = [:]
    @ObservationIgnored private var runOwner: [UUID: UUID] = [:]
    @ObservationIgnored private var requestedAssets: Set<String> = []
    @ObservationIgnored private var everConnected = false

    public init(directory: URL, secrets: SecretStore, deviceName: String, model: String, appVersion: String) {
        self.directory = directory
        self.secrets = secrets
        self.deviceName = String(deviceName.prefix(60))
        self.model = model
        self.appVersion = appVersion
        try? FileManager.default.createDirectory(at: directory.appendingPathComponent("assets"), withIntermediateDirectories: true)
        if let d = secrets.read("device-id"), let s = String(data: d, encoding: .utf8) {
            deviceID = s
        } else {
            deviceID = UUID().uuidString
            try? secrets.write(Data(deviceID.utf8), "device-id")
        }
        if let d = try? Data(contentsOf: directory.appendingPathComponent("replica.json")),
           let r = try? Wire.decode(ConfigReplica.self, d) { replica = r }
        if let d = try? Data(contentsOf: directory.appendingPathComponent("mac.json")),
           let m = try? Wire.decode(PairedMac.self, d), secrets.read("key-" + m.serverID) != nil {
            mac = m
            if let h = m.host, !m.manual, !WebSocketPeer.isReusable(h) { mac?.host = nil } // địa chỉ cáp do bản cũ lưu
            state = .offline("Chưa kết nối")
        }
        if let old = try? String(contentsOf: directory.appendingPathComponent("events.log"), encoding: .utf8) {
            events = old.split(separator: "\n").suffix(120).map(String.init) + ["--- mở app ---"]
        }
        if let d = try? Data(contentsOf: directory.appendingPathComponent("view.json")),
           let v = try? Wire.decode(ViewState.self, d) { view = v }
        view = view.validated(in: config)
    }

    // MARK: Vòng đời

    /// Gọi khi ứng dụng lên nền trước.
    public func start() {
        guard !active else { return }
        active = true
        startBrowser()
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            MainActor.assumeIsolated {
                guard let self, self.active else { return }
                self.log("Mạng: \(path.status) qua \(path.availableInterfaces.map(\.name).joined(separator: ","))")
                guard path.status == .satisfied, self.peer == nil else { return }
                self.attempt = 0
                self.connectNow()
            }
        }
        m.start(queue: .main)
        monitor = m
        attempt = 0
        connectNow()
    }

    /// Gọi khi ứng dụng xuống nền: đóng kết nối chủ động để không lệnh nào bị gửi muộn.
    public func stop() {
        active = false
        retry?.cancel()
        browser?.cancel(); browser = nil
        monitor?.cancel(); monitor = nil
        persistNow()
        if let p = peer { p.close("Ứng dụng đã xuống nền") }
    }

    private func startBrowser() {
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: DeckLinkInfo.bonjourType, domain: nil), using: .tcp)
        b.stateUpdateHandler = { [weak self] s in
            MainActor.assumeIsolated {
                guard let self else { return }
                if case .waiting(let e) = s { self.browserDenied = true; self.log("Chưa tìm được Mac: \(WebSocketPeer.describe(e))") }
                if case .ready = s { self.browserDenied = false }
                if case .failed(let e) = s {
                    self.log("Tìm Mac lỗi: \(WebSocketPeer.describe(e))")
                    self.browser?.cancel()
                    self.browser = nil
                    Task { try? await Task.sleep(for: .seconds(2)); if self.active, self.browser == nil { self.startBrowser() } }
                }
            }
        }
        b.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.log("Bonjour: " + results.map { "\($0.endpoint) [\($0.interfaces.map(\.name).joined(separator: ","))]" }.joined(separator: "; "))
                self.discovered = results.compactMap { r in
                    guard case .service(let name, _, _, _) = r.endpoint else { return nil }
                    var id = name
                    if case .bonjour(let txt) = r.metadata, let v = txt["id"] { id = v }
                    return DiscoveredMac(id: id, name: name, endpoint: r.endpoint)
                }.sorted { $0.name < $1.name }
                if self.active, self.peer == nil, self.discovered.contains(where: { $0.id == self.mac?.serverID }) {
                    self.attempt = 0 // vừa thấy Mac: thử lại từ đường ưu tiên (Wi-Fi)
                    self.connectNow()
                }
            }
        }
        b.start(queue: .main)
        browser = b
    }

    public func log(_ s: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        events.append("\(f.string(from: Date()))  \(s)")
        if events.count > 200 { events.removeFirst(events.count - 200) }
        try? Data(events.joined(separator: "\n").utf8).write(to: directory.appendingPathComponent("events.log"))
    }

    // MARK: Kết nối

    public func reconnect() {
        attempt = 0
        if let p = peer { p.close("Kết nối lại theo yêu cầu") }
        connectNow()
    }

    /// Các đường tới Mac theo thứ tự thử. Khi cắm cáp, Bonjour còn trả về đường mạng USB vốn chập chờn,
    /// nên trên máy thật luôn thử Wi-Fi trước rồi mới tới đường bất kỳ.
    private func candidates(_ m: PairedMac) -> [(endpoint: NWEndpoint, wifiOnly: Bool)] {
        var list: [NWEndpoint] = []
        if let d = discovered.first(where: { $0.id == m.serverID }) { list.append(d.endpoint) }
        if let h = m.host, WebSocketPeer.isReusable(h), let port = NWEndpoint.Port(rawValue: m.port) {
            let direct = NWEndpoint.hostPort(host: .init(h), port: port)
            m.manual ? list.insert(direct, at: 0) : list.append(direct)
        }
        #if os(iOS) && !targetEnvironment(simulator)
        return list.map { ($0, true) } + list.map { ($0, false) }
        #else
        return list.map { ($0, false) }
        #endif
    }

    private func connectNow() {
        retry?.cancel()
        guard active, peer == nil, let m = mac, let key = secrets.read("key-" + m.serverID) else { return }
        if case .rejected = state { return }
        let list = candidates(m)
        guard !list.isEmpty else {
            state = .offline("Đang tìm \(m.name) trong mạng Wi-Fi…")
            return scheduleRetry()
        }
        let route = list[attempt % list.count]
        if !isOnline, attempt == 0 { state = .connecting }

        log("Thử \(route.endpoint)\(route.wifiOnly ? " (Wi-Fi)" : "")")
        let p = WebSocketPeer(to: route.endpoint, wifiOnly: route.wifiOnly)
        peer = p
        let eph = Curve25519.KeyAgreement.PrivateKey(), nonce = Data.random(16)
        p.onEvent = { [weak self, weak p] event in
            guard let self, let p, self.peer === p else { return }
            switch event {
            case .ready:
                self.sendHandshake(.sessionStart(version: DeckLinkInfo.protocolVersion, deviceID: self.deviceID,
                                                 ephemeral: eph.publicKey.rawRepresentation, nonce: nonce), p)
            case .message(let data):
                if self.channel != nil { return self.receive(data) }
                self.finishHandshake(data, p, key: key, eph: eph, nonce: nonce)
            case .closed(let reason): self.disconnected(reason)
            }
        }
        p.start()
        Task { [weak self, weak p] in // bắt tay không xong trong 6 giây thì bỏ
            try? await Task.sleep(for: .seconds(6))
            guard let self, let p, self.peer === p, !self.isOnline else { return }
            p.close("Mac không phản hồi")
        }
    }

    private func sendHandshake(_ h: Handshake, _ p: WebSocketPeer) {
        if let d = try? Wire.encode(h) { p.send(d) }
    }

    private func finishHandshake(_ data: Data, _ p: WebSocketPeer, key: Data, eph: Curve25519.KeyAgreement.PrivateKey, nonce: Data) {
        guard let h = try? Wire.decode(Handshake.self, data) else { return p.close("Phản hồi không hợp lệ") }
        switch h {
        case .sessionAccept(let serverKey, let serverNonce):
            let t = SessionBinding.transcript(deviceID: deviceID, clientKey: eph.publicKey.rawRepresentation, clientNonce: nonce,
                                              serverKey: serverKey, serverNonce: serverNonce)
            guard let c = try? SecureChannel(deviceKey: key, ephemeral: eph, peer: serverKey, transcript: t, isClient: true) else {
                return p.close("Khoá phiên không hợp lệ")
            }
            channel = c
            send(.ready(model: model, appVersion: appVersion, view: config.profiles.isEmpty ? nil : view))
        case .refused(let r):
            // Lời từ chối chưa được xác thực nên không tự xoá khoá; chỉ dừng và để người dùng quyết định.
            log("Mac từ chối: \(r.message)")
            if r == .unknownDevice || r == .versionMismatch { state = .rejected(r.message) }
            p.close(r.message)
        default: p.close("Phản hồi không hợp lệ")
        }
    }

    private func disconnected(_ reason: String) {
        peer = nil
        channel = nil
        heartbeat?.cancel()
        inFlight = [:]
        requestedAssets = []
        runOwner = [:]
        runs = runs.filter { $0.value.isFinal }
        if recording { recording = false; onRecorded?(nil); onRecorded = nil }
        log("\(isOnline ? "Mất kết nối" : "Không nối được"): \(reason)")
        if case .rejected = state { return }
        guard mac != nil else { state = .unpaired; return }
        state = .offline(reason)
        scheduleRetry()
    }

    private func scheduleRetry() {
        guard active, mac != nil else { return }
        let delay = [0.2, 0.5, 1, 2, 3][min(attempt, 4)]
        attempt += 1
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { self?.connectNow() }
        }
    }

    private func startHeartbeat() {
        heartbeat?.cancel()
        lastHeard = Date()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isOnline else { return }
                if Date().timeIntervalSince(self.lastHeard) > 5 {
                    self.peer?.close("Mất tín hiệu từ Mac")
                    return
                }
                self.send(.ping(Date().timeIntervalSince1970))
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    // MARK: Ghép đôi

    public func pair(with target: DiscoveredMac, pin: String) async throws { try await pair(target.endpoint, pin: pin, manual: nil) }

    public func pair(host: String, port: UInt16, pin: String) async throws {
        guard let p = NWEndpoint.Port(rawValue: port), !host.isEmpty else { throw PairingError("Địa chỉ không hợp lệ.") }
        try await pair(.hostPort(host: .init(host), port: p), pin: pin, manual: (host, port))
    }

    private func pair(_ endpoint: NWEndpoint, pin: String, manual: (String, UInt16)?) async throws {
        let p = WebSocketPeer(to: endpoint)
        let stream = AsyncStream<WebSocketPeer.Event> { c in
            p.onEvent = { e in
                c.yield(e)
                if case .closed = e { c.finish() }
            }
        }
        defer { p.close() }
        p.start()
        let timeout = Task { try? await Task.sleep(for: .seconds(10)); if !Task.isCancelled { p.close("Mac không phản hồi") } }
        defer { timeout.cancel() }

        var it = stream.makeAsyncIterator()
        func next() async throws -> Handshake {
            while let e = await it.next() {
                switch e {
                case .message(let d):
                    let h = try Wire.decode(Handshake.self, d)
                    if case .refused(let r) = h { throw PairingError(r.message) }
                    return h
                case .closed(let reason): throw PairingError(reason)
                case .ready: continue
                }
            }
            throw PairingError("Mất kết nối khi ghép đôi.")
        }
        let first = await it.next()
        guard case .ready? = first else {
            var why = ""
            if case .closed(let r)? = first { why = " (\(r))" }
            throw PairingError("Không kết nối được tới Mac\(why). Kiểm tra hai máy cùng mạng Wi-Fi.")
        }

        let nonce = Data.random(16)
        sendHandshake(.pairStart(version: DeckLinkInfo.protocolVersion, nonce: nonce, deviceID: deviceID, deviceName: deviceName), p)
        guard case .pairChallenge(let serverNonce, let serverID, let serverName) = try await next() else { throw PairingError("Phản hồi không hợp lệ.") }
        let sid = PairingBinding.sessionID(client: nonce, server: serverNonce)
        let pace = try CPace(pin: pin, context: PairingBinding.context, sid: sid)
        sendHandshake(.pairShare(pace.share), p)
        guard case .pairReply(let serverShare) = try await next() else { throw PairingError("Phản hồi không hợp lệ.") }
        let me = (pace.share, PairingBinding.initiator(id: deviceID, name: deviceName))
        let them = (serverShare, PairingBinding.responder(id: serverID, name: serverName))
        let isk = try pace.sessionKey(peerShare: serverShare, initiator: me, responder: them)
        sendHandshake(.pairConfirm(CPace.confirmationTag(isk: isk, sid: sid, share: me.0, ad: me.1)), p)
        guard case .pairDone(let tag) = try await next(),
              CPace.verify(tag: tag, isk: isk, sid: sid, share: them.0, ad: them.1) else {
            throw PairingError("Không xác thực được Mac. Hãy thử lại với mã PIN mới.")
        }
        try secrets.write(CPace.deviceKey(isk: isk, sid: sid), "key-" + serverID)

        if mac?.serverID != serverID { // Mac khác: bắt đầu với cấu hình của Mac đó
            replica = ConfigReplica()
            view = ViewState()
        }
        let addr = manual ?? p.remoteAddress.map { ($0.host, $0.port) }
        mac = PairedMac(serverID: serverID, name: serverName, host: addr.flatMap { manual != nil || WebSocketPeer.isReusable($0.0) ? $0.0 : nil }, port: addr?.1 ?? DeckLinkInfo.defaultPort, manual: manual != nil)
        persistMac()
        log("Đã ghép đôi với \(serverName)")
        state = .connecting
        attempt = 0
        peer?.close()
        peer = nil
        connectNow()
    }

    public func setManualAddress(host: String?, port: UInt16) {
        guard mac != nil else { return }
        let h = host?.trimmingCharacters(in: .whitespaces) ?? ""
        mac!.manual = !h.isEmpty
        if !h.isEmpty { mac!.host = h; mac!.port = port }
        persistMac()
        reconnect()
    }

    /// Quên Mac này. Cấu hình vẫn nằm trên Mac.
    public func forget() {
        if let m = mac { secrets.delete("key-" + m.serverID) }
        mac = nil
        state = .unpaired
        retry?.cancel()
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("mac.json"))
        peer?.close("Đã quên Mac")
        state = .unpaired
    }

    // MARK: Nhận tin

    private func receive(_ data: Data) {
        guard let plain = try? channel?.open(data) else { peer?.close("Không giải mã được dữ liệu"); return }
        lastHeard = Date()
        guard let msg = try? Wire.decode(ServerMessage.self, plain) else { return } // tin của phiên bản mới hơn
        switch msg {
        case .welcome(let w):
            clockOffset = w.serverTime - Date().timeIntervalSince1970
            bestRTT = .infinity
            macStatus = w.status
            log("Quyền Accessibility trên Mac: \(w.status.accessibility ? "đã có" : "chưa có")")
            agentVersion = w.agentVersion
            let fresh = config.profiles.isEmpty
            replica.merge(w.config)
            view = (fresh ? w.view ?? view : view).validated(in: config)
            if everConnected { reconnects += 1 }
            everConnected = true
            attempt = 0
            state = .online
            if let addr = peer?.remoteAddress, var m = mac {
                if !m.manual, WebSocketPeer.isReusable(addr.host) { m.host = addr.host; m.port = addr.port }
                m.name = w.serverName
                mac = m
                persistMac()
            }
            log("Đã kết nối \(w.serverName) (\(peer?.remoteAddress?.host ?? "?"))")
            persistSoon()
            startHeartbeat()
            fetchMissingAssets()
            importInbox()
            pushPending()
            if let f = w.status.frontApp { onFrontApp?(f) }
        case .config(let c):
            replica.merge(c)
            view = view.validated(in: config)
            persistSoon()
            fetchMissingAssets()
        case .saved(let r):
            guard let sent = inFlight.removeValue(forKey: r.profileID) else { return }
            for id in r.missingAssets { if let d = asset(id) { send(.putAsset(id: id, data: d)) } }
            if let copy = replica.acknowledge(r, sent: sent) {
                toast = "Profile đã bị đổi trên Mac. Bản của iPhone được giữ thành “\(copy)”."
                fetchMissingAssets()
            }
            view = view.validated(in: config)
            persistSoon()
            pushPending()
        case .run(let s):
            let owner = runOwner[s.id] ?? s.id
            runs[owner] = s.state
            if s.state.isFinal {
                runOwner[s.id] = nil
                if case .failed(let m) = s.state { toast = m; log("Lỗi: \(m)"); onRunFinished?(false) }
                if case .done = s.state { onRunFinished?(true) }
                clearLater(owner, s.state)
            }
        case .navigate(let n): onNavigate?(n)
        case .status(let s):
            let front = s.frontApp != macStatus.frontApp ? s.frontApp : nil
            if s.accessibility != macStatus.accessibility { log("Quyền Accessibility trên Mac: \(s.accessibility ? "đã có" : "chưa có")") }
            macStatus = s
            if let front { onFrontApp?(front) }
        case .asset(let id, let d):
            requestedAssets.remove(id)
            if let d, AssetID.make(d) == id { storeAsset(d) }
        case .apps(let a): apps = a
        case .appIcon(let path, let d): appIcons[path] = d ?? Data()
        case .shortcuts(let s): shortcuts = s
        case .recorded(let h):
            recording = false
            onRecorded?(h)
            onRecorded = nil
        case .backups(let b): backups = b
        case .notice(let s): toast = s; log(s)
        case .pong(let t, let serverTime):
            let now = Date().timeIntervalSince1970, rtt = now - t
            latencyMs.append(rtt * 1000)
            if latencyMs.count > 60 { latencyMs.removeFirst() }
            if rtt <= bestRTT * 1.5 { clockOffset = serverTime - (now - rtt / 2); bestRTT = min(bestRTT, rtt) }
        }
    }

    private func clearLater(_ owner: UUID, _ state: RunState) {
        var seconds = 0.7
        if case .failed = state { seconds = 2.5 }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if self?.runs[owner] == state { self?.runs[owner] = nil }
        }
    }

    fileprivate func send(_ m: ClientMessage) {
        guard let p = peer, channel != nil, let d = try? Wire.encode(m), let sealed = try? channel!.seal(d) else { return }
        p.send(sealed)
    }

    // MARK: Lệnh

    private var serverNow: Double { Date().timeIntervalSince1970 + clockOffset }

    /// Gửi lệnh bấm nút. Khi ngoại tuyến, lệnh bị bỏ hẳn chứ không xếp hàng để chạy sau.
    @discardableResult
    public func press(_ button: DeckButton, gesture: Gesture, confirmed: Bool = false, in owner: UUID? = nil) -> Bool {
        guard isOnline, let profileID = owner ?? view.profileID else {
            if gesture != .up { toast = "Đang ngoại tuyến. Lệnh không được gửi." }
            return false
        }
        let p = Press(profileID: profileID, buttonID: button.id, gesture: gesture, issuedAt: serverNow, confirmed: confirmed)
        if gesture != .up {
            // Nút vừa sửa phải tới Mac trước lệnh bấm.
            pushPending()
            runOwner[p.id] = button.id
        }
        send(.press(p))
        return true
    }

    public func test(_ button: DeckButton, profileID: UUID, confirmed: Bool) -> Bool {
        guard isOnline else { toast = "Đang ngoại tuyến. Không chạy thử được."; return false }
        let t = TestRun(profileID: profileID, steps: button.activeActions, stopOnError: button.stopOnError, issuedAt: serverNow, confirmed: confirmed)
        runOwner[t.id] = button.id
        send(.test(t))
        return true
    }

    /// Gõ chữ vào ứng dụng đang ở phía trước. Chữ nhiều dòng thì dán, vì gõ phím Return giữa chừng sẽ gửi tin nhắn dở.
    @discardableResult
    public func typeText(_ text: String, pressReturn: Bool) -> Bool {
        guard let p = anyProfile else { return false }
        let a = TextAction(text, method: text.contains("\n") ? .paste : .type, pressReturn: pressReturn)
        return test(DeckButton(title: "Nói", actions: [ActionStep(.text(a))]), profileID: p, confirmed: false)
    }

    @discardableResult
    public func pasteImage(_ data: Data) -> Bool {
        guard isOnline else { toast = "Đang ngoại tuyến. Ảnh chưa được gửi."; return false }
        send(.pasteImage(id: UUID(), data: data, issuedAt: serverNow))
        return true
    }

    /// Lệnh chạy ngay không được kéo ứng dụng gắn với profile lên trước, nên ưu tiên profile không gắn ứng dụng.
    private var anyProfile: UUID? {
        (config.profiles.first { $0.linkedApp == nil || !$0.focusLinkedApp } ?? config.profiles.first)?.id
    }

    public func cancel(button id: UUID) { for (run, owner) in runOwner where owner == id { send(.cancel(run)) } }
    public func cancelAll() { send(.cancelAll) }
    public func requestApps() { send(.listApps) }

    /// Ứng dụng đang mở trên Mac, thứ tự cố định theo tên để vị trí không nhảy khi chuyển qua lại.
    public var runningApps: [AppInfo] { apps.filter { $0.running && $0.inDock != false } }
    public func isFront(_ a: AppInfo) -> Bool { a.front ?? (a.bundleID == macStatus.frontApp) }

    @discardableResult
    public func switchTo(_ a: AppInfo) -> Bool {
        let step = ActionStep(.app(AppAction(.open, bundleID: a.bundleID, path: a.path, name: a.name)))
        guard let p = anyProfile else { return false }
        return test(DeckButton(title: a.name, actions: [step]), profileID: p, confirmed: false)
    }
    public func requestIcon(_ path: String) { if appIcons[path] == nil { send(.appIcon(path: path)) } }
    public func requestShortcuts() { send(.listShortcuts) }
    public func requestBackups() { send(.listBackups) }
    public func makeBackup() { send(.makeBackup) }
    public func restoreBackup(_ id: String) { send(.restoreBackup(id)) }

    public func recordHotkey(_ done: @escaping (Hotkey?) -> Void) {
        guard isOnline else { toast = "Cần kết nối Mac để ghi phím."; return done(nil) }
        recording = true
        onRecorded = done
        send(.recordHotkey)
    }
    public func stopRecording() { recording = false; onRecorded = nil; send(.stopRecording) }

    // MARK: Sửa cấu hình

    public func update(_ profile: Profile) {
        guard config.profile(profile.id) != profile else { return }
        replica.upsert(profile)
        changed()
    }
    public func edit(_ id: UUID, _ body: (inout Profile) -> Void) {
        guard var p = config.profile(id) else { return }
        body(&p)
        update(p)
    }
    public func deleteProfile(_ id: UUID) { replica.delete(id); changed() }
    public func reorderProfiles(_ ids: [UUID]) { replica.reorder(ids); changed() }

    private func changed() {
        view = view.validated(in: config)
        persistSoon()
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { self?.pushPending() }
        }
    }

    private func pushPending() {
        guard isOnline else { return }
        for (id, v) in replica.deleted { send(.deleteProfile(id, version: v)) } // giữ cho tới khi Mac xác nhận qua cấu hình mới
        for id in replica.dirty where inFlight[id] == nil {
            guard let p = config.profile(id) else { continue }
            inFlight[id] = p
            send(.saveProfile(p))
        }
        if replica.orderDirty, replica.dirty.isEmpty { send(.reorderProfiles(config.profiles.map(\.id))); replica.orderSent() }
    }

    private func viewChanged() {
        persistSoon()
        send(.view(view))
    }

    // MARK: Hình ảnh

    private func assetURL(_ id: String) -> URL { directory.appendingPathComponent("assets/\(id)") }
    public func asset(_ id: String) -> Data? { AssetID.isValid(id) ? try? Data(contentsOf: assetURL(id)) : nil }

    @discardableResult
    public func storeAsset(_ d: Data) -> String {
        let id = AssetID.make(d)
        try? d.write(to: assetURL(id), options: .atomic)
        assetsRevision += 1
        return id
    }

    private func fetchMissingAssets() {
        for id in config.assetIDs where AssetID.isValid(id) && !requestedAssets.contains(id)
            && !FileManager.default.fileExists(atPath: assetURL(id).path) {
            requestedAssets.insert(id)
            send(.getAsset(id))
        }
    }

    // MARK: Xuất / nhập

    public func export(_ profiles: [Profile], kind: DeckArchive.Kind) throws -> DeckArchive {
        let a = DeckArchive.make(profiles, kind: kind, asset: asset)
        let needed = profiles.reduce(into: Set<String>()) { $0.formUnion($1.assetIDs) }
        guard needed.count == a.assets.count else { throw PairingError("Chưa tải đủ hình ảnh từ Mac. Kết nối Mac rồi thử lại.") }
        return a
    }

    /// Nhập profile. Luôn thêm bản mới, không ghi đè profile đang có.
    @discardableResult
    public func importArchive(_ data: Data) throws -> [Profile] {
        let a = try DeckArchive.decode(data)
        a.assets.values.forEach { storeAsset($0) }
        let added = a.profiles.map { p in
            p.duplicated(name: config.profiles.contains { $0.name == p.name } ? p.name + " (nhập)" : p.name)
        }
        added.forEach { replica.upsert($0) }
        changed()
        return added
    }

    /// Nhập các tệp profile được chép sẵn vào thư mục `inbox` của app (từ máy phát triển), đặt ngay sau profile đầu tiên.
    /// Gọi sau khi đã đồng bộ với Mac để không đè cấu hình.
    private func importInbox() {
        let dir = directory.appendingPathComponent("inbox")
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "json" {
            defer { try? FileManager.default.removeItem(at: f) }
            guard let d = try? Data(contentsOf: f), let added = try? importArchive(d) else { log("Không nhập được \(f.lastPathComponent)"); continue }
            let new = added.map(\.id), old = config.profiles.map(\.id).filter { !new.contains($0) }
            reorderProfiles(Array(old.prefix(1)) + new + old.dropFirst())
            log("Đã nhập \(added.map(\.name).joined(separator: ", "))")
        }
    }

    // MARK: Lưu trữ

    private func persistSoon() {
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            self?.persistNow()
        }
    }
    public func persistNow() {
        saveTask?.cancel()
        saveTask = nil
        try? Wire.encode(replica).write(to: directory.appendingPathComponent("replica.json"), options: .atomic)
        try? Wire.encode(view).write(to: directory.appendingPathComponent("view.json"), options: .atomic)
    }
    private func persistMac() {
        if let mac { try? Wire.encode(mac).write(to: directory.appendingPathComponent("mac.json"), options: .atomic) }
    }
}

public struct PairingError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

extension DeckClient {
    /// Chỉ dùng trong kiểm thử, để gửi gói tin bất thường.
    func sendForTest(_ m: ClientMessage) { send(m) }
}
