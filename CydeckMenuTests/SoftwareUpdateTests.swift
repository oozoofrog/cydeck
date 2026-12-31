import AppKit
import simd
import Swiftal
import Testing
@testable import CydeckMenu

struct SoftwareUpdateTests {
    private let offer = UpdateRelease(version: "1.10.0", bytes: 13_100_000, digest: "sha256:" + String(repeating: "a", count: 64))

    @Test func onlyNewStableOfficialReleasesAreOffered() throws {
        let json = """
        {"tag_name":"v1.10.0","draft":false,"prerelease":false,"assets":[
          {"name":"\(offer.fileName)","browser_download_url":"\(offer.url)","size":13100000,"digest":"\(offer.digest)"}]}
        """
        func decode(_ input: String, _ current: String = "1.9.9") throws -> UpdateRelease? {
            try UpdateRelease.decode(Data(input.utf8), current: current)
        }
        #expect(try decode(json) == offer)
        #expect(try decode(json, "1.10.0") == nil)
        #expect(try decode(json, "2.0.0") == nil)
        #expect(try decode(json.replacingOccurrences(of: "false", with: "true")) == nil)
        for tag in ["v1.10", "v1.10.0-beta", "v1.10.00", "v1.10.0/../", "v1..10.0", "v1.10.-1"] {
            #expect(try decode(json.replacingOccurrences(of: "v1.10.0", with: tag)) == nil)
        }
        for value in ["github.com", "sha256:", "Cydeck-1.10.0-universal.dmg"] {
            #expect(throws: UpdateFailure.invalid) { try decode(json.replacingOccurrences(of: value, with: "invalid")) }
        }
    }

    private func release(_ version: String, minimum: String) -> [String: Any] {
        let item = UpdateRelease(version: version, bytes: 42, digest: offer.digest)
        return ["tag_name": "v" + version, "draft": false, "prerelease": false,
                "minimum_system_version": minimum, "assets": [[
                    "name": item.fileName, "browser_download_url": item.url.absoluteString,
                    "size": item.bytes, "digest": item.digest
                ]]]
    }

    @MainActor @Test func manualCheckOn14ExplainsTheNewerSystemsRequirement() async throws {
        var feed = release("1.19.1", minimum: "14.0")
        feed["next"] = release("1.20.0", minimum: "26.0")
        let data = try JSONSerialization.data(withJSONObject: feed)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var operations = SoftwareUpdate.Operations()
        operations.latest = {
            try await UpdateRelease.lookup(current: "1.19.1", system: .init(majorVersion: 14, minorVersion: 0, patchVersion: 0)) { url in
                #expect(url == UpdateRelease.feed)
                return data
            }
        }
        let subject = SoftwareUpdate(operations: operations, defaults: defaults)
        await subject.check(manual: true)
        let notice = try #require(subject.notice)
        #expect(notice.phase == .requiresSystem(version: "1.20.0", minimum: "26.0"))
        #expect(notice.phase.title.contains("1.20.0") && notice.phase.title.contains("26.0"))
        #expect(notice.release == nil && notice.phase.action == nil)
        await subject.shutdown()
    }

    @Test func bridgeAndNextRespectTheWholeSystemVersion() throws {
        var feed = release("1.19.1", minimum: "14.0")
        func selected(_ major: Int, _ minor: Int = 0, _ patch: Int = 0, current: String = "1.19.1") throws -> String? {
            try UpdateRelease.decode(JSONSerialization.data(withJSONObject: feed), current: current,
                                     system: .init(majorVersion: major, minorVersion: minor, patchVersion: patch))?.version
        }
        #expect(try selected(14, current: "1.19.0") == "1.19.1")
        #expect(try selected(27) == nil)
        let next = release("1.20.0", minimum: "26.0")
        feed["next"] = next
        #expect(try selected(14, current: "1.19.0") == "1.19.1")
        #expect(try selected(14) == nil)
        #expect(try selected(15) == nil)
        #expect(try selected(26) == "1.20.0")
        #expect(try selected(27) == "1.20.0")
        #expect(try selected(27, current: "1.20.0") == nil)
        #expect(try selected(27, current: "2.0.0") == nil)
        feed["next"] = release("1.20.0", minimum: "26.1.2")
        #expect(try selected(26, 1, 1) == nil)
        #expect(try selected(26, 1, 2) == "1.20.0")
        for bad: Any? in [nil, NSNull(), 26, "", "0", "26.", "026", "26.-1", "26.0b", "26..1", "26.0.0.1", "10000"] {
            var invalid = next
            invalid["minimum_system_version"] = bad
            feed["next"] = invalid
            #expect(throws: UpdateFailure.invalid) { try selected(27) }
        }
        var broken = next
        broken["assets"] = []
        feed["next"] = broken
        #expect(throws: UpdateFailure.invalid) { try selected(26) }
        #expect(try selected(14) == nil)
        feed["next"] = next
        feed["minimum_system_version"] = "bad"
        #expect(throws: UpdateFailure.invalid) { try selected(27) }
    }

    @Test func lookupUsesGitHubDualFeedOnlyAndReportsPrimaryErrors() async throws {
        #expect(UpdateRelease.feed.absoluteString == "https://github.com/oozoofrog/cydeck/releases/latest/download/cydeck-update.json")
        #expect(UpdateRelease.feed.scheme == "https")
        #expect(UpdateRelease.feed.host == "github.com")
        #expect(UpdateRelease.feed.lastPathComponent == "cydeck-update.json")

        var dual = release("1.19.1", minimum: "14.0")
        dual["next"] = release("1.21.1", minimum: "26.0")
        let dualData = try JSONSerialization.data(withJSONObject: dual)

        for system in [
            OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0),
            OperatingSystemVersion(majorVersion: 15, minorVersion: 4, patchVersion: 0),
        ] {
            var reads: [URL] = []
            let bridge = try await UpdateRelease.lookup(current: "1.19.0", system: system) { source in
                reads.append(source)
                return dualData
            }
            #expect(reads == [UpdateRelease.feed])
            #expect(bridge?.version == "1.19.1")
            do {
                _ = try await UpdateRelease.lookup(current: "1.19.1", system: system) { _ in dualData }
                Issue.record("Expected SystemRequirement on macOS \(system.majorVersion)")
            } catch let requirement as UpdateRelease.SystemRequirement {
                #expect(requirement.version == "1.21.1")
                #expect(requirement.minimum == "26.0")
            }
        }

        for system in [
            OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0),
            OperatingSystemVersion(majorVersion: 26, minorVersion: 1, patchVersion: 0),
        ] {
            var reads: [URL] = []
            let next = try await UpdateRelease.lookup(current: "1.19.1", system: system) { source in
                reads.append(source)
                return dualData
            }
            #expect(reads == [UpdateRelease.feed])
            #expect(next?.version == "1.21.1")
        }

        let cases: [(Error, String)] = [
            (UpdateRelease.LookupFailure(detail: "HTTP 429"), "GitHub · HTTP 429"),
            (URLError(.cannotFindHost), "GitHub · DNS"),
            (URLError(.timedOut), "GitHub · Timeout"),
            (URLError(.notConnectedToInternet), "GitHub · Offline"),
            (URLError(.serverCertificateUntrusted), "GitHub · TLS"),
        ]
        for (thrown, expectedDetail) in cases {
            var reads: [URL] = []
            do {
                _ = try await UpdateRelease.lookup(current: "1.19.1") { source in
                    reads.append(source)
                    throw thrown
                }
                Issue.record("Expected primary lookup failure \(expectedDetail)")
            } catch let failure as UpdateRelease.LookupFailure {
                #expect(reads == [UpdateRelease.feed])
                #expect(failure.detail == expectedDetail)
            }
        }

        do {
            _ = try await UpdateRelease.lookup(current: "1.19.1") { _ in Data("{not-json".utf8) }
            Issue.record("Expected malformed JSON lookup failure")
        } catch let failure as UpdateRelease.LookupFailure {
            #expect(failure.detail == "GitHub · JSON")
        }

        await #expect(throws: UpdateFailure.invalid) {
            try await UpdateRelease.lookup(current: "1.19.1") { _ in Data(repeating: 0x20, count: 4097) }
        }

        var tamperedDual = dual
        var tamperedNext = release("1.21.1", minimum: "26.0")
        tamperedNext["assets"] = [[
            "name": "Cydeck-1.21.1-universal.dmg",
            "browser_download_url": "https://other.example/Cydeck-1.21.1-universal.dmg",
            "size": 42,
            "digest": offer.digest,
        ]]
        tamperedDual["next"] = tamperedNext
        let tampered = try JSONSerialization.data(withJSONObject: tamperedDual)
        await #expect(throws: UpdateFailure.invalid) {
            try await UpdateRelease.lookup(current: "1.19.1",
                                           system: .init(majorVersion: 26, minorVersion: 0, patchVersion: 0)) { _ in tampered }
        }
    }

    @Test func feedHostValidationAllowsOnlyOfficialGitHubHTTPSHosts() {
        #expect(UpdateRelease.isTrustedFeedResponse(UpdateRelease.feed))
        #expect(UpdateRelease.isTrustedFeedResponse(URL(string: "https://release-assets.githubusercontent.com/github-production-release-asset/123")))
        for untrusted in [
            nil,
            URL(string: "http://github.com/oozoofrog/cydeck/releases/latest/download/cydeck-update.json"),
            URL(string: "https://evil-github.com/cydeck-update.json"),
            URL(string: "https://github.com.evil.test/cydeck-update.json"),
            URL(string: "https://release-assets.githubusercontent.com.evil.test/123"),
            URL(string: "https://other.example/v1/releases"),
        ] {
            #expect(!UpdateRelease.isTrustedFeedResponse(untrusted))
        }
    }

    private final class StubFeedProtocol: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            guard let client else { return }
            let tag = request.value(forHTTPHeaderField: "User-Agent") ?? ""
            let url = request.url ?? UpdateRelease.feed
            func redirect(to target: String) {
                let next = URL(string: target)!
                var nextRequest = URLRequest(url: next)
                nextRequest.setValue(tag, forHTTPHeaderField: "User-Agent")
                let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1",
                                               headerFields: ["Location": next.absoluteString])!
                client.urlProtocol(self, wasRedirectedTo: nextRequest, redirectResponse: response)
            }
            func send(_ data: Data, status: Int = 200) {
                let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                               headerFields: ["Content-Type": "application/json"])!
                client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                if !data.isEmpty { client.urlProtocol(self, didLoad: data) }
                client.urlProtocolDidFinishLoading(self)
            }
            switch tag {
            case "Cydeck/direct-github":
                send(Data("{\"ok\":true}".utf8))
            case "Cydeck/redirect-github-assets":
                if url == UpdateRelease.feed {
                    redirect(to: "https://release-assets.githubusercontent.com/github-production-release-asset/123")
                } else {
                    send(Data("{\"redirected\":true}".utf8))
                }
            case "Cydeck/redirect-untrusted":
                if url == UpdateRelease.feed {
                    redirect(to: "https://other.example/cydeck-update.json")
                } else {
                    send(Data("{}".utf8))
                }
            case "Cydeck/redirect-http":
                if url == UpdateRelease.feed {
                    redirect(to: "http://github.com/oozoofrog/cydeck/releases/latest/download/cydeck-update.json")
                } else {
                    send(Data("{}".utf8))
                }
            case "Cydeck/http-429":
                send(Data(), status: 429)
            case "Cydeck/bytes-4096":
                send(Data(repeating: 0x20, count: 4096))
            case "Cydeck/bytes-4097":
                send(Data(repeating: 0x20, count: 4097))
            default:
                client.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            }
        }
    }

    @Test func metadataEnforcesSourceRedirectHostAndStreamByteLimit() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubFeedProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let offSource = URL(string: "https://other.example/cydeck-update.json")!
        await #expect(throws: URLError(.badServerResponse)) {
            _ = try await UpdateRelease.metadata(at: offSource, current: "direct-github", session: session)
        }

        let direct = try await UpdateRelease.metadata(at: UpdateRelease.feed, current: "direct-github", session: session)
        #expect(String(decoding: direct, as: UTF8.self) == "{\"ok\":true}")

        let redirected = try await UpdateRelease.metadata(at: UpdateRelease.feed, current: "redirect-github-assets", session: session)
        #expect(String(decoding: redirected, as: UTF8.self) == "{\"redirected\":true}")

        for rejected in ["redirect-untrusted", "redirect-http"] {
            await #expect(throws: URLError(.badServerResponse)) {
                _ = try await UpdateRelease.metadata(at: UpdateRelease.feed, current: rejected, session: session)
            }
        }

        do {
            _ = try await UpdateRelease.metadata(at: UpdateRelease.feed, current: "http-429", session: session)
            Issue.record("Expected HTTP 429 lookup failure")
        } catch let failure as UpdateRelease.LookupFailure {
            #expect(failure.detail == "HTTP 429")
        }

        let exact = try await UpdateRelease.metadata(at: UpdateRelease.feed, current: "bytes-4096", session: session)
        #expect(exact.count == 4096)

        await #expect(throws: UpdateFailure.invalid) {
            _ = try await UpdateRelease.metadata(at: UpdateRelease.feed, current: "bytes-4097", session: session)
        }
    }

    private func sandbox() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    @Test func atomicExchangeKeepsOldAppUntilLaunchAndRollsBackOnFailure() async throws {
        let dir = try sandbox()
        defer { try? FileManager.default.removeItem(at: dir) }
        let installed = dir.appendingPathComponent("Cydeck.app"), staged = dir.appendingPathComponent("staged.app")
        for (url, version) in [(installed, "old"), (staged, "new")] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            try Data(version.utf8).write(to: url.appendingPathComponent("version"))
        }
        func version(_ url: URL) -> String? { try? String(contentsOf: url.appendingPathComponent("version"), encoding: .utf8) }
        await #expect(throws: UpdateFailure.restored) {
            try await UpdateInstaller.replace(installed: installed, candidate: staged) {
                #expect(version(installed) == "new" && version(staged) == "old")
                return false
            }
        }
        #expect(version(installed) == "old" && version(staged) == "new")
        try await UpdateInstaller.replace(installed: installed, candidate: staged) { true }
        #expect(version(installed) == "new" && version(staged) == "old")
        #expect(throws: UpdateFailure.invalid) { try UpdateInstaller.verifySignature(installed, identifier: UpdateInstaller.bundleID) }
        #expect(throws: UpdateFailure.invalid) { try offer.verifyDigest(installed.appendingPathComponent("version")) }
    }

    @MainActor @Test func onlyRetryIsActionableInTheInlineStatus() async throws {
        for phase: UpdatePhase in [.available, .ready, .downloading(64), .verifying, .installing, .restarting,
                                   .complete, .offline, .unavailable, .failed(.invalid), .failed(.restored)] {
            let taps = Signal(0)
            let status = UpdateStatus(notice: .init(phase: phase, release: offer), width: 142, perform: { taps.value += 1 })
            let engine = SwiftalEngine(root: status, viewport: .init(width: 142, height: UpdateStatus.height))
            let scene = await engine.buildScene()
            let retry = phase != .ready && phase.action != nil
            #expect(scene.accessibilityNodes.compactMap(\.focusID) == (retry ? ["update.retry"] : []))
            #expect(engine.handleTap(at: Point2D(x: 10, y: 10)) == retry)
            #expect(taps.value == (retry ? 1 : 0))
        }
    }

    @MainActor @Test func minimumSystemNoticeFitsTheNarrowHUDInEveryLanguage() async {
        for language in L10n.Language.allCases {
            await L10n.withLocale(language.rawValue) {
                let phase = UpdatePhase.requiresSystem(version: "1.20.0", minimum: "26.0")
                let notice = UpdateNotice(phase: phase, release: nil)
                let status = UpdateStatus(notice: notice, width: 56, language: language, perform: {})
                let size = Size2D(width: 56, height: UpdateStatus.height)
                let scene = await SwiftalEngine(root: status, viewport: size).buildScene()
                let lines = scene.textRuns.map(\.text)
                #expect(lines == ["v1.20.0", "macOS 26+"], "\(language)")
                #expect(!lines.joined().contains("…"))
                for run in scene.textRuns {
                    let measured = CoreTextMeasurer.shared.measure(run.text, font: run.font).width
                    #expect(measured <= run.frame.width && run.frame.maxY <= size.height, "\(language)")
                }
                #expect(notice.spokenStatus.hasPrefix(phase.title))
                #expect(scene.accessibilityNodes.contains { $0.identifier == "update.status" && $0.label == notice.spokenStatus })
            }
        }
    }

    @MainActor @Test func inlineUpdatesFitAndHeaderKeepsBodyHeight() async throws {
        let cut = Signal(Set<String>())
        for width: Float in [320, 380] {
            for lang in L10n.Language.allCases {
                await L10n.withLocale(lang.rawValue) {
                    for phase: UpdatePhase in [.checking, .available, .ready, .downloading(64), .offline, .verifying,
                                               .installing, .restarting, .current, .complete, .unavailable, .failed(.invalid),
                                               .failed(.restored), .failed(.install), .failed(.recovery)] {
                        for w in [Float(56), width - 246, width - 112] {
                            let status = UpdateStatus(notice: .init(phase: phase, release: offer),
                                                      width: w, language: lang, perform: {})
                            let size = Size2D(width: w, height: UpdateStatus.height)
                            let scene = await SwiftalEngine(root: status, viewport: size).buildScene()
                            let node = scene.accessibilityNodes.first
                            #expect((node?.help ?? node?.label)?.hasPrefix(phase.title) == true)
                            for run in scene.textRuns {
                                if w == 56, !run.isWhole { cut.update { $0.insert("\(lang.rawValue) \(run.text)") } }
                                #expect(run.isWhole || w == 56 && run.frame.width >= 5 * run.font.size, "\(lang) \(w) \(run.text) at \(run.font.size) in \(run.frame.width) × \(run.frame.height)")
                                #expect(run.frame.maxY <= size.height + 1)
                            }
                        }
                    }
                }
            }
            // These words end in `…` in the narrowest slot. VoiceOver reads the whole status. No other text may be cut.
            #expect(cut.value.sorted() == ["de neuesten Stand", "es Actualización", "es actualizaciones", "fr l’installation", "it Aggiornamento",
                                           "it Installazione", "it aggiornamenti", "pl Sprawdzanie", "pt-BR atualizações"])
            var screen = try PanelFixtures.screen()
            screen.overlayOptions = OverlayHUDOptions(isEnabled: true, style: .xray)
            let streams = SwiftalPanelChartStreams(screen)
            let size = Size2D(width: width, height: 760)
            var state = SwiftalPanelState(data: PanelData(screen), size: CGSize(width: CGFloat(width), height: 760),
                                          anatomyMode: .implants, selectedImplant: .dock, implantBlend: 1,
                                          standalone: true, language: .ko)
            state.softwareUpdate = .init(phase: .ready, release: offer)
            let tapped = Signal<UpdateNotice?>(nil)
            let actions = SwiftalPanelActions(onUpdate: { tapped.value = $0 }, onClose: {})
            let root = SwiftalMainPanelView(state: state, actions: actions, streams: streams)
            let engine = SwiftalEngine(root: root, viewport: size)
            let scene = await engine.buildScene()
            var ordinary = state
            ordinary.softwareUpdate = nil
            let base = SwiftalMainPanelView(state: ordinary, actions: actions, streams: streams)
            let baseline = await SwiftalEngine(root: base, viewport: size).buildScene()
            let row = try #require(baseline.accessibilityNodes.first { $0.identifier == "panel.header" })
            let button = try #require(scene.accessibilityNodes.first { $0.identifier == "update.install" })
            let footer = try #require(baseline.accessibilityNodes.first { $0.identifier == "panel.status" })
            #expect(row.frame.maxY < scene.scrollViewport.y && scene.scrollViewport.maxY <= footer.frame.y)
            let pin = try #require(baseline.accessibilityNodes.first { $0.identifier == "panel.pin" })
            #expect(button.frame.maxX < pin.frame.x && button.frame.y > row.frame.maxY)
            #expect(abs(button.frame.midX - size.width / 2) < 1)
            #expect(abs(button.frame.midY - size.height / 2) < 1)
            #expect(button.frame.width >= 30 && button.frame.height >= 30)
            #expect(scene.accessibilityNodes.compactMap(\.focusID) == ["update.install"])
            #expect(scene.hitRegions.count == 1)
            #expect(scene.scrollRegions.allSatisfy { $0.maxOffset == .zero })
            #expect(button.help?.contains(offer.version) == true)
            #expect(engine.handleTap(at: Point2D(x: button.frame.x + 10, y: button.frame.y + 12)))
            #expect(tapped.value == state.softwareUpdate)
            #expect(baseline.scrollViewport == scene.scrollViewport)
            #expect(scene.primitives.filter(\.isWindowGlass).count == 1)
            if let directory = ProcessInfo.processInfo.environment["CYDECK_UPDATE_SNAPSHOTS"] {
                let snapshot = try await SwiftalSnapshot.render(root: root, viewport: size, scale: 2, clearColor: .clear,
                                                         streams: [streams.cpu, streams.gpu])
                let notice = try #require(state.softwareUpdate)
                let hud = SwiftalOverlayState(presentation: .init(screen: screen, agentActiveRecently: true,
                                                                  options: .init()),
                                              theme: Theme(), update: notice)
                let compact = try await SwiftalSnapshot.render(root: SwiftalOverlayHUDView(state: hud), viewport: hud.viewport,
                                                         scale: 2, clearColor: .clear)
                for (name, image) in [("panel", snapshot.image), ("hud", compact.image)] {
                    let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                    try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name)-\(Int(width)).png"))
                }
            }
        }
    }

    @MainActor @Test func signalOnlyLightsAfterVerificationAndHonorsReduceMotion() async throws {
        var last: Float = 0
        for phase: UpdatePhase in [.available, .downloading(10), .downloading(99), .downloading(100), .verifying, .ready] {
            let echo = try #require(UpdateEcho(phase, reduceMotion: false))
            #expect(echo.density > last)
            last = echo.density
            #expect((phase.action != nil) == (phase == .ready))
            for reduce in [false, true] {
                let screen = try PanelFixtures.screen()
                let hud = SwiftalOverlayState(presentation: .init(screen: screen, agentActiveRecently: true, options: .init()),
                                              theme: Theme(options: .init(reduceMotion: reduce)),
                                              update: .init(phase: phase, release: offer))
                let scene = await SwiftalEngine(root: SwiftalOverlayHUDView(state: hud), viewport: hud.viewport).buildScene()
                let package = phase == .ready
                #expect(scene.spatialLayers.contains { $0.id == "update.cube" } == package)
                let figure = scene.meshes3D.first { $0.id == UpdateRelief.meshID }
                #expect((figure != nil) == package)
                if package { #expect(figure?.mesh.reliefInk?.animated == !reduce) }
                if echo.packageVisible || reduce {
                    let animated = scene.primitives.contains { $0.motion.isAnimated }
                        || scene.particleAttraction?.isAnimating() == true
                    #expect(animated == !reduce)
                }
                #expect(scene.accessibilityNodes.contains { $0.identifier == "update.install" } == (phase == .ready))
                if phase == .ready {
                    if reduce { #expect(scene.particleAttraction == nil) }
                    else { #expect(scene.particleAttraction?.protectedRegion == Rect2D.zero) }
                }
            }
        }
    }

    @MainActor @Test func onlyTheVerifiedCubeCanInstallAndItOwnsItsHitArea() async throws {
        let screen = try PanelFixtures.screen()
        let streams = SwiftalPanelChartStreams(screen)
        let taps = Signal<[UpdateNotice]>([])
        let behind = Signal(0)
        let actions = SwiftalPanelActions(onSelectMetric: { _ in behind.value += 1 },
                                          onSelectAnatomyMode: { _ in behind.value += 1 },
                                          onUpdate: { taps.value.append($0) })
        for width: Float in [320, 380] {
            for mode in AnatomyMode.allCases {
                let size = Size2D(width: width, height: 760)
                var state = SwiftalPanelState(data: PanelData(screen), size: CGSize(width: CGFloat(width), height: 760),
                                              anatomyMode: mode, implantBlend: mode == .implants ? 1 : 0, language: .ko)
                func panel() -> SwiftalEngine {
                    let root = SwiftalMainPanelView(state: state, actions: actions, streams: streams)
                    return SwiftalEngine(root: root, viewport: size)
                }
                let baseline = await panel().buildScene()
                let header = try #require(baseline.accessibilityNodes.first { $0.identifier == "panel.header" })
                func headerText(_ scene: RenderScene) -> [String] {
                    scene.textRuns.filter { $0.frame.maxY <= header.frame.maxY }.map(\.text)
                }
                let ready = UpdateNotice(phase: .ready, release: offer, attemptID: UUID())
                state.softwareUpdate = ready
                let engine = panel()
                let scene = await engine.buildScene()
                let button = try #require(scene.accessibilityNodes.first { $0.identifier == "update.install" })
                #expect(scene.particleAttraction?.protectedRegion == Rect2D.zero)
                #expect(headerText(scene) == headerText(baseline))
                #expect(!scene.accessibilityNodes.contains { $0.identifier == "panel.header" })
                #expect(button.help?.contains(ready.versionLine) == true)
                let point = Point2D(x: button.frame.x + button.frame.width / 2, y: button.frame.y + button.frame.height / 2)
                #expect(button.label == "설치·재실행")
                #expect(engine.hitRegion(at: point)?.cursor == .pointingHand)
                taps.value = []
                for phase: UpdatePhase in [.available, .downloading(63), .downloading(100), .verifying] {
                    state.softwareUpdate = .init(phase: phase, release: offer)
                    let preview = panel()
                    let frame = await preview.buildScene()
                    #expect(!frame.accessibilityNodes.contains { $0.identifier == "update.install" })
                    #expect(!headerText(frame).isEmpty)
                    if case .downloading = phase {
                        #expect(frame.hitRegions.isEmpty)
                        let accessible = frame.accessibilityNodes.first { $0.identifier == "update.status" }
                        #expect(accessible?.label?.contains("%") == true)
                    }
                    if phase == .downloading(100) || phase == .verifying { _ = preview.handleTap(at: point) }
                    #expect(taps.value.isEmpty && behind.value == 0)
                }
                #expect(engine.handleTap(at: point))
                #expect(taps.value == [ready] && behind.value == 0)
                taps.value = []
                engine.setFocus(id: "update.install")
                #expect(engine.activateFocus())
                #expect(taps.value == [ready] && behind.value == 0)
            }
        }
    }

    @MainActor @Test func signalRemainsCenteredWhenAnatomyIsUnavailable() async throws {
        for width: Float in [320, 380] {
            for tab in PanelStratum.allCases {
                var screen = try PanelFixtures.screen()
                screen.overlayOptions = OverlayHUDOptions(isEnabled: true, style: .xray)
                if tab == .system { screen.sample = nil }
                let size = Size2D(width: width, height: 760)
                let streams = SwiftalPanelChartStreams(screen)
                var state = SwiftalPanelState(data: PanelData(screen), size: CGSize(width: CGFloat(width), height: 760),
                                              stratum: tab, standalone: true, language: .ko)
                let taps = Signal<[UpdateNotice]>([])
                let settingsTaps = Signal(0)
                let actions = SwiftalPanelActions(onUpdate: { taps.value.append($0) }, onClose: {},
                                                  onOpenSettings: { settingsTaps.value += 1 })
                func panel() -> SwiftalEngine {
                    SwiftalEngine(root: SwiftalMainPanelView(state: state, actions: actions, streams: streams), viewport: size)
                }
                let baseline = await panel().buildScene()
                let pin = try #require(baseline.accessibilityNodes.first { $0.identifier == "panel.pin" })
                for phase: UpdatePhase in [.downloading(96), .verifying, .ready] {
                    let notice = UpdateNotice(phase: phase, release: offer, attemptID: UUID(),
                                              verifiedAt: phase == .ready ? 255.5 : nil)
                    state.softwareUpdate = notice
                    let engine = panel()
                    let scene = await engine.buildScene()
                    #expect(scene.scrollViewport == baseline.scrollViewport)
                    if phase == .ready {
                        let flow = try #require(scene.particleAttraction)
                        #expect(flow.pulseStart == notice.verifiedAt)
                        #expect(flow.playback == .orbit(commit: nil, release: nil))
                        #expect(flow.protectedRegion == .zero && flow.strength == 1)
                        #expect(abs(flow.center.x - width / 2) < 0.1 && abs(flow.center.y - 380) < 0.1)
                    } else {
                        #expect(scene.particleAttraction == nil)
                        #expect(!scene.meshes3D.contains { $0.id == UpdateRelief.meshID })
                    }
                    #expect(!scene.accessibilityNodes.contains { $0.identifier == "panel.pin" })
                    #expect(scene.spatialLayers.contains { $0.id == "update.cube" } == (phase == .ready))
                    let buttons = scene.accessibilityNodes.filter { $0.identifier == "update.install" }
                    #expect(buttons.count == (phase == .ready ? 1 : 0))
                    let header = try #require(baseline.accessibilityNodes.first { $0.identifier == "panel.header" })
                    if phase != .ready {
                        #expect(scene.hitRegions.isEmpty)
                        let current = try #require(scene.accessibilityNodes.first { $0.identifier == "update.status" })
                        #expect(current.label?.contains(offer.version) == true)
                    }
                    let labels = scene.textRuns.filter { $0.frame.maxY <= header.frame.maxY }.map(\.text)
                    #expect(labels.contains { $0.contains("96%") } == (phase == .downloading(96)))
                    if let button = buttons.first {
                        let f = button.frame
                        #expect(f.width >= 44 && f.height >= 44 && f.maxX < pin.frame.x)
                        let toggle = try #require(baseline.accessibilityNodes.first { $0.identifier == PanelFocus.menuBarToggle.id })
                        #expect(!engine.handleTap(at: Point2D(x: toggle.frame.midX, y: toggle.frame.midY)))
                        #expect(settingsTaps.value == 0 && taps.value.isEmpty)
                        #expect(abs(f.midX - size.width / 2) < 0.1 && abs(f.midY - size.height / 2) < 0.1)
                        #expect(engine.handleTap(at: Point2D(x: f.x + 6, y: f.midY)))
                        #expect(taps.value == [notice])
                    } else {
                        _ = engine.handleTap(at: Point2D(x: pin.frame.x - 18, y: pin.frame.midY))
                        #expect(taps.value.isEmpty)
                    }
                }
            }
        }
    }

    @MainActor @Test func verifiedInstallTargetIsExclusive() async throws {
        var screen = try PanelFixtures.screen()
        let streams = SwiftalPanelChartStreams(screen)
        for width: CGFloat in [320, 380] {
            let options = DisplayOptions(reduceMotion: width == 320, increaseContrast: width == 380)
            let theme = Theme(options: options)
            for phase: UpdatePhase in [.available, .downloading(90), .offline, .verifying, .ready] {
                let notice = UpdateNotice(phase: phase, release: offer)
                let requests = Signal<[UpdateNotice]>([])
                let perform: @Sendable (UpdateNotice) -> Void = { item in MainActor.assumeIsolated { requests.value.append(item) } }
                func check(_ engine: SwiftalEngine) async throws {
                    requests.value = []
                    let scene = await engine.buildScene()
                    #expect(scene.accessibilityNodes.contains { $0.identifier == "update.status" })
                    #expect(scene.hitRegions.count == (phase == .ready ? 1 : 0))
                    if phase == .downloading(90) {
                        #expect(scene.textRuns.contains { $0.text.contains("90%") })
                    }
                    #expect(!engine.handleTap(at: Point2D(x: 2, y: 2)))
                    let buttons = scene.accessibilityNodes.compactMap(\.focusID)
                    if phase == .ready {
                        #expect(buttons == ["update.install"])
                        let cube = try #require(scene.spatialLayers.first { $0.id == "update.cube" })
                        let viewport = try #require(scene.viewports3D.first { $0.id == cube.viewportID })
                        let focus = SIMD3<Float>(cube.frame.midX, cube.frame.midY, 0)
                        let projected = viewport.camera.project(focus, viewport: viewport.frame.size)
                        #expect(abs(projected.x - focus.x) < 0.01 && abs(projected.y - focus.y) < 0.01)
                        #expect(engine.handleTap(at: Point2D(x: cube.frame.midX, y: cube.frame.midY)))
                    } else {
                        #expect(buttons.isEmpty)
                    }
                }
                for style in OverlayStyle.allCases {
                    screen.overlayOptions.style = style
                    let presentation = OverlayPresentation(screen: screen, agentActiveRecently: true,
                                                           options: options)
                    let hud = SwiftalOverlayState(presentation: presentation, theme: theme, update: notice)
                    try await check(SwiftalEngine(root: SwiftalOverlayHUDView(state: hud, onUpdate: perform), viewport: hud.viewport))
                }
                for tab in PanelStratum.allCases {
                    let state = SwiftalPanelState(data: PanelData(screen), theme: theme, size: .init(width: width, height: 760),
                                                  stratum: tab, softwareUpdate: notice)
                    let root = SwiftalMainPanelView(state: state, actions: .init(onUpdate: perform), streams: streams)
                    try await check(SwiftalEngine(root: root, viewport: .init(width: Float(width), height: 760)))
                }
            }
        }
    }

    @MainActor @Test func retryInThePanelUsesTheCurrentNotice() async throws {
        let screen = try PanelFixtures.screen()
        let streams = SwiftalPanelChartStreams(screen)
        let failure = UpdateNotice(phase: .unavailable, release: nil)
        let requests = Signal<[UpdateNotice]>([])
        let state = SwiftalPanelState(data: PanelData(screen), size: .init(width: 320, height: 760), softwareUpdate: failure)
        let actions = SwiftalPanelActions(onUpdate: { notice in MainActor.assumeIsolated { requests.value.append(notice) } })
        let root = SwiftalMainPanelView(state: state, actions: actions, streams: streams)
        let engine = SwiftalEngine(root: root, viewport: .init(width: 320, height: 760))
        let scene = await engine.buildScene()
        let button = try #require(scene.accessibilityNodes.first { $0.identifier == "update.retry" })
        #expect(engine.handleTap(at: Point2D(x: button.frame.midX, y: button.frame.midY)))
        #expect(requests.value == [failure])
    }

    @MainActor @Test func installPressInTheOpenPanelReachesTheApp() async throws {
        let fixture = try ThemeHostFixture(.cydeck)
        defer { fixture.tearDown() }
        try await waitUntil { fixture.model.screen.sample != nil }
        let panel = PanelHost(id: "install-press", model: fixture.model, theme: Theme(options: .init(reduceMotion: true)),
                              confirm: { _, _ in })
        var requests: [UpdateNotice] = []
        panel.onUpdate = { requests.append($0) }
        panel.open(on: nil)
        defer { panel.softwareUpdate = nil; panel.close() }
        panel.attachExposedContent()
        let ready = UpdateNotice(phase: .ready, release: offer, attemptID: UUID())
        panel.softwareUpdate = ready
        let host = try #require(panel.swiftalHostView)
        func install() -> Rect2D? {
            host.engine.latestScene?.accessibilityNodes.first { $0.identifier == "update.install" }?.frame
        }
        try await waitUntil { install() != nil }
        let button = try #require(install())
        let press = try #require(host.metalView.onPointerTap)
        #expect(press(Point2D(x: button.midX, y: button.midY)))
        try await waitUntil { !requests.isEmpty }
        #expect(requests == [ready])
    }

    @Test func handoffKeepsTheCubeAtItsScreenPositionAcrossDisplayOrigins() throws {
        let source = CGRect(x: -1040, y: 675, width: 380, height: 210)
        let request = UpdateHandoff(frame: source, focus: Point2D(x: 190, y: 105))
        let decoded = try #require(UpdateHandoff(arguments: ["CydeckMenu"] + request.arguments))
        #expect(request == decoded && !decoded.isHUD)
        let hud = UpdateHandoff(frame: source, focus: Point2D(x: 47, y: 35), hud: true)
        #expect(UpdateHandoff(arguments: hud.arguments) == hud)
        let receipt = try JSONEncoder().encode(hud)
        #expect(try JSONDecoder().decode(UpdateHandoff.self, from: receipt).isHUD)
        let legacy = try JSONEncoder().encode(request)
        #expect(try !JSONDecoder().decode(UpdateHandoff.self, from: legacy).isHUD)
        let bounds = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        let placement = decoded.placement(size: CGSize(width: 320, height: 760), in: bounds)
        #expect(bounds.contains(placement.frame))
        #expect(placement.frame.minX + CGFloat(placement.focus.x) == request.cube.x)
        #expect(placement.frame.maxY - CGFloat(placement.focus.y) == request.cube.y)
        #expect(UpdateHandoff(arguments: [UpdateHandoff.flag,"0","nan","0","0"]) == nil)
        #expect(UpdateHandoff(arguments: [UpdateHandoff.flag,"0"]) == nil)
    }

    @MainActor @Test func updateHasOneMovingFocusUntilTheNewSceneArrives() async throws {
        let screen = try PanelFixtures.screen()
        let streams = SwiftalPanelChartStreams(screen)
        let size = Size2D(width: 380, height: 760)
        var state = SwiftalPanelState(data: PanelData(screen), size: CGSize(width: 380, height: 760),
                                      standalone: true, language: .ko)
        func scene(_ phase: UpdatePhase, _ transit: UpdateTransit? = nil) async -> RenderScene {
            state.softwareUpdate = UpdateNotice(phase: phase, release: offer, verifiedAt: 12, transit: transit)
            let view = SwiftalMainPanelView(state: state, streams: streams)
            return await SwiftalEngine(root: view, viewport: size).buildScene()
        }
        let ready = await scene(.ready)
        let center = try #require(ready.particleAttraction?.center)
        for phase: UpdatePhase in [.installing, .restarting] {
            let departing = await scene(phase, .departing(commit: 13, release: 16))
            let flow = try #require(departing.particleAttraction)
            #expect(flow.playback == .orbit(commit: 13, release: 16))
            #expect(flow.center == center && flow.pulseStart == 12 && flow.focalDiameter > 0)
            #expect(departing.spatialLayers.contains { $0.id == "update.cube" })
            #expect(!departing.accessibilityNodes.contains { $0.identifier == "update.install" })
            #expect(departing.accessibilityNodes.contains { $0.identifier == "update.status" })
        }
        let receiving = await scene(.complete, .arriving(origin: center, release: 16))
        #expect(receiving.particleAttraction?.playback == .burst)
        #expect(receiving.particleAttraction?.pulseStart == 16 && receiving.particleAttraction?.center == center)
        #expect(!receiving.spatialLayers.contains { $0.id == "update.cube" })
        #expect(receiving.hitRegions.isEmpty)
        for phase: UpdatePhase in [.complete, .failed(.restored)] {
            let recovered = await scene(phase)
            #expect(recovered.particleAttraction == nil)
            #expect(recovered.accessibilityNodes.contains { $0.identifier == "panel.header" })
        }
    }

    @Test func altBowsTowardTheCubeWithoutTurningTheShoulders() {
        let normal = simd_normalize(UpdateRig.bowed([0, 21, 12]) - UpdateRig.bowed([0, 21, 2]))
        #expect(abs(normal.x) < 0.001 && normal.y > 0 && normal.z > 0)
        #expect(UpdateRig.shoulder.y == UpdateRig.rightShoulder.y)
        #expect(UpdateRig.shoulder.z == UpdateRig.rightShoulder.z)
    }

    @Test func altLeavesTheMouthAndEyesUnlit() throws {
        let bounds = Rect2D(width: 150, height: 100)
        let pose = UpdatePose(focus: .init(x: 75, y: 52), spread: bounds.width, side: 52)
        let echo = try #require(UpdateEcho(.ready, reduceMotion: true))
        var out = PrimitiveEmitter(bounds: bounds)
        echo.draw(&out, in: bounds, pose: pose, rig: UpdateRig(pose))
        let mouth = Rect2D(x: 72, y: 29.3, width: 6, height: 2.5)
        let chin = Rect2D(x: 72, y: 32, width: 6, height: 4)
        let ridge = Rect2D(x: 73, y: 22, width: 4, height: 6)
        func light(_ rect: Rect2D) -> Float {
            out.primitives.filter { rect.contains(.init(x: $0.param0, y: $0.param1)) }
                .map(\.fill.a).max() ?? 0
        }
        #expect(light(chin) > 0.45)
        #expect(light(mouth) == 0)
        #expect(light(ridge) > 0 && light(ridge) < 0.3)
        for x: Float in [70, 78] {
            #expect(light(.init(x: x, y: 22.7, width: 2, height: 1.8)) == 0)
            #expect(light(.init(x: x, y: 19, width: 2, height: 3)) < 0.32)
        }
    }

    @Test func fingersStayJoinedAndSeparateInTheFinalProjection() throws {
        let model = try #require(UpdateModel.load())
        for side: Float in [-1, 1] {
            let tips = model.vertices.indices.filter {
                let v = model.vertices[$0]
                return v.fingertip != 0 && v.p.x * side > 0
            }
            #expect(tips.count == 5)
            #expect(Set(tips.map { model.vertices[$0].fingertip }) == [1,2,3,4,5])
            var projected = [SIMD2<Float>]()
            for i in tips {
                let tip = model.vertices[i]
                #expect(tip.part == .hand && tip.wristWeight > 0.99)
                let point = SIMD2(tip.p.x, tip.p.y - UpdateEcho.package.midY) * (260 / (260 - tip.p.z))
                #expect(point.y > 0)
                #expect(projected.allSatisfy { simd_distance($0, point) > 1 })
                projected.append(point)
            }
            // All five tips must be reachable through the same indexed
            // hand surface, including the transition into the forearm.
            var neighbors: [Int: Set<Int>] = [:]
            for i in stride(from: 0, to: model.indices.count, by: 3) {
                let a = Int(model.indices[i]), b = Int(model.indices[i+1]), c = Int(model.indices[i+2])
                guard model.vertices[a].part == .hand else { continue }
                neighbors[a, default: []].formUnion([b,c])
                neighbors[b, default: []].formUnion([a,c])
                neighbors[c, default: []].formUnion([a,b])
            }
            var stack = [try #require(tips.first)]
            var connected = Set<Int>()
            while let v = stack.popLast() {
                if connected.insert(v).inserted { stack += neighbors[v, default: []] }
            }
            #expect(connected.isSuperset(of: tips))
            #expect(connected.contains { model.vertices[$0].wristWeight == 0 })
        }
    }

    @Test func supportingHandStaysJoinedThroughExpansionAndReversal() throws {
        let wrist = UpdateRig.wrist, elbow = UpdateRig.elbow
        let model = try #require(UpdateModel.load())
        let tip = try #require(model.vertices.first { $0.fingertip == 3 && $0.p.x < 0 }).p
        let panel = UpdatePose(focus: Point2D(x: 190, y: 300), spread: 260, side: 50)
        for xray in [true, false] {
            let hud = UpdatePose.compact(xray: xray, bounds: Rect2D(width: 292, height: xray ? 88 : 48))
            var previous = UpdateRig(hud).skin(tip, wristWeight: 1)
            #expect(previous.x > 0)
            for step in 0...32 {
                let t = Float(step) / 32
                let rig = UpdateRig(hud.toward(panel, at: t))
                let reverse = UpdateRig(panel.toward(hud, at: 1 - t))
                let root = rig.skin(wrist, wristWeight: 1)
                #expect(simd_distance(rig.forearm(wrist), root) < 0.001)
                #expect(simd_distance(rig.upperArm(elbow), rig.forearm(elbow)) < 0.001)
                #expect(abs(simd_distance(root, rig.upperArm(elbow)) - simd_distance(wrist, elbow)) < 0.001)
                let fingertip = rig.skin(tip, wristWeight: 1)
                #expect(simd_distance(fingertip, reverse.skin(tip, wristWeight: 1)) < 0.001)
                #expect(simd_distance(fingertip, previous) < 1)
                previous = fingertip
            }
        }
    }

    @MainActor @Test func cubeTurnsWithoutLayoutAndFreezesUnderReduceMotion() async throws {
        let renderer = try MetalBackgroundRenderer()
        let size = Size2D(width: 320, height: 208)
        for reduce in [false, true] {
            let pose = UpdatePose(focus: .init(x: size.width / 2, y: size.height / 2), spread: 160, side: 52)
            let signal = UpdateSignal(echo: try #require(UpdateEcho(.ready, reduceMotion: reduce)),
                                      pose: pose, size: size, options: .init(reduceMotion: reduce),
                                      animated: !reduce, install: {})
            let root = Viewport3D(id: "test.update", depthBuffer: .off) { signal }
            let engine = SwiftalEngine(root: root, consumer: renderer, viewport: size, scale: 2)
            let scene = await engine.buildScene()
            let button = try #require(scene.accessibilityNodes.first { $0.identifier == "update.install" })
            let f = button.frame
            #expect(abs(f.midX - size.width / 2) < 0.1 && abs(f.midY - size.height / 2) < 0.1)
            let cube = try #require(scene.spatialLayers.first { $0.id == "update.cube" })
            let dots = scene.primitives.filter { $0.scrollGroup == cube.groupId }
            if reduce {
                #expect(!dots.isEmpty && dots.allSatisfy { $0.isSpinningPoint && !$0.motion.isAnimated })
                #expect(Set(dots.map(\.motion.pivot)).count == 1)
                #expect(Set(dots.map(\.cornerRadius)).count > 4)
            } else {
                // The rotating glass and forming edges now share the Metal ray intersection.
                #expect(dots.isEmpty)
                let prism = try #require(scene.particleAttraction?.orbitLight?.prism)
                #expect(prism.rate != 0 && prism.side < f.width / 3)
            }
            let crop = CGRect(x: CGFloat(f.x * 2), y: CGFloat(f.y * 2),
                              width: CGFloat(f.width * 2), height: CGFloat(f.height * 2))
            func box(at time: Double) async throws -> Data {
                let image = try await renderer.renderOffscreen(scene: scene, animationClock: time)
                // CGImage crops retain the parent stride. Between rows the
                // provider includes shoulder pixels on a separate hold clock.
                let part = try #require(image.cropping(to: crop))
                let data = try #require(part.dataProvider?.data) as Data
                let rowBytes = part.width * part.bitsPerPixel / 8
                var pixels = Data(capacity: rowBytes * part.height)
                for row in 0..<part.height {
                    let start = row * part.bytesPerRow
                    pixels.append(data[start..<(start + rowBytes)])
                }
                return pixels
            }
            let start = try await box(at: 0)
            let turned = try await box(at: 0.4)
            #expect((start == turned) == reduce)
            let wrapped = try await box(at: GPUMotionClock.wrapPeriod + 22)
            let waiting = try await box(at: 22)
            #expect(wrapped == waiting)
            let spinning = try await box(at: 22.45)
            #expect((waiting == spinning) == reduce)
            #expect(engine.layoutPassCount == 1)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_UPDATE_NETWORK_TEST"] == "1"))
    func releasedImagePassesAllProductionChecks() async throws {
        let dir = try sandbox()
        defer { try? FileManager.default.removeItem(at: dir) }
        let current = try await UpdateRelease.latest(current: "0.0.0")
        let release = try #require(current)
        let disk = dir.appendingPathComponent(release.fileName)
        let progress = Signal(0)
        try await release.download(to: disk) { if (1..<100).contains($0) { progress.value = $0 } }
        #expect(progress.value > 0)
        // Simulate a kill after the first third was flushed. GitHub may use either
        // a partial response or a full response via the signed redirect.
        let partial = try FileHandle(forWritingTo: disk)
        try partial.truncate(atOffset: UInt64(release.bytes / 3))
        try partial.close()
        let resumed = Signal(-1)
        try await release.download(to: disk) { value in
            if resumed.peek() < 0 { resumed.value = value }
        }
        #expect(resumed.peek() == 33)
        let app = try await UpdateInstaller.stage(release, disk: disk, in: dir)
        let hasExecutable = FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/MacOS/Cydeck").path)
            || FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/MacOS/CydeckMenu").path)
        #expect(hasExecutable)
        print("Verified release \(release.version), \(release.bytes) bytes with intermediate progress \(progress.value)%")
    }

    /// Input must point to a packaged test copy, never the running installation. Launch another
    /// private copy and terminate only that instance once it has acknowledged the startup token.
    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_UPDATE_LAUNCH_APP"] != nil))
    func packagedAppConfirmsRelaunch() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["CYDECK_UPDATE_LAUNCH_APP"])
        let dir = try sandbox()
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = dir.appendingPathComponent("Cydeck.app", isDirectory: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: app)
        let probe = LaunchProbe()
        let ready = await probe.launch(app)
        try #require(ready)
        try await probe.finish()
    }

    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_UPDATE_HANDOFF_APP"] != nil))
    func replacementPresentsTheBurstBeforeConfirmingLaunch() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["CYDECK_UPDATE_HANDOFF_APP"])
        let dir = try sandbox()
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = dir.appendingPathComponent("Cydeck.app", isDirectory: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: app)
        let probe = LaunchProbe()
        // Opt in on a Mac with its compact HUD enabled. Never change the user's defaults.
        let hud = ProcessInfo.processInfo.environment["CYDECK_UPDATE_HANDOFF_HUD"] == "1"
        try probe.requestHandoff(to: app, hud: hud)
        let ready = await probe.launch(app)
        try #require(ready)
        try await probe.finish()
    }

    /// Only the startup handshake decides whether to keep the new bundle. Stopping the test
    /// instance is a separate assertion after the installer commits the swap.
    @MainActor private final class LaunchProbe {
        private var instance: NSRunningApplication?
        private var handoff: UpdateHandoff?
        private var storage: UpdateStorage?
        private var releases: [Double] = []

        func requestHandoff(to app: URL, hud: Bool = false) throws {
            let screen = try #require(NSScreen.main?.visibleFrame)
            let frame = CGRect(x: screen.maxX - 400, y: screen.maxY - 760, width: 380, height: 760)
            handoff = UpdateHandoff(frame: frame, focus: Point2D(x: 190, y: 210), hud: hud)
            let live = try #require(UpdateStorage.live(installed: app.resolvingSymlinksInPath()))
            storage = live
        }

        func launch(_ url: URL) async -> Bool {
            instance = await SoftwareUpdate.launchReplacement(at: url, reopenPanel: handoff.map { !$0.isHUD } ?? false,
                handoff: handoff) { self.releases.append($0) }
            if let handoff, let storage, instance != nil {
                let confirmed = GPUMotionClock.now()
                let arrival = storage.load()
                #expect(releases.count == 1)
                if let release = releases.first { #expect(confirmed >= release + 0.65) }
                #expect(arrival?.burstAt != nil && arrival?.geometry == handoff)
                if handoff.isHUD { #expect(MotionJournal(storage).load()?.mode == .compact) }
            }
            return instance?.isFinishedLaunching == true
        }

        func finish() async throws {
            let app = try #require(instance)
            defer { if let storage { try? FileManager.default.removeItem(at: storage.root) } }
            if let storage {
                for _ in 0..<90 {
                    if storage.load()?.burstAt == nil { break }
                    try await Task.sleep(for: .milliseconds(50))
                }
                let receipt = storage.load()
                #expect(receipt?.burstAt == nil && receipt?.phase == .complete)
                if handoff?.isHUD == true { #expect(MotionJournal(storage).load()?.mode == .compact) }
                print("Handoff received \(releases.count) release signal(s), final state \(String(describing: receipt?.phase))")
            }
            print("Relaunch acknowledged by PID \(app.processIdentifier)")
            app.terminate()
            for _ in 0..<300 where !app.isTerminated { try await Task.sleep(for: .milliseconds(50)) }
            #expect(app.isTerminated)
        }
    }

    /// Wait past the former 12-second timer on a disposable signed app before activating its cube.
    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_UPDATE_PRIOR"] != nil))
    func signedReleaseWaitsForCubeActivation() async throws {
        let prior = try #require(ProcessInfo.processInfo.environment["CYDECK_UPDATE_PRIOR"])
        let dir = try sandbox()
        defer { try? FileManager.default.removeItem(at: dir) }
        let installed = dir.appendingPathComponent("Cydeck.app")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: prior), to: installed)
        let info = installed.appendingPathComponent("Contents/Info.plist")
        let current = try #require(NSDictionary(contentsOf: info)?["CFBundleShortVersionString"] as? String)
        let probe = LaunchProbe()
        let storage = UpdateStorage(root: dir.appendingPathComponent("continuity"))
        var operations = SoftwareUpdate.Operations()
        operations.latest = { try await UpdateRelease.latest(current: current) }
        operations.prepare = { release, report, _ in
            try await UpdateInstaller.prepare(release, installed: installed, storage: storage, report: report)
        }
        operations.commit = { prepared, _ in
            try await UpdateInstaller.commit(prepared, installed: installed) { await probe.launch(installed) }
        }
        var finished = false
        operations.terminate = { finished = true }
        let suite = "cydeck-update-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let subject = SoftwareUpdate(operations: operations, defaults: defaults, storage: storage,
                                     display: { .init(reduceMotion: true) })
        await subject.check()
        let target = try #require(subject.notice?.release?.version)
        let ready = try #require(subject.notice)
        #expect(ready.phase == .ready)
        try await Task.sleep(for: .seconds(15))
        #expect(!finished)
        #expect(NSDictionary(contentsOf: info)?["CFBundleShortVersionString"] as? String == current)
        if finished {
            try await probe.finish()
            return
        }
        #expect(subject.notice == ready)
        #expect(storage.load()?.approval == nil)
        print("No exchange before cube activation after 15 seconds on \(current)")
        let install = try #require(subject.act(ready))
        #expect(subject.act(ready) == nil)
        await install.value
        #expect(finished)
        try await probe.finish()
        #expect(NSDictionary(contentsOf: info)?["CFBundleShortVersionString"] as? String == target)
        try UpdateInstaller.verifySignature(installed, identifier: UpdateInstaller.bundleID)
        print("Cube-confirmed installation from \(current) to \(target) verified")
    }

    /// Exercise the complete public download → atomic replacement → relaunch pipeline against a
    /// disposable copy of a previous signed release. Never target the source or the installed app.
    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_UPDATE_PRIOR"] != nil))
    func upgradeCopyOfPreviousRelease() async throws {
        let prior = try #require(ProcessInfo.processInfo.environment["CYDECK_UPDATE_PRIOR"])
        let dir = try sandbox()
        defer { try? FileManager.default.removeItem(at: dir) }
        let installed = dir.appendingPathComponent("Cydeck.app", isDirectory: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: prior), to: installed)
        let info = installed.appendingPathComponent("Contents/Info.plist")
        let current = try #require(NSDictionary(contentsOf: info)?["CFBundleShortVersionString"] as? String)
        let latest = try await UpdateRelease.latest(current: current)
        let release = try #require(latest)
        let probe = LaunchProbe()
        if ProcessInfo.processInfo.environment["CYDECK_UPDATE_HANDOFF_APP"] != nil {
            try probe.requestHandoff(to: installed)
        }
        let storage = UpdateStorage(root: dir.appendingPathComponent("continuity"))
        let first = try await UpdateInstaller.prepare(release, installed: installed, storage: storage, report: { _ in })
        let prepared = try await UpdateInstaller.prepare(release, installed: installed, storage: storage) {
            #expect($0 == .verifying)
        }
        #expect(first.candidate == prepared.candidate)
        #expect(NSDictionary(contentsOf: info)?["CFBundleShortVersionString"] as? String == current)
        #expect(FileManager.default.fileExists(atPath: prepared.candidate.path))
        try await UpdateInstaller.commit(prepared, installed: installed) {
            await probe.launch(installed)
        }
        #expect(!FileManager.default.fileExists(atPath: prepared.folder.path))
        print("Upgrade from \(current) to \(release.version) committed")
        try await probe.finish()
        #expect(NSDictionary(contentsOf: info)?["CFBundleShortVersionString"] as? String == release.version)
        try UpdateInstaller.verifySignature(installed, identifier: UpdateInstaller.bundleID)
    }

    @MainActor @Test func lowPowerModeFallsBackToInlineStatusAndStaticCube() async throws {
        let stasis = DisplayOptions(load: .stasis)
        let theme = Theme(options: stasis)
        #expect(!stasis.reduceMotion && stasis.still)

        for phase: UpdatePhase in [.available, .downloading(45), .verifying, .ready] {
            let notice = UpdateNotice(phase: phase, release: offer, verifiedAt: phase == .ready ? 2 : nil, signalAt: 1)
            #expect(!notice.holdsScreen(stasis))
            #expect(notice.showsStatus(stasis))
        }

        let screen = try PanelFixtures.screen()
        let streams = SwiftalPanelChartStreams(screen)
        let panelSize = CGSize(width: S.panelWidth, height: S.panelHeight)
        let panelViewport = Size2D(width: Float(panelSize.width), height: Float(panelSize.height))

        for phase: UpdatePhase in [.downloading(45), .verifying] {
            let notice = UpdateNotice(phase: phase, release: offer, signalAt: 1)
            let state = SwiftalPanelState(data: PanelData(screen), theme: theme, size: panelSize,
                                          softwareUpdate: notice, language: .ko)
            let panelScene = await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: streams),
                                           viewport: panelViewport).buildScene()
            #expect(panelScene.accessibilityNodes.contains { $0.identifier == "update.status" })
            #expect(panelScene.particleAttraction == nil)
            #expect(!panelScene.spatialLayers.contains { $0.id == "update.cube" })
            #expect(!panelScene.meshes3D.contains { $0.id == UpdateRelief.meshID })
            #expect(panelScene.textRuns.contains { $0.text.contains("v\(offer.version)") })
            if case .downloading(let pct) = phase {
                #expect(panelScene.textRuns.contains { $0.text.contains("\(pct)%") })
            }

            let hud = SwiftalOverlayState(presentation: .init(screen: screen, agentActiveRecently: true, options: .init()),
                                          theme: theme, update: notice, language: .ko)
            let hudScene = await SwiftalEngine(root: SwiftalOverlayHUDView(state: hud), viewport: hud.viewport).buildScene()
            #expect(hudScene.accessibilityNodes.contains { $0.identifier == "update.status" })
            #expect(hudScene.particleAttraction == nil)
            #expect(!hudScene.spatialLayers.contains { $0.id == "update.cube" })
            #expect(!hudScene.meshes3D.contains { $0.id == UpdateRelief.meshID })
            #expect(hudScene.textRuns.contains { $0.text.contains("v\(offer.version)") })
            if case .downloading(let pct) = phase {
                #expect(hudScene.textRuns.contains { $0.text.contains("\(pct)%") })
            }
        }

        let ready = UpdateNotice(phase: .ready, release: offer, verifiedAt: 2, signalAt: 1)
        let readyPanel = SwiftalPanelState(data: PanelData(screen), theme: theme, size: panelSize,
                                           softwareUpdate: ready, language: .ko)
        let readyPanelScene = await SwiftalEngine(root: SwiftalMainPanelView(state: readyPanel, streams: streams),
                                            viewport: panelViewport).buildScene()
        let readyHUD = SwiftalOverlayState(presentation: .init(screen: screen, agentActiveRecently: true, options: .init()),
                                           theme: theme, update: ready, language: .ko)
        let readyHUDScene = await SwiftalEngine(root: SwiftalOverlayHUDView(state: readyHUD),
                                          viewport: readyHUD.viewport).buildScene()
        for scene in [readyPanelScene, readyHUDScene] {
            #expect(scene.spatialLayers.contains { $0.id == "update.cube" })
            #expect(scene.accessibilityNodes.contains { $0.identifier == "update.install" })
            #expect(scene.accessibilityNodes.contains { $0.identifier == "update.status" })
            #expect(scene.textRuns.contains { $0.text.contains("v\(offer.version)") })
            #expect(scene.particleAttraction == nil)
            let figure = try #require(scene.meshes3D.first { $0.id == UpdateRelief.meshID })
            #expect(figure.mesh.reliefInk?.animated == false)
            #expect(!scene.primitives.contains { $0.motion.isAnimated })
        }

        // SoftwareUpdate skips the 8s assembly gate and omits the .departing burst under stasis.
        let dir = try sandbox()
        defer { try? FileManager.default.removeItem(at: dir) }
        var operations = SoftwareUpdate.Operations()
        operations.latest = { [offer] in offer }
        operations.prepare = { release, report, _ in
            await report(.verifying)
            return UpdateInstaller.Prepared(release: release, folder: dir)
        }
        var committed = false
        operations.commit = { _, _ in committed = true }
        operations.terminate = {}
        let suite = "cydeck-lowpower-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(PanelAppearance.cydeck.rawValue, forKey: "panelAppearance")
        let subject = SoftwareUpdate(operations: operations, defaults: defaults, now: { 10 },
                                     display: { stasis })
        await subject.check()
        let offered = try #require(subject.notice)
        #expect(offered.phase == .ready)
        #expect(!offered.assembling)
        let install = try #require(subject.act(offered))
        #expect(subject.notice?.phase == .installing)
        #expect(subject.notice?.transit == nil)
        await install.value
        #expect(committed)
    }
}
