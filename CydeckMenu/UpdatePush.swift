import AppKit
import CydeckCore
import Security

private final class NoUpdateRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Only the app's signed entitlement can select the APNs environment.
@MainActor
final class UpdatePush {
    enum Endpoint: String { case register, unregister }
    typealias Fields = [String: String]
    private static let receipt = "update.apns.registration"
    private let defaults: UserDefaults
    private let environment: String?
    private let register: @MainActor () -> Void
    private let unregister: @MainActor () -> Void
    private let send: (Endpoint, Fields) async throws -> Void
    private let pause: (Int) async throws -> Void
    private var enabled = false
    private var stopped = false
    private var backoff: Task<Void, Error>?
    private var receivedToken = false
    private var pending: Fields?
    private var acknowledged: Fields? { defaults.dictionary(forKey: Self.receipt) as? Fields }
    private var generation = UUID()
    private(set) var transfer: Task<Void, Never>?

    nonisolated static func signedEnvironment() -> String? {
        guard Bundle.main.bundleIdentifier == UpdateInstaller.bundleID,
              let task = SecTaskCreateFromSelf(nil) else { return nil }
        return SecTaskCopyValueForEntitlement(task, "com.apple.developer.aps-environment" as CFString, nil) as? String
    }

    init(defaults: UserDefaults, environment: String? = UpdatePush.signedEnvironment(),
         register: @escaping @MainActor () -> Void = { NSApplication.shared.registerForRemoteNotifications() },
         unregister: @escaping @MainActor () -> Void = { NSApplication.shared.unregisterForRemoteNotifications() },
         send: @escaping (Endpoint, Fields) async throws -> Void = UpdatePush.post,
         pause: @escaping (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.defaults = defaults
        self.environment = environment == "development" ? "sandbox" : environment == "production" ? "production" : nil
        self.register = register
        self.unregister = unregister
        self.send = send
        self.pause = pause
    }

    func enable() {
        guard !stopped, environment != nil, !enabled else { return }
        enabled = true
        register()
    }

    func disable() {
        enabled = false
        receivedToken = false
        if environment != nil { unregister() }
        let tokens = Set([pending?["token"], acknowledged?["token"]].compactMap { $0 })
        pending = nil
        defaults.removeObject(forKey: Self.receipt)
        enqueue(removing: tokens)
    }

    func received(_ data: Data, version: String = CydeckVersion.current,
                  os: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) {
        guard enabled, let environment, (32...100).contains(data.count) else { return }
        receivedToken = true
        let token = data.map { String(format: "%02x", $0) }.joined()
        let fields = ["token": token, "environment": environment, "appVersion": version,
                      "osVersion": "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"]
        guard fields != pending else { return }
        if pending == nil && fields == acknowledged { return }
        let stale = Set([pending?["token"], acknowledged?["token"]].compactMap { $0 }).subtracting([token])
        pending = fields
        enqueue(removing: stale)
    }

    func wake() {
        guard enabled, transfer == nil else { return }
        if pending != nil { enqueue(removing: []) }
        else if !receivedToken { register() }
    }

    func shutdown() {
        guard !stopped else { return }
        stopped = true
        enabled = false
        pending = nil
        invalidateRegistration()
    }

    // Only the sleep is interruptible. An in-flight POST still owns its place in the chain.
    private func invalidateRegistration() {
        generation = UUID()
        backoff?.cancel()
    }

    // Serialize removal after any in-flight POST, including a quick disable/enable.
    private func enqueue(removing tokens: Set<String>) {
        let previous = transfer
        invalidateRegistration()
        let id = generation
        transfer = Task { [self] in
            defer { if generation == id || stopped { transfer = nil } }
            await previous?.value
            for token in tokens { try? await send(.unregister, ["token": token]) }
            guard generation == id, enabled, let pending else { return }
            for delay in [0, 2, 8] {
                if delay > 0 {
                    let sleep = Task { try await pause(delay) }
                    backoff = sleep
                    defer { backoff = nil }
                    do { try await sleep.value } catch { return }
                }
                guard generation == id else { return }
                do {
                    try await send(.register, pending)
                    guard generation == id else { return }
                    defaults.set(pending, forKey: Self.receipt)
                    self.pending = nil
                    return
                } catch { if generation != id { return } }
            }
            NSLog("Cydeck update registration deferred until wake or next launch")
        }
    }

    nonisolated private static func post(_ endpoint: Endpoint, fields: Fields) async throws {
        let url = URL(string: "https://cydeck-updates.oozoofrog.dev/v1/apns/" + endpoint.rawValue)!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(fields)
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config, delegate: NoUpdateRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (_, response) = try await session.bytes(for: request)
        guard response.url == url, (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
    }
}
