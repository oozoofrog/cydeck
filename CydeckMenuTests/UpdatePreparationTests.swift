import Foundation
import CydeckCore
import Testing
@testable import CydeckMenu

@MainActor
struct UpdatePreparationTests {
    /// Every run has its own defaults and staging directory. No test opens an alert or replaces an app.
    @MainActor private final class Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "cydeck.test." + UUID().uuidString
        var offer: UpdateRelease? = .init(version: "9.0.0", bytes: 100, digest: "example")
        var checks = 0
        var stages = 0
        var commits = 0
        var terminations = 0
        var failPreparation = false
        var failCommit: UpdateFailure?
        var duringLookup: (() async throws -> Void)?
        var duringPrepare: (() async throws -> Void)?
        var afterVerification: (() -> Void)?
        var lastProgress: UpdateInstaller.Progress?
        var lastFolder: URL?
        var subject: SoftwareUpdate!

        var clock = 1000.0
        var display = DisplayOptions(reduceMotion: true)
        init(animated: Bool = false) throws {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            var operations = SoftwareUpdate.Operations()
            operations.latest = { [unowned self] in
                checks += 1
                try await duringLookup?()
                return offer
            }
            operations.prepare = { [unowned self] release, report, received in
                stages += 1
                lastProgress = report
                #expect(subject.notice?.phase == .available)
                await report(.downloading(0))
                let exact = (release.bytes*55+99)/100
                if exact * 100 / release.bytes == 55 {
                    await received(exact)
                    #expect(subject.notice?.receivedBytes == exact)
                } else {
                    await report(.downloading(55))
                }
                await report(.downloading(3))
                #expect(subject.notice?.phase == .downloading(55))
                await report(.offline)
                #expect(subject.notice?.phase == .offline)
                if release.bytes == 100 { #expect(subject.notice?.receivedBytes == 55) }
                await report(.downloading(0))
                #expect(subject.notice?.phase == .downloading(0))
                await report(.verifying)
                await report(.downloading(89))
                #expect(subject.notice?.phase == .verifying)
                if let duringCheck = subject.notice {
                    #expect(subject.act(duringCheck) == nil)
                }
                try await duringPrepare?()
                if failPreparation { throw UpdateFailure.invalid }
                let folder = root.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                lastFolder = folder
                afterVerification?()
                return UpdateInstaller.Prepared(release: release, folder: folder)
            }
            operations.commit = { [unowned self] staged, _ in
                #expect(subject.notice?.phase == .installing)
                commits += 1
                await staged.discard()
                if let failCommit { throw failCommit }
            }
            operations.terminate = { [unowned self] in terminations += 1 }
            display.reduceMotion = !animated
            subject = SoftwareUpdate(operations: operations, defaults: try #require(UserDefaults(suiteName: suite)),
                                     now: { [unowned self] in clock }, display: { [unowned self] in display })
        }

        deinit {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }

    @Test func demUsesMechanicalAssemblyAndNeverWaitsForAlt() async throws {
        let f = try Fixture(animated: true)
        let defaults = try #require(UserDefaults(suiteName: f.suite))
        defaults.set(PanelAppearance.dem.rawValue, forKey: "panelAppearance")
        let updates = try #require(f.subject)
        await updates.check(manual: true)
        let forming = try #require(updates.notice)
        // DEM runs its snappy 2.0 s 6 o'Clock PTO mechanical assembly (never 8.0 s CYDECK ALT).
        #expect(forming.assembling && !forming.canInstall && forming.transit == nil)
        #expect(updates.act(forming) == nil && f.commits == 0)

        f.clock += HistoryUpdateBay.assemblyDuration + 0.05
        updates.refreshAssembly()
        let ready = try #require(updates.notice)
        #expect(ready.canInstall && !ready.assembling && ready.transit == nil)
        #expect(f.commits == 0)

        // Switching to CYDECK while within CYDECK's 8.0 s ALT window re-gates until ALT finishes.
        defaults.set(PanelAppearance.cydeck.rawValue, forKey: "panelAppearance")
        updates.refreshAssembly()
        #expect(updates.notice?.assembling == true)
        #expect(updates.act(ready) == nil)

        // Switching back to DEM restores immediate install readiness without re-staging.
        defaults.set(PanelAppearance.dem.rawValue, forKey: "panelAppearance")
        updates.refreshAssembly()
        let current = try #require(updates.notice)
        #expect(current.canInstall && f.commits == 0 && f.stages == 1)
        let task = try #require(updates.act(current))
        await task.value
        #expect(f.commits == 1 && f.terminations == 1)
    }

    @Test func assemblyNeverQueuesAnEarlyClickOrApprovesOnTimeout() async throws {
        let f = try Fixture(animated: true)
        let updates = try #require(f.subject)
        await updates.check(manual: true)
        let forming = try #require(updates.notice)
        #expect(forming.assembling && forming.ownsInput && !forming.canInstall)
        #expect(forming.detail == forming.versionLine)
        f.clock += UpdateEcho.assemblyDuration - 0.01
        #expect(updates.act(forming) == nil)
        f.clock += 0.02
        updates.refreshAssembly()
        let settled = try #require(updates.notice)
        #expect(settled.canInstall && settled.verifiedAt == forming.verifiedAt)
        #expect(updates.act(forming) == nil && f.commits == 0)
        let install = try #require(updates.act(settled))
        #expect(updates.act(settled) == nil)
        await install.value
        #expect(f.commits == 1 && f.terminations == 1)
    }

    @Test func reduceMotionChangesTheGateWithoutApprovingTheOffer() async throws {
        let f = try Fixture(animated: true)
        let updates = try #require(f.subject)
        await updates.check(manual: true)
        f.display.reduceMotion = true
        updates.refreshAssembly()
        let visible = try #require(updates.notice)
        #expect(visible.canInstall)
        f.display.reduceMotion = false
        // Even if a click races the display notification, the deadline holds.
        #expect(updates.act(visible) == nil)
        updates.refreshAssembly()
        #expect(updates.notice?.assembling == true && f.commits == 0)
        await updates.shutdown()
    }

    @Test(arguments: [UpdatePhase.current, .unavailable, .ready])
    func manualCheckDuringBackgroundLookupShowsProgressAndResult(expected: UpdatePhase) async throws {
        let f = try Fixture()
        let updates = try #require(f.subject)
        if expected != .ready { f.offer = nil }
        let (started, start) = AsyncStream<Void>.makeStream()
        let (response, finish) = AsyncStream<Void>.makeStream()
        let diagnostic = "GitHub · HTTP 503"
        f.duringLookup = {
            start.finish()
            for await _ in response {}
            if expected == .unavailable { throw UpdateRelease.LookupFailure(detail: diagnostic) }
        }
        let background = Task { await updates.check() }
        for await _ in started {}
        #expect(updates.notice == nil)

        // The main actor can release the lookup once the manual check suspends.
        let reply = Task { @MainActor in
            #expect(updates.notice?.phase == .checking)
            finish.finish()
        }
        await updates.check(manual: true)
        await reply.value
        await background.value
        #expect(f.checks == 1)
        #expect(f.stages == (expected == .ready ? 1 : 0))
        #expect(updates.notice?.phase == expected)
        #expect(updates.notice?.diagnostic == (expected == .unavailable ? diagnostic : nil))
        #expect(f.commits == 0 && f.terminations == 0)
        await updates.shutdown()
    }

    @Test func acceptingTheDisplayedReleaseWinsOverAPendingMetadataRefresh() async throws {
        let f = try Fixture()
        let updates = try #require(f.subject)
        await updates.check()
        let ready = try #require(updates.notice)
        var commit: Task<Void, Never>?
        f.offer = .init(version: "9.0.2", bytes: 100, digest: "example")
        f.duringLookup = { commit = updates.act(ready) }
        await updates.check()
        await commit?.value
        #expect(f.commits == 1 && f.stages == 1)
        #expect(f.terminations == 1 && updates.notice == nil)
    }

    @Test func twoSurfacesShareOneCubeActionUntilConfirmed() async throws {
        let f = try Fixture()
        let updates = try #require(f.subject)
        await updates.check()
        let ready = try #require(updates.notice)
        #expect(ready.phase == .ready)
        #expect(ready.verifiedAt != nil)
        #expect(ready.phase.action != nil)
        #expect(f.commits == 0)
        await updates.check()
        #expect(f.checks == 2 && f.stages == 1)
        #expect(updates.notice == ready)
        let commit = try #require(updates.act(ready))
        #expect(updates.replacing)
        #expect(updates.act(ready) == nil)
        await commit.value
        #expect(f.commits == 1 && f.terminations == 1)
        #expect(updates.notice == nil)
    }

    @Test func lookupWaitsForMetadataBeforeStartingDisplay() async throws {
        for appearance in PanelAppearance.allCases {
            let f = try Fixture(animated: true)
            let defaults = try #require(UserDefaults(suiteName: f.suite))
            defaults.set(appearance.rawValue, forKey: "panelAppearance")
            let updates = try #require(f.subject)
            f.duringLookup = {
                #expect(updates.notice == nil)
            }
            await updates.check()
            let staged = try #require(updates.notice)
            #expect(staged.signalAt != nil)
            #expect(staged.assembling && !staged.canInstall)
            #expect(f.commits == 0)
            await updates.shutdown()
        }
    }

    @Test(arguments: PanelAppearance.allCases)
    func unseenBackgroundCompletionReplaysAssemblyOnceOnFirstSurfaceOpen(appearance: PanelAppearance) async throws {
        let hostFixture = try ThemeHostFixture(appearance)
        defer { hostFixture.tearDown() }
        let panel = PanelHost(id: "unseen-\(appearance.rawValue)", model: hostFixture.model, theme: Theme(), confirm: { _, _ in })
        defer { panel.close() }
        let f = try Fixture(animated: true)
        let defaults = try #require(UserDefaults(suiteName: f.suite))
        defaults.set(appearance.rawValue, forKey: "panelAppearance")
        let updates = try #require(f.subject)
        updates.bindPanel(panel)

        // Panel stays hidden during background check & staging (user never saw it).
        #expect(!panel.isExposed)
        await updates.check()
        let hiddenReady = try #require(updates.notice)
        #expect(hiddenReady.phase == .ready)
        // While hidden, status-menu click stays immediately actionable (`canInstall == true`).
        #expect(hiddenReady.canInstall && !hiddenReady.assembling)

        // Even 30 minutes later, opening the panel replays the theme's assembly once!
        f.clock += 1800
        panel.open(on: nil)
        panel.attachExposedContent()
        let replayed = try #require(updates.notice)
        #expect(replayed.assembling && !replayed.canInstall, "\(appearance) should replay assembly once on first reveal")
        #expect(replayed.signalAt == f.clock && replayed.motion?.origin == f.clock)

        // Advancing past the theme's assembly duration unlocks install cleanly.
        let duration = appearance.usesMechanicalUpdates ? HistoryUpdateBay.assemblyDuration : UpdateEcho.assemblyDuration
        f.clock += duration + 0.05
        updates.refreshAssembly()
        let unlocked = try #require(updates.notice)
        #expect(unlocked.canInstall && !unlocked.assembling)

        // Closing and re-opening a second time must NOT replay assembly again (`sawOfferOnScreen == true`).
        panel.close()
        f.clock += 60
        panel.open(on: nil)
        panel.attachExposedContent()
        #expect(updates.notice?.canInstall == true && updates.notice?.assembling == false)
        await updates.shutdown()
    }

    @Test func unseenBackgroundReplaySkipsDelayInStillMode() async throws {
        let hostFixture = try ThemeHostFixture(.dem)
        defer { hostFixture.tearDown() }
        let panel = PanelHost(id: "unseen-still", model: hostFixture.model,
                              theme: Theme(options: .init(reduceMotion: true)), confirm: { _, _ in })
        defer { panel.close() }
        let f = try Fixture(animated: false)
        let defaults = try #require(UserDefaults(suiteName: f.suite))
        defaults.set(PanelAppearance.dem.rawValue, forKey: "panelAppearance")
        let updates = try #require(f.subject)
        updates.bindPanel(panel)

        await updates.check()
        f.clock += 600
        panel.open(on: nil)
        panel.attachExposedContent()
        #expect(updates.notice?.canInstall == true && updates.notice?.assembling == false)
        await updates.shutdown()
    }

    private func hint(_ version: String, minimum: String = "26.0") -> [String: Any] {
        ["aps": ["content-available": 1],
         "cydeck": ["version": version, "minimum_system_version": minimum,
                    "url": "https://other.example", "digest": "untrusted"]]
    }

    @Test func launchWaitsForRestoreAndPushIsOnlyAHint() async throws {
        let f = try Fixture()
        let updates = try #require(f.subject)
        let (gate, release) = AsyncStream<Void>.makeStream()
        let (entered, signal) = AsyncStream<Void>.makeStream()
        var restored = false
        f.duringLookup = { #expect(restored) }
        let restore = Task {
            signal.finish()
            for await _ in gate {}
            restored = true
        }
        let launch = try #require(updates.scheduleLaunchCheck(after: restore, delay: .zero))
        for await _ in entered {}
        #expect(f.checks == 0)
        release.finish()
        await launch.value
        #expect(f.checks == 1)
        let system = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
        for bad in [0, 2, false, "1"] as [Any] {
            #expect(updates.receivedPush(["aps": ["content-available": bad]]) == nil)
        }
        #expect(updates.receivedPush(hint("10.0.0", minimum: "26.1"), system: system) == nil)
        #expect(updates.receivedPush(hint("10.0.0", minimum: "oops")) == nil)
        #expect(updates.receivedPush(hint("1.0.0")) == nil)
        #expect(updates.receivedPush(hint("9.0.0")) == nil)
        #expect(updates.receivedPush(hint("latest")) == nil)
        #expect(updates.receivedPush(["aps": ["content-available": 1]]) == nil)
        await updates.receivedPush(hint("10.0.0"), system: system)?.value
        #expect(updates.receivedPush(hint("10.0.0")) == nil)
        #expect(f.checks == 2 && f.stages == 1 && f.commits == 0)
        #expect(updates.notice?.release == f.offer)
        updates.automaticChecks = false
        #expect(updates.scheduleLaunchCheck(after: nil, delay: .zero) == nil)
        await updates.check(manual: true)
        #expect(f.checks == 3)
        await updates.shutdown()
    }

    @Test func pushRegistrationRequiresEntitlementRetriesDeduplicatesAndRemoves() async throws {
        let f = try Fixture()
        let defaults = try #require(UserDefaults(suiteName: f.suite))
        var registrations = 0, removals = 0, attempts = 0
        var requests: [[String: String]] = []
        var delays: [Int] = []
        let token = Data(repeating: 0xab, count: 32)
        let hex = String(repeating: "ab", count: 32)
        func make(_ environment: String?) -> UpdatePush {
            UpdatePush(defaults: defaults, environment: environment, register: { registrations += 1 },
                       unregister: { removals += 1 }, send: { endpoint, body in
                if endpoint == .register {
                    attempts += 1
                    if attempts <= 3 { throw URLError(.timedOut) }
                }
                requests.append(body)
            }, pause: { delays.append($0) })
        }
        let absent = make(nil)
        absent.enable()
        absent.received(token)
        #expect(registrations == 0 && absent.transfer == nil)
        let push = make("production")
        push.enable()
        push.received(Data(count: 31))
        push.received(Data(count: 101))
        #expect(push.transfer == nil)
        push.received(token)
        await push.transfer?.value
        #expect(delays == [2, 8] && attempts == 3)
        push.wake()
        await push.transfer?.value
        push.wake()
        #expect(requests.count == 1 && attempts == 4 && registrations == 1)
        #expect(requests.first?["token"] == hex && requests.first?["environment"] == "production")
        let next = make("production")
        next.enable()
        next.received(token)
        #expect(next.transfer == nil)
        next.received(token, version: "9.9.9")
        await next.transfer?.value
        #expect(requests.count == 2)
        next.disable()
        next.received(token)
        await next.transfer?.value
        #expect(requests.last == ["token": hex] && removals == 1)
        next.enable()
        next.received(token, version: "9.9.9")
        await next.transfer?.value
        #expect(requests.count == 4 && registrations == 3)
        let dev = make("development")
        dev.enable()
        dev.received(token, version: "9.9.9")
        await dev.transfer?.value
        #expect(requests.last?["environment"] == "sandbox")
    }

    @Test(arguments: [false, true])
    func optOutOrdersRemovalBehindActiveRegistration(reenable: Bool) async throws {
        let f = try Fixture()
        let defaults = try #require(UserDefaults(suiteName: f.suite))
        let (entered, signal) = AsyncStream<Void>.makeStream()
        let (gate, release) = AsyncStream<Void>.makeStream()
        var events = [String]()
        var registrations = 0
        let push = UpdatePush(defaults: defaults, environment: "production",
                              register: { registrations += 1 }, unregister: {}, send: { endpoint, _ in
            if endpoint == .register {
                events.append("start")
                signal.finish()
                for await _ in gate {}
                #expect(!Task.isCancelled)
                events.append("insert")
            } else {
                #expect(defaults.object(forKey: "update.apns.registration") == nil)
                events.append("delete")
            }
        })
        let token = Data(repeating: 1, count: 32)
        push.enable()
        push.wake()
        #expect(registrations == 2)
        push.received(token)
        for await _ in entered {}
        push.disable()
        if reenable {
            push.enable()
            push.received(token)
        }
        #expect(events == ["start"])
        release.finish()
        await push.transfer?.value
        let expected = ["start", "insert", "delete"] + (reenable ? ["start", "insert"] : [])
        #expect(events == expected)
        #expect((defaults.object(forKey: "update.apns.registration") != nil) == reenable)
    }

    @Test(arguments: ["disable", "rotate", "shutdown"])
    func supersedingRegistrationCancelsBackoffImmediately(action: String) async throws {
        let f = try Fixture()
        let defaults = try #require(UserDefaults(suiteName: f.suite))
        let (sleeping, entered) = AsyncStream<Void>.makeStream()
        let (gate, release) = AsyncStream<Void>.makeStream()
        let old = Data(repeating: 1, count: 32)
        let new = Data(repeating: 2, count: 32)
        let oldHex = String(repeating: "01", count: 32)
        let newHex = String(repeating: "02", count: 32)
        var events = [String]()
        let push = UpdatePush(defaults: defaults, environment: "production", register: {}, unregister: {},
                              send: { endpoint, fields in
            let token = try #require(fields["token"])
            if endpoint == .unregister {
                #expect(token == oldHex)
                events.append("delete")
            } else if token == oldHex {
                events.append("failed")
                throw URLError(.timedOut)
            } else {
                #expect(token == newHex)
                events.append("rotated")
            }
        }, pause: { delay in
            if delay == 2 { return }
            #expect(delay == 8)
            entered.finish()
            for await _ in gate {}
            #expect(Task.isCancelled)
            events.append("cancelled")
            try Task.checkCancellation()
        })
        push.enable()
        push.received(old)
        for await _ in sleeping {}
        switch action {
        case "disable": push.disable()
        case "rotate": push.received(new)
        default: await SoftwareUpdate(defaults: defaults, push: push).shutdown()
        }
        // The suspended sleep must already be cancelled before returning to the actor.
        release.finish()
        await push.transfer?.value
        var expected = ["failed", "failed", "cancelled"]
        if action != "shutdown" { expected.append("delete") }
        if action == "rotate" { expected.append("rotated") }
        #expect(events == expected)
        #expect((defaults.object(forKey: "update.apns.registration") != nil) == (action == "rotate"))
    }

    @Test func quitFencesLateRegistrationAndKeepsLastReceipt() async throws {
        let f = try Fixture()
        let defaults = try #require(UserDefaults(suiteName: f.suite))
        let (entered, signal) = AsyncStream<Void>.makeStream()
        let (gate, release) = AsyncStream<Void>.makeStream()
        var posts = 0
        let push = UpdatePush(defaults: defaults, environment: "production", register: {}, unregister: {},
                              send: { endpoint, _ in
            guard endpoint == .register else { return }
            posts += 1
            if posts == 2 {
                signal.finish()
                for await _ in gate {}
            }
        })
        let updates = SoftwareUpdate(defaults: defaults, push: push)
        push.enable()
        let token = Data(repeating: 3, count: 32)
        push.received(token, version: "1.0.0")
        await push.transfer?.value
        push.received(token, version: "2.0.0")
        for await _ in entered {}
        let receipt = "update.apns.registration"
        #expect(defaults.dictionary(forKey: receipt)?["appVersion"] as? String == "1.0.0")
        let (replied, done) = AsyncStream<Void>.makeStream()
        let reply = updates.shouldTerminate(finish: {
            release.finish()
            await push.transfer?.value
            push.enable()
            push.wake()
            push.received(token, version: "3.0.0")
            await push.transfer?.value
            #expect(posts == 2)
            #expect(defaults.dictionary(forKey: receipt)?["appVersion"] as? String == "1.0.0")
        }, reply: { _ in done.finish() })
        #expect(reply == .terminateLater)
        for await _ in replied {}
    }

    @Test func pushBudgetExpiresEachAcceptedVersionSeparately() async throws {
        let f = try Fixture()
        f.offer = nil
        let updates = try #require(f.subject)
        for version in 10...17 {
            let task = try #require(updates.receivedPush(hint("\(version).0.0")))
            await task.value
            f.clock += 1
        }
        f.clock = 1059
        #expect(updates.receivedPush(hint("18.0.0")) == nil)
        f.clock = 1060
        await updates.receivedPush(hint("18.0.0"))?.value
        #expect(updates.receivedPush(hint("19.0.0")) == nil)
        f.clock = 1061
        await updates.receivedPush(hint("19.0.0"))?.value
        #expect(f.checks == 10)
        await updates.shutdown()
    }

    @Test(arguments: [false, true])
    func silentFollowUpPreservesManualResult(requiresSystem: Bool) async throws {
        let f = try Fixture()
        f.offer = nil
        let updates = try #require(f.subject)
        let (entered, signal) = AsyncStream<Void>.makeStream()
        let (gate, release) = AsyncStream<Void>.makeStream()
        f.duringLookup = { [unowned f] in
            if f.checks == 1 {
                signal.finish()
                for await _ in gate {}
                if requiresSystem { throw UpdateRelease.SystemRequirement(version: "10.0.0", minimum: "99") }
            }
        }
        let initial = Task { await updates.check(manual: true) }
        for await _ in entered {}
        let followUp = try #require(updates.receivedPush(hint("11.0.0")))
        release.finish()
        await initial.value
        await followUp.value
        let expected: UpdatePhase = requiresSystem ? .requiresSystem(version: "10.0.0", minimum: "99") : .current
        #expect(updates.notice?.phase == expected && f.checks == 2)
        await updates.shutdown()
    }

    @Test func wakeNeverPollsAndUnversionedPushRespectsThrottle() async throws {
        let f = try Fixture()
        let updates = try #require(f.subject)
        await updates.checkIfDue()
        #expect(f.checks == 1 && f.stages == 1)
        f.clock += 59
        await updates.checkIfDue()
        #expect(f.checks == 1)
        f.clock += 1
        updates.didWake()
        #expect(f.checks == 1)
        await updates.receivedPush(["aps": ["content-available": true]])?.value
        #expect(f.checks == 2 && f.stages == 1 && f.commits == 0)
        await updates.shutdown()
    }

    @Test func pushesDuringStagingCoalesceIntoOnePostStagingLookup() async throws {
        let f = try Fixture()
        let updates = try #require(f.subject)
        let (enteredPrepare, markEntered) = AsyncStream<Void>.makeStream()
        let (releasePrepare, markRelease) = AsyncStream<Void>.makeStream()
        f.duringPrepare = {
            markEntered.finish()
            for await _ in releasePrepare {}
        }
        let initial = Task { await updates.check() }
        for await _ in enteredPrepare {}
        #expect(f.checks == 1 && f.stages == 1)

        let first = try #require(updates.receivedPush(hint("10.0.0")))
        #expect(updates.receivedPush(hint("10.0.0")) == nil)
        let second = try #require(updates.receivedPush(hint("11.0.0")))
        #expect(first == second)
        markRelease.finish()
        await initial.value
        await first.value
        await second.value

        #expect(f.checks == 2)
        #expect(f.stages == 1)
        #expect(f.commits == 0)
        #expect(updates.notice?.phase == .ready)
        await updates.shutdown()
    }

    @Test(arguments: [false, true])
    func optOutDuringStagingCancelsQueuedPostStagingLookup(manualInitial: Bool) async throws {
        let f = try Fixture()
        let updates = try #require(f.subject)
        let (enteredPrepare, markEntered) = AsyncStream<Void>.makeStream()
        let (releasePrepare, markRelease) = AsyncStream<Void>.makeStream()
        f.duringPrepare = {
            markEntered.finish()
            for await _ in releasePrepare {}
        }
        let initial = Task { await updates.check(manual: manualInitial) }
        for await _ in enteredPrepare {}

        f.clock += 61
        let followUp = try #require(updates.receivedPush(hint("10.0.0")))
        updates.automaticChecks = false
        markRelease.finish()
        await initial.value
        await followUp.value

        #expect(f.checks == 1)
        #expect(f.commits == 0)
        await updates.shutdown()
    }

    @Test(arguments: [false, true])
    func shutdownOrTerminateDuringStagingCancelsQueuedPostStagingLookup(viaTerminate: Bool) async throws {
        let f = try Fixture()
        let updates = try #require(f.subject)
        let (enteredPrepare, markEntered) = AsyncStream<Void>.makeStream()
        let (releasePrepare, markRelease) = AsyncStream<Void>.makeStream()
        f.duringPrepare = {
            markEntered.finish()
            for await _ in releasePrepare {}
        }
        let initial = Task { await updates.check() }
        for await _ in enteredPrepare {}

        f.clock += 61
        let followUp = try #require(updates.receivedPush(hint("10.0.0")))
        var replied: Bool?
        if viaTerminate {
            let (repliedStream, markReplied) = AsyncStream<Bool>.makeStream()
            let reply = updates.shouldTerminate(finish: {}, reply: { value in
                replied = value
                markReplied.yield(value)
                markReplied.finish()
            })
            #expect(reply == .terminateLater)
            markRelease.finish()
            for await _ in repliedStream {}
        } else {
            // Cancelling preparation ends the suspended AsyncStream iteration.
            await updates.shutdown()
            #expect(followUp.isCancelled)
            markRelease.finish()
        }
        await initial.value
        await followUp.value

        #expect(f.checks == 1)
        #expect(f.commits == 0)
        if viaTerminate { #expect(replied == true) }
    }

    @Test func idleShouldTerminateBlocksPushDuringFinishDrain() async throws {
        let f = try Fixture()
        let updates = try #require(f.subject)
        let (finishEntered, markFinishEntered) = AsyncStream<Void>.makeStream()
        let (releaseFinish, markReleaseFinish) = AsyncStream<Void>.makeStream()
        let (repliedStream, markReplied) = AsyncStream<Bool>.makeStream()
        var replied: Bool?

        let reply = updates.shouldTerminate(finish: {
            markFinishEntered.finish()
            for await _ in releaseFinish {}
        }, reply: { value in
            replied = value
            markReplied.yield(value)
            markReplied.finish()
        })
        #expect(reply == .terminateLater)
        for await _ in finishEntered {}

        f.clock += 61
        updates.didWake()
        #expect(updates.receivedPush(hint("10.0.0")) == nil)
        await updates.checkIfDue()
        #expect(f.checks == 0 && f.stages == 0 && replied == nil)

        markReleaseFinish.finish()
        for await _ in repliedStream {}
        #expect(replied == true && f.checks == 0)
    }

    @Test func togglingAutomaticChecksNeverConfirmsTheCube() async throws {
        let f = try Fixture()
        let updates = try #require(f.subject)
        await updates.check()
        let ready = try #require(updates.notice)
        updates.automaticChecks = false
        f.clock += 61
        updates.didWake()
        #expect(updates.receivedPush(hint("10.0.0")) == nil)
        #expect(f.checks == 1 && f.commits == 0)
        updates.automaticChecks = true
        await updates.check()
        #expect(updates.notice == ready && f.commits == 0 && f.stages == 1)
        await updates.act(ready)?.value
        #expect(f.commits == 1)
    }

    @Test func failedVerificationAndWithdrawalCannotBeConfirmed() async throws {
        let f = try Fixture()
        let updates = try #require(f.subject)
        f.failPreparation = true
        await updates.check()
        #expect(updates.notice?.phase == .failed(.invalid))
        f.failPreparation = false
        await updates.check()
        let withdrawn = try #require(updates.notice)
        f.offer = nil
        await updates.check()
        #expect(updates.act(withdrawn) == nil)
        #expect(updates.notice == nil && f.commits == 0)
    }

    @Test func shutdownLeavesAnUnconfirmedUpdateUninstalled() async throws {
        let f = try Fixture()
        let updates = try #require(f.subject)
        await updates.check()
        let ready = try #require(updates.notice)
        await updates.shutdown()
        #expect(updates.act(ready) == nil)
        #expect(f.commits == 0 && f.terminations == 0)
    }

    @Test func retryAfterFailedInstallCannotReuseAnExpiredAssemblyClock() async throws {
        let f = try Fixture(animated: true)
        let updates = try #require(f.subject)
        await updates.check()
        f.clock += UpdateEcho.assemblyDuration + 1
        updates.refreshAssembly()
        let first = try #require(updates.notice)
        f.failCommit = .restored
        await updates.act(first)?.value
        let failure = try #require(updates.notice)
        #expect(failure.phase == .failed(.restored))
        f.clock += 10
        await updates.act(failure)?.value
        let retry = try #require(updates.notice)
        #expect(retry.signalAt == f.clock && retry.verifiedAt == f.clock)
        #expect(retry.assembling && !retry.canInstall && updates.act(first) == nil)
        #expect(f.commits == 1)
    }

    @Test func retryPreparesAgainAndRejectsThePreviousClickEvenForTheSameRelease() async throws {
        let f = try Fixture()
        let updates = try #require(f.subject)
        f.failPreparation = true
        await updates.check()
        let failed = try #require(updates.notice)
        #expect(failed.phase == .failed(.invalid))
        f.failPreparation = false
        await updates.act(failed)?.value
        let first = try #require(updates.notice)
        #expect(first.phase == .ready && f.commits == 0)
        f.failCommit = .restored
        await updates.act(first)?.value
        let restored = try #require(updates.notice)
        #expect(restored.phase == .failed(.restored))
        await updates.act(restored)?.value
        let second = try #require(updates.notice)
        #expect(second.phase == .ready && f.commits == 1)
        #expect(updates.act(first) == nil)
        f.failCommit = .recovery
        await updates.act(second)?.value
        let recovery = try #require(updates.notice)
        #expect(recovery.phase == .failed(.recovery))
        #expect(updates.act(recovery) == nil)
        #expect(f.terminations == 0)
    }

    @Test func refreshedAndWithdrawnOffersDiscardOldFilesAndIgnoreLateProgress() async throws {
        let f = try Fixture()
        let updates = try #require(f.subject)
        await updates.check()
        let old = try #require(updates.notice)
        let progress = try #require(f.lastProgress)
        let first = try #require(f.lastFolder)
        f.offer = .init(version: "9.0.1", bytes: 100, digest: "example")
        await updates.check()
        await progress(.downloading(0))
        #expect(updates.act(old) == nil)
        #expect(updates.notice?.phase == .ready)
        #expect(updates.notice?.release == f.offer)
        #expect(!FileManager.default.fileExists(atPath: first.path))
        let second = try #require(f.lastFolder)
        f.offer = nil
        await updates.check()
        #expect(!FileManager.default.fileExists(atPath: second.path))
        #expect(updates.notice == nil)
    }

    @Test func automaticOptOutCancelsPendingWorkAndManualPreparationSurvivesUntilQuit() async throws {
        let f = try Fixture()
        let updates = try #require(f.subject)
        f.afterVerification = { updates.automaticChecks = false }
        await updates.check()
        let discarded = try #require(f.lastFolder)
        #expect(updates.notice == nil)
        #expect(!FileManager.default.fileExists(atPath: discarded.path))
        await updates.check()
        #expect(f.checks == 1)
        f.afterVerification = nil
        await updates.check(manual: true)
        let staged = try #require(f.lastFolder)
        #expect(updates.notice?.phase == .ready && f.stages == 2)
        await updates.shutdown()
        #expect(!FileManager.default.fileExists(atPath: staged.path))
        #expect(f.commits == 0)
    }

    @Test func unsignedCandidateCannotBeExchangedAfterWaiting() async throws {
        let f = try Fixture()
        let staged = UpdateInstaller.Prepared(release: try #require(f.offer), folder: f.root.appendingPathComponent("staged"))
        try FileManager.default.createDirectory(at: staged.candidate, withIntermediateDirectories: true)
        let installed = f.root.appendingPathComponent("installed")
        try Data("unchanged".utf8).write(to: installed)
        await #expect(throws: UpdateFailure.invalid) {
            try await UpdateInstaller.commit(staged, installed: installed) {
                Issue.record("An invalid staged app must not launch.")
                return false
            }
        }
        #expect(try String(contentsOf: installed, encoding: .utf8) == "unchanged")
        #expect(!FileManager.default.fileExists(atPath: staged.folder.path))
    }
}
