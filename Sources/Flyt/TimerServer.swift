import Combine
import Foundation
import Network
import SystemConfiguration

@MainActor
final class TimerServer: ObservableObject {
    @Published private(set) var enabled: Bool
    @Published private(set) var status = Status.off

    enum Status: Equatable {
        case off, starting, listening(URL?), failed(String)
    }

    private weak var model: TimerModel?
    private let defaults: UserDefaults
    private let requestedPort: NWEndpoint.Port
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var addressTimer: Timer?

    private lazy var accessPath: String = {
        let token = defaults.string(forKey: "serverToken") ?? UUID().uuidString.lowercased()
        defaults.set(token, forKey: "serverToken")
        return "/\(token)/"
    }()

    init(model: TimerModel, defaults: UserDefaults = .standard, port: NWEndpoint.Port = 8765) {
        self.model = model
        self.defaults = defaults
        self.requestedPort = port
        enabled = defaults.bool(forKey: "serverEnabled")
        if enabled { start() }
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled != self.enabled else { return }
        self.enabled = enabled
        defaults.set(enabled, forKey: "serverEnabled")
        if enabled { start() } else { stop() }
    }

    private func start() {
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters, on: requestedPort)
            self.listener = listener
            status = .starting
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                MainActor.assumeIsolated {
                    guard let self, let listener, self.listener === listener else { return }
                    switch state {
                    case .ready: self.updateAddress()
                    case .failed(let error), .waiting(let error):
                        self.stop()
                        self.status = .failed(error.localizedDescription)
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                MainActor.assumeIsolated {
                    guard let self, let listener, self.listener === listener, self.connections.count < 32 else {
                        connection.cancel()
                        return
                    }
                    self.connections[ObjectIdentifier(connection)] = connection
                    connection.start(queue: .main)
                    self.receive(from: connection)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak connection] in
                        if let connection { self?.close(connection) }
                    }
                }
            }
            listener.start(queue: .main)
            let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateAddress() }
            }
            RunLoop.main.add(timer, forMode: .common)
            addressTimer = timer
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        addressTimer?.invalidate()
        addressTimer = nil
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
        status = .off
    }

    func url(host: String) -> URL? {
        guard let port = listener?.port else { return nil }
        return URL(string: "http://\(host):\(port.rawValue)\(accessPath)")
    }

    private func updateAddress() {
        guard listener?.port != nil else { return }
        let next = Status.listening(Self.lanAddress().flatMap { url(host: $0) })
        if status != next { status = next }
    }

    private static func lanAddress() -> String? {
        let network = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        let primary = network?["PrimaryInterface"] as? String
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let interfaces else { return nil }
        defer { freeifaddrs(interfaces) }
        var addresses: [String: String] = [:]
        for interface in sequence(first: interfaces, next: { $0.pointee.ifa_next }) {
            let item = interface.pointee
            let name = String(cString: item.ifa_name)
            guard name.hasPrefix("en"), item.ifa_flags & UInt32(IFF_RUNNING) != 0,
                  let address = item.ifa_addr, address.pointee.sa_family == AF_INET else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                addresses[name] = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            }
        }
        return primary.flatMap { addresses[$0] } ?? addresses.keys.sorted().first.flatMap { addresses[$0] }
    }

    // shortcut: the bundled client uses one bodyless request per connection. Use an HTTP library if the API grows.
    private func receive(from connection: NWConnection, buffered: Data = Data()) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, complete, error in
            MainActor.assumeIsolated {
                guard let self, self.connections[ObjectIdentifier(connection)] != nil else { return }
                let request = buffered + (data ?? Data())
                if let end = request.range(of: Data("\r\n\r\n".utf8)), end.lowerBound <= 8192 {
                    self.respond(to: connection, header: request.prefix(end.lowerBound))
                } else if request.count > 8192 {
                    self.send(to: connection, status: "431 Request Header Fields Too Large")
                } else if complete || error != nil {
                    self.close(connection)
                } else {
                    self.receive(from: connection, buffered: request)
                }
            }
        }
    }

    private func respond(to connection: NWConnection, header: Data) {
        guard let lines = String(data: header, encoding: .utf8)?.components(separatedBy: "\r\n"),
              let request = lines.first?.split(separator: " "), request.count == 3,
              request[2] == "HTTP/1.1" || request[2] == "HTTP/1.0" else {
            send(to: connection, status: "400 Bad Request")
            return
        }
        let method = request[0]
        let path = request[1]
        guard path.hasPrefix(accessPath) else {
            send(to: connection, status: "404 Not Found")
            return
        }
        let route = String(path.dropFirst(accessPath.count))
        if method == "GET", let asset = Self.assets[route] {
            let bundle = Bundle.main.url(forResource: asset.name, withExtension: nil, subdirectory: "Assets/Web")
                ?? Bundle.module.url(forResource: asset.name, withExtension: nil, subdirectory: "Assets/Web")
            if let bundle, let data = try? Data(contentsOf: bundle) {
                send(to: connection, type: asset.type, body: data)
                return
            }
        }
        if let model {
            if method == "GET", route == "state" {
                sendState(to: connection, model: model)
                return
            }
            if method == "POST", route == "start" || route == "pause",
               lines.dropFirst().contains(where: { $0.lowercased() == "x-flyt-control: 1" }) {
                model.setRunning(route == "start")
                sendState(to: connection, model: model)
                return
            }
        }
        send(to: connection, status: "404 Not Found")
    }

    private func sendState(to connection: NWConnection, model: TimerModel) {
        let now = Date()
        let session = model.currentSession(at: now)
        let state = WebTimerState(phase: session.phase,
                                  title: session.phase == .focus && !model.preferences.flowName.isEmpty
                                      ? model.preferences.flowName : session.phaseName,
                                  theme: model.preferences.theme, index: session.index, rounds: session.rounds,
                                  duration: session.duration, remaining: session.remaining(at: now),
                                  running: session.deadline != nil, started: session.started)
        if let body = try? JSONEncoder().encode(state) {
            send(to: connection, type: "application/json", body: body)
        } else {
            send(to: connection, status: "500 Internal Server Error")
        }
    }

    private func send(to connection: NWConnection, status: String = "200 OK",
                      type: String = "text/plain; charset=utf-8", body: Data = Data()) {
        let headers = [
            "HTTP/1.1 \(status)", "Content-Type: \(type)", "Content-Length: \(body.count)",
            "Connection: close", "Cache-Control: no-store", "Referrer-Policy: no-referrer",
            "X-Content-Type-Options: nosniff",
            "Content-Security-Policy: default-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'"
        ]
        connection.send(content: Data((headers.joined(separator: "\r\n") + "\r\n\r\n").utf8) + body,
                        completion: .contentProcessed { [weak self] _ in
            MainActor.assumeIsolated { self?.close(connection) }
        })
    }

    private func close(_ connection: NWConnection) {
        if connections.removeValue(forKey: ObjectIdentifier(connection)) != nil { connection.cancel() }
    }

    private static let assets: [String: (name: String, type: String)] = [
        "": ("index.html", "text/html; charset=utf-8"),
        "flyt.css": ("flyt.css", "text/css; charset=utf-8"),
        "flyt.js": ("flyt.js", "text/javascript; charset=utf-8"),
        "manifest.webmanifest": ("manifest.webmanifest", "application/manifest+json"),
        "icon-192.png": ("icon-192.png", "image/png"),
        "icon-512.png": ("icon-512.png", "image/png")
    ]
}

private struct WebTimerState: Encodable {
    let phase: Session.Phase
    let title: String
    let theme: AppTheme
    let index: Int
    let rounds: Int
    let duration: TimeInterval
    let remaining: TimeInterval
    let running: Bool
    let started: Bool
}
