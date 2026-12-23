import Foundation
import Network
import Darwin
import dnssd

/// The interface this Mac's own network is on (Wi-Fi, Ethernet, or the phone's hotspot). A VPN turns its utun
/// interface into the default route, and a socket that has not chosen its interface then goes into the tunnel,
/// where the local network is not reachable: a local connection is bound to this interface instead.
nonisolated enum LanInterface {
    /// The ifindex of the local network interface, or nil when this Mac is on none (no Wi-Fi / Ethernet up).
    static func index() -> UInt32? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var best: (index: UInt32, rank: Int)?
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = cursor {
            defer { cursor = cur.pointee.ifa_next }
            guard let sa = cur.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let flags = Int32(cur.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            let name = String(cString: cur.pointee.ifa_name)
            // Tunnels and Apple's peer-to-peer links are never the local network.
            let skip = ["utun", "ppp", "ipsec", "gif", "stf", "awdl", "llw", "bridge", "anpi", "vmenet"]
            if skip.contains(where: { name.hasPrefix($0) }) { continue }
            // A private IPv4 only: that is what a LAN has.
            var addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &addr, &buf, socklen_t(buf.count))
            let ip = String(cString: buf)
            let first = ip.split(separator: ".").first.flatMap { Int($0) } ?? 0
            let second = ip.split(separator: ".").dropFirst().first.flatMap { Int($0) } ?? 0
            let isPrivate = first == 10 || (first == 172 && (16...31).contains(second)) || (first == 192 && second == 168)
            guard isPrivate else { continue }
            let idx = if_nametoindex(cur.pointee.ifa_name)
            guard idx != 0 else { continue }
            // en0 (Wi-Fi / Ethernet) before anything else the system adds.
            let rank = name.hasPrefix("en") ? 0 : 1
            if best == nil || rank < best!.rank { best = (idx, rank) }
        }
        return best?.index
    }
}

/// The byte stream under a [WebSocket]: a plain BSD socket ([SocketTransport]) or a Network.framework connection
/// ([NWTransport]). Every callback runs on the queue passed to `start`; nothing is called after `onEnd`.
///
/// Why plain sockets: a Network.framework TCP connection keeps its send buffer near the 128 KiB default and never grows it,
/// so on Wi-Fi (a few ms of round trip under load) sending tops out around 10 MiB/s. A kernel socket grows its buffer up to
/// 4 MiB by itself (`net.inet.tcp.autosndbufmax`) and reaches the link's speed: 65-74 MiB/s on the same 5 GHz link.
nonisolated protocol ByteTransport: AnyObject {
    var onReady: (() -> Void)? { get set }
    var onData: ((Data) -> Void)? { get set }
    /// The stream ended: nil = closed by the peer or cancelled.
    var onEnd: ((Error?) -> Void)? { get set }
    var remoteHost: String? { get }
    var remotePort: UInt16? { get }
    func start(queue: DispatchQueue)
    /// [completion] runs once the bytes are with the kernel (false = they never will be).
    func send(_ data: Data, completion: ((Bool) -> Void)?)
    func cancel()
}

nonisolated enum Transports {
    /// The transport for dialing [endpoint]: a plain socket for addresses and Bonjour services.
    static func dial(_ endpoint: NWEndpoint) -> ByteTransport {
        switch endpoint {
        case .hostPort(let host, let port):
            // A local dial: bound to this Mac's own network interface, so a VPN tunnel does not swallow it.
            return SocketTransport(host: WebSocket.hostString(host), port: port.rawValue, local: true)
        case .service(let name, let type, let domain, _):
            return SocketTransport(service: name, type: type, domain: domain, local: true)
        default:
            let params = WebSocket.tcpParameters()
            (params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
            return NWTransport(NWConnection(to: endpoint, using: params))
        }
    }

    static func posixError(_ code: Int32 = errno) -> Error { NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: nil) }
}

// MARK: - Plain socket

nonisolated final class SocketTransport: ByteTransport, @unchecked Sendable {
    private enum Target { case accepted(Int32), host(String, UInt16), service(String, String, String) }

    var onReady: (() -> Void)?
    var onData: ((Data) -> Void)?
    var onEnd: ((Error?) -> Void)?
    private(set) var remoteHost: String?
    private(set) var remotePort: UInt16?

    private let target: Target
    /// Bind the socket to this Mac's own network interface (the local network, around a VPN tunnel).
    private let local: Bool
    private var queue: DispatchQueue!
    private var fd: Int32 = -1
    private var connected = false
    private var ended = false
    private var readSource: DispatchSourceRead?
    private var writeSource: DispatchSourceWrite?
    private var writeArmed = false
    private var connecting: (source: DispatchSourceWrite, fd: Int32)?   // a connect still in progress
    private var pending: [(data: Data, sent: Int, done: ((Bool) -> Void)?)] = []
    private var timeout: DispatchWorkItem?
    private var resolver: DNSServiceRef?
    private var candidates: [Data] = []   // sockaddrs still to try
    private var lastError: Error?
    private var readBuffer = [UInt8](repeating: 0, count: 1 << 20)

    private static let connectTimeout: TimeInterval = 8
    /// `IP_BOUND_IF` (sys/socket.h): the socket goes out this interface, whatever the default route says.
    private static let IP_BOUND_IF_OPT: Int32 = 25

    /// A connection [Server] accepted.
    init(accepted fd: Int32) { target = .accepted(fd); local = false }
    init(host: String, port: UInt16, local: Bool = false) { target = .host(host, port); self.local = local }
    init(service name: String, type: String, domain: String, local: Bool = false) { target = .service(name, type, domain); self.local = local }

    func start(queue: DispatchQueue) {
        self.queue = queue
        switch target {
        case .accepted(let s):
            fd = s
            configure(s)
            (remoteHost, remotePort) = Self.peerName(s)
            queue.async { [self] in didConnect() }
        case .host(let h, let p):
            armTimeout()
            resolve(host: h, port: p)
        case .service(let name, let type, let domain):
            armTimeout()
            resolveService(name: name, type: type, domain: domain)
        }
    }

    func send(_ data: Data, completion: ((Bool) -> Void)?) {
        guard !ended else { completion?(false); return }
        pending.append((data, 0, completion))
        if connected { flush() }
    }

    func cancel() { end(nil) }

    // MARK: Connecting

    private func armTimeout() {
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.connected else { return }
            self.end(self.lastError ?? Transports.posixError(ETIMEDOUT))
        }
        timeout = work
        queue.asyncAfter(deadline: .now() + Self.connectTimeout, execute: work)
    }

    /// Looks [host] up off the queue (a `.local` name goes through mDNS), IPv4 first like the old dialer.
    private func resolve(host: String, port: UInt16) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var found: [Data] = []
            for family in [AF_INET, AF_UNSPEC] where found.isEmpty {
                var hints = addrinfo()
                hints.ai_family = family
                hints.ai_socktype = SOCK_STREAM
                var res: UnsafeMutablePointer<addrinfo>?
                guard getaddrinfo(host, String(port), &hints, &res) == 0 else { continue }
                var p = res
                while let ai = p {
                    if let a = ai.pointee.ai_addr { found.append(Data(bytes: a, count: Int(ai.pointee.ai_addrlen))) }
                    p = ai.pointee.ai_next
                }
                freeaddrinfo(res)
            }
            guard let self else { return }
            self.queue.async {
                guard !self.ended else { return }
                if found.isEmpty { self.end(Transports.posixError(EHOSTUNREACH)); return }
                self.candidates = found
                self.connectNext()
            }
        }
    }

    private func resolveService(name: String, type: String, domain: String) {
        var ref: DNSServiceRef?
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        let err = DNSServiceResolve(&ref, 0, 0, name, type, domain, { _, _, _, error, _, hostTarget, port, _, _, ctx in
            guard let ctx else { return }
            let me = Unmanaged<SocketTransport>.fromOpaque(ctx).takeUnretainedValue()
            me.stopResolver()
            guard error == kDNSServiceErr_NoError, let hostTarget, !me.ended else {
                me.end(Transports.posixError(EHOSTUNREACH))
                return
            }
            me.resolve(host: String(cString: hostTarget), port: UInt16(bigEndian: port))
        }, ctx)
        guard err == kDNSServiceErr_NoError, let ref else { end(Transports.posixError(EHOSTUNREACH)); return }
        resolver = ref
        DNSServiceSetDispatchQueue(ref, queue)
    }

    private func stopResolver() {
        if let r = resolver { DNSServiceRefDeallocate(r); resolver = nil }
    }

    /// Tries the next resolved address; a failed attempt moves on to the one after it.
    private func connectNext() {
        guard !ended else { return }
        guard !candidates.isEmpty else { end(lastError ?? Transports.posixError(ECONNREFUSED)); return }
        let addr = candidates.removeFirst()
        let family = addr.withUnsafeBytes { $0.load(as: sockaddr.self).sa_family }
        let s = socket(Int32(family), SOCK_STREAM, IPPROTO_TCP)
        guard s >= 0 else { lastError = Transports.posixError(); connectNext(); return }
        configure(s)
        // A local dial goes out this Mac's own network interface: with a VPN on, the default route is the tunnel,
        // and the local address would be unreachable through it.
        if local, family == UInt8(AF_INET), let idx = LanInterface.index() {
            var interface = idx
            setsockopt(s, IPPROTO_IP, Self.IP_BOUND_IF_OPT, &interface, socklen_t(MemoryLayout<UInt32>.size))
        }
        let r = addr.withUnsafeBytes { Darwin.connect(s, $0.baseAddress!.assumingMemoryBound(to: sockaddr.self), socklen_t(addr.count)) }
        if r == 0 { fd = s; finishConnect(); return }
        guard errno == EINPROGRESS else { lastError = Transports.posixError(); close(s); connectNext(); return }
        // Wait for the socket to become writable: then the connect has finished, one way or the other.
        let w = DispatchSource.makeWriteSource(fileDescriptor: s, queue: queue)
        w.setEventHandler { [weak self, weak w] in
            w?.cancel()
            guard let self else { return }   // deinit already closed it
            var err: Int32 = 0
            var len = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(s, SOL_SOCKET, SO_ERROR, &err, &len)
            if self.ended { return }   // end() already closed it
            self.connecting = nil
            if err == 0 { self.fd = s; self.finishConnect() } else { self.lastError = Transports.posixError(err); close(s); self.connectNext() }
        }
        connecting = (w, s)
        w.resume()
    }

    private func finishConnect() {
        (remoteHost, remotePort) = Self.peerName(fd)
        didConnect()
    }

    private func didConnect() {
        guard !ended else { return }
        connected = true
        timeout?.cancel()
        timeout = nil
        let r = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        r.setEventHandler { [weak self] in self?.readAvailable() }
        let w = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
        w.setEventHandler { [weak self] in self?.flush() }
        // Close the descriptor only when both sources are done with it.
        let fdToClose = fd
        let group = DispatchGroup()
        group.enter(); group.enter()
        r.setCancelHandler { group.leave() }
        w.setCancelHandler { group.leave() }
        group.notify(queue: queue) { close(fdToClose) }
        readSource = r
        writeSource = w
        r.resume()
        onReady?()
        if !pending.isEmpty { flush() }
    }

    // MARK: Reading and writing

    private func readAvailable() {
        guard !ended else { return }
        let n = readBuffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        if n > 0 {
            onData?(Data(readBuffer[0..<n]))
        } else if n == 0 {
            end(nil)
        } else if errno != EAGAIN && errno != EINTR {
            end(Transports.posixError())
        }
    }

    private func flush() {
        guard connected, !ended else { return }
        while !pending.isEmpty {
            let item = pending[0]
            let left = item.data.count - item.sent
            if left > 0 {
                let n = item.data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress! + item.sent, left) }
                if n < 0 {
                    if errno == EAGAIN || errno == EINTR { setWriteArmed(true); return }
                    end(Transports.posixError())
                    return
                }
                pending[0].sent += n
                if n < left { setWriteArmed(true); return }
            }
            pending.removeFirst()
            item.done?(true)
            if ended { return }
        }
        setWriteArmed(false)
    }

    private func setWriteArmed(_ on: Bool) {
        guard let w = writeSource, on != writeArmed else { return }
        writeArmed = on
        if on { w.resume() } else { w.suspend() }
    }

    // MARK: Ending

    private func end(_ error: Error?) {
        guard !ended else { return }
        ended = true
        timeout?.cancel()
        timeout = nil
        stopResolver()
        tearDownSources()
        let waiting = pending
        pending = []
        for p in waiting { p.done?(false) }
        let cb = onEnd
        onReady = nil; onData = nil; onEnd = nil
        cb?(error)
    }

    /// Cancels both sources (their cancel handlers close the descriptor) and forgets them, so this runs at most once.
    /// libdispatch kills the process when a source is released while inactive (never resumed) or suspended, so the
    /// write source is resumed first whenever it isn't armed.
    private func tearDownSources() {
        if let c = connecting {   // gave up while connecting (timeout or cancel): that socket never became ours
            c.source.cancel()
            close(c.fd)
            connecting = nil
        }
        if let w = writeSource {
            if !writeArmed { w.resume() }
            w.cancel()
        }
        readSource?.cancel()
        if readSource == nil, fd >= 0 { close(fd) }   // never got as far as the sources (an accepted socket ended early)
        readSource = nil
        writeSource = nil
        writeArmed = false
        fd = -1
    }

    /// Dropped without `cancel()` (its owner went away mid-close): free the socket without calling back into anyone.
    deinit {
        guard !ended else { return }
        ended = true
        timeout?.cancel()
        stopResolver()
        tearDownSources()
        for p in pending { p.done?(false) }
    }

    // MARK: Helpers

    private func configure(_ s: Int32) {
        _ = fcntl(s, F_SETFL, fcntl(s, F_GETFL) | O_NONBLOCK)
        var one: Int32 = 1
        let size = socklen_t(MemoryLayout<Int32>.size)
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, size)
        setsockopt(s, IPPROTO_TCP, TCP_NODELAY, &one, size)
        setsockopt(s, SOL_SOCKET, SO_KEEPALIVE, &one, size)
        var idle: Int32 = 10, interval: Int32 = 5, count: Int32 = 4
        setsockopt(s, IPPROTO_TCP, TCP_KEEPALIVE, &idle, size)
        setsockopt(s, IPPROTO_TCP, TCP_KEEPINTVL, &interval, size)
        setsockopt(s, IPPROTO_TCP, TCP_KEEPCNT, &count, size)
    }

    /// The peer's address; an IPv4 peer on the dual-stack listener shows as `::ffff:a.b.c.d`, which is reported as `a.b.c.d`.
    static func peerName(_ s: Int32) -> (String?, UInt16?) {
        var ss = sockaddr_storage()
        var len = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let ok = withUnsafeMutablePointer(to: &ss) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getpeername(s, $0, &len) } } == 0
        guard ok else { return (nil, nil) }
        let family = Int32(ss.ss_family)
        return withUnsafePointer(to: &ss) { p -> (String?, UInt16?) in
            switch family {
            case AF_INET:
                return p.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { a in
                    var addr = a.pointee.sin_addr
                    var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    inet_ntop(AF_INET, &addr, &buf, socklen_t(buf.count))
                    return (String(cString: buf), UInt16(bigEndian: a.pointee.sin_port))
                }
            case AF_INET6:
                return p.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { a in
                    var addr = a.pointee.sin6_addr
                    let port = UInt16(bigEndian: a.pointee.sin6_port)
                    let b = withUnsafeBytes(of: &addr) { Array($0) }
                    if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xFF && b[11] == 0xFF {
                        return ("\(b[12]).\(b[13]).\(b[14]).\(b[15])", port)
                    }
                    var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                    inet_ntop(AF_INET6, &addr, &buf, socklen_t(buf.count))
                    return (String(cString: buf), port)
                }
            default:
                return (nil, nil)
            }
        }
    }
}

// MARK: - Network.framework (fallback for endpoint kinds a plain socket cannot dial)

nonisolated final class NWTransport: ByteTransport, @unchecked Sendable {
    var onReady: (() -> Void)?
    var onData: ((Data) -> Void)?
    var onEnd: ((Error?) -> Void)?
    private let connection: NWConnection
    private var ended = false

    init(_ connection: NWConnection) { self.connection = connection }

    var remoteHost: String? {
        if case .hostPort(let host, _)? = connection.currentPath?.remoteEndpoint { return WebSocket.hostString(host) }
        return nil
    }

    var remotePort: UInt16? {
        if case .hostPort(_, let port)? = connection.currentPath?.remoteEndpoint { return port.rawValue }
        return nil
    }

    func start(queue: DispatchQueue) {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready: self.onReady?(); self.receive()
            case .failed(let e), .waiting(let e): self.end(e)
            case .cancelled: self.end(nil)
            default: break
            }
        }
        connection.start(queue: queue)
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self, !self.ended else { return }
            if let data, !data.isEmpty { self.onData?(data) }
            if self.ended { return }
            if error != nil || isComplete { self.end(error); return }
            self.receive()
        }
    }

    func send(_ data: Data, completion: ((Bool) -> Void)?) {
        connection.send(content: data, completion: .contentProcessed { error in completion?(error == nil) })
    }

    func cancel() { end(nil) }

    private func end(_ error: Error?) {
        guard !ended else { return }
        ended = true
        connection.cancel()
        let cb = onEnd
        onReady = nil; onData = nil; onEnd = nil
        cb?(error)
    }
}

// MARK: - Relay (a self-hosted server, for two devices that are not on one network)

/// One room on a relay. The device that created it is the `host` (it runs the WebSocket server inside
/// the pipe), the one that joined is the `guest` (it dials). No new protocol: a normal session runs in here.
nonisolated struct RelayRoom: Sendable {
    let name: String
    let role: String
    let token: String
    let dataHost: String
    let dataPort: UInt16
}

nonisolated enum RelayError: LocalizedError {
    case noAddress
    case badAddress(String)
    case http(Int, String)
    case network(String)
    case badAnswer

    var errorDescription: String? {
        switch self {
        case .noAddress: return tr("Set the relay address first")
        case .badAddress(let a): return tr("That is not a relay address") + ": \(a)"
        case .http(let code, let body): return tr("The relay answered") + " \(code): \(body)"
        case .network(let why): return tr("The relay is unreachable") + ": \(why)"
        case .badAnswer: return tr("The relay sent something unexpected")
        }
    }
}

/// The rooms API of the relay: create a room, or join one with its PIN.
nonisolated enum Relay {
    static let addressKey = "AirBridge.relayAddress"
    static let defaultDataPort: UInt16 = 9443
    static let keyKey = "AirBridge.relayKey"
    static let onKey = "AirBridge.relayOn"

    /// The shared key of the server: without it the relay refuses every call.
    static var key: String {
        get { (UserDefaults.standard.string(forKey: keyKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: keyKey) }
    }

    /// "I am online at this id" and "where is this id": the paired devices find each other without a room.
    static func here(id: String) async throws -> RelayRoom { try await room(path: "/v1/here", body: ["id": id]) }
    static func find(id: String) async throws -> RelayRoom { try await room(path: "/v1/find", body: ["id": id]) }

    /// What the user typed in Settings, e.g. https://my-machine.duckdns.org
    static var address: String {
        get { (UserDefaults.standard.string(forKey: addressKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: addressKey) }
    }

    static func createRoom(name: String, pin: String) async throws -> RelayRoom {
        try await room(path: "/v1/rooms", body: ["name": name, "pin": pin])
    }

    static func joinRoom(name: String, pin: String) async throws -> RelayRoom {
        let enc = name.addingPercentEncoding(withAllowedCharacters: .urlUnreservedStrict) ?? name
        return try await room(path: "/v1/rooms/\(enc)/join", body: ["pin": pin])
    }

    private static func room(path: String, body: [String: String]) async throws -> RelayRoom {
        let raw = address.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !raw.isEmpty else { throw RelayError.noAddress }
        guard let url = URL(string: raw + path), let host = url.host else { throw RelayError.badAddress(raw) }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !key.isEmpty { req.setValue(key, forHTTPHeaderField: "X-Relay-Key") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = 15

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw RelayError.network(error.localizedDescription)
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 || code == 201 else {
            throw RelayError.http(code, String(decoding: data.prefix(200), as: UTF8.self))
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let token = json["token"] as? String else { throw RelayError.badAnswer }
        let port = (json["data_port"] as? Int).flatMap { UInt16(exactly: $0) } ?? defaultDataPort
        return RelayRoom(name: json["room"] as? String ?? "", role: json["role"] as? String ?? "",
                         token: token, dataHost: host, dataPort: port)
    }
}

/// The pipe through a relay: a plain socket that says `ABR1 <token>` first and then just carries bytes.
/// The relay copies them to the other device of the same room; everything above (hello, the 6 digits,
/// the AES envelopes) is exactly what it is on a local network.
nonisolated final class RelayTransport: ByteTransport, @unchecked Sendable {
    private let inner: SocketTransport
    private let token: String

    var onReady: (() -> Void)?
    var onData: ((Data) -> Void)?
    var onEnd: ((Error?) -> Void)?
    var remoteHost: String? { inner.remoteHost }
    var remotePort: UInt16? { inner.remotePort }

    init(host: String, port: UInt16, token: String) {
        self.token = token
        // Not a local dial: this one goes to the server on the internet, through whatever route there is (VPN too).
        self.inner = SocketTransport(host: host, port: port, local: false)
    }

    convenience init(room: RelayRoom) {
        self.init(host: room.dataHost, port: room.dataPort, token: room.token)
    }

    func start(queue: DispatchQueue) {
        inner.onReady = { [weak self] in
            guard let self else { return }
            // The whole of what the relay is told: which room this connection belongs to.
            self.inner.send(Data("ABR1 \(self.token)\n".utf8), completion: nil)
            self.onReady?()
        }
        inner.onData = { [weak self] data in self?.onData?(data) }
        inner.onEnd = { [weak self] error in self?.onEnd?(error) }
        inner.start(queue: queue)
    }

    func send(_ data: Data, completion: ((Bool) -> Void)?) { inner.send(data, completion: completion) }
    func cancel() { inner.cancel() }
}
