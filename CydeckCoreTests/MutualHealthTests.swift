import Darwin
import Foundation
import Testing
@testable import CydeckCore

private typealias Object = [String: Any]

#if arch(arm64)
private let thisCPU: UInt32 = 0x0100_000C, otherCPU: UInt32 = 0x0100_0007
#else
private let thisCPU: UInt32 = 0x0100_0007, otherCPU: UInt32 = 0x0100_000C
#endif

private func little(_ value: UInt32) -> [UInt8] { withUnsafeBytes(of: value.littleEndian) { Array($0) } }
private func big(_ value: UInt32) -> [UInt8] { withUnsafeBytes(of: value.bigEndian) { Array($0) } }

/// A 64-bit Mach-O header with one other load command and, when `id` is given, `LC_UUID` after it.
private func thinImage(_ id: UUID?, cpu: UInt32 = thisCPU) -> Data {
    var commands = little(0x32) + little(16) + [UInt8](repeating: 0, count: 8)
    if let id { commands += little(0x1b) + little(24) + withUnsafeBytes(of: id.uuid) { Array($0) } }
    let header = little(0xFEED_FACF) + little(cpu) + little(0) + little(2) + little(id == nil ? 1 : 2) + little(UInt32(commands.count)) + little(0) + little(0)
    return Data(header + commands)
}

/// A universal file with one slice per page. `wide`: the 64-bit table.
private func fatImage(_ slices: [(cpu: UInt32, image: Data)], wide: Bool = false) -> Data {
    var table = big(wide ? 0xCAFE_BABF : 0xCAFE_BABE) + big(UInt32(slices.count))
    for (i, slice) in slices.enumerated() {
        let offset = UInt32(4096 * (i + 1)), size = UInt32(slice.image.count)
        table += big(slice.cpu) + big(0)
        table += wide ? big(0) + big(offset) + big(0) + big(size) + big(12) + big(0) : big(offset) + big(size) + big(12)
    }
    var data = Data(table)
    for (i, slice) in slices.enumerated() {
        data.append(Data(count: 4096 * (i + 1) - data.count))
        data.append(slice.image)
    }
    return data
}

/// A Cydeck app bundle as far as a health check reads it.
private struct FixtureApp {
    let url: URL
    var cli: URL { url.appendingPathComponent("Contents/MacOS/cydeck") }
    var info: URL { url.appendingPathComponent("Contents/Info.plist") }

    init(in folder: URL = TestTemp.dir(), version: String? = "9.9.9", bundleID: String = CydeckPaths.appBundleIdentifier, build: UUID? = UUID()) throws {
        url = folder.appendingPathComponent("Cydeck.app", isDirectory: true)
        try FileManager.default.createDirectory(at: cli.deletingLastPathComponent(), withIntermediateDirectories: true)
        var values: Object = ["CFBundleIdentifier": bundleID]
        if let version { values["CFBundleShortVersionString"] = version }
        try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0).write(to: info)
        if let build { try thinImage(build).write(to: cli) }
    }

    /// A server that started from the CLI of this app as the file is now.
    func launch(version: String = "9.9.9", build: UUID?) -> LaunchIdentity {
        var st = stat()
        _ = stat(cli.path, &st)
        return LaunchIdentity(bootID: "boot", pid: 100, startToken: "7", version: version, buildID: build?.uuidString,
                              executablePath: ProcessSelector.realPath(cli.path) ?? cli.path,
                              device: UInt64(truncatingIfNeeded: st.st_dev), inode: UInt64(st.st_ino))
    }
}

private let healthyLink = HealthReport.Link(phase: .connected, protocol: "2025-06-18", managed: false, registry: "written")
private let noon = Date(timeIntervalSince1970: 1_800_000_000)
private let awakeNow: UInt64 = 500_000_000_000

private func table(_ processes: [Int32: Proc.Observation] = [:], paths: [Int32: String] = [:]) -> ProcessProbe {
    ProcessProbe(bootID: "boot", uid: geteuid(), observe: { processes[$0] ?? .gone }, path: { paths[$0] })
}

private func sources(app: URL, _ probe: ProcessProbe = table()) -> HealthSources {
    HealthSources(installedApp: app, probe: { probe }, now: { noon }, awake: { awakeNow })
}

private func missingApp() -> URL { TestTemp.dir().appendingPathComponent("Cydeck.app", isDirectory: true) }

private func sample(_ age: TimeInterval, cpu: Bool = true, pressure: String = "normal", padding: Int = 0) -> String {
    let t = noon.addingTimeInterval(-age).ISO8601Format()
    let pad = padding > 0 ? #","pad":"\#(String(repeating: "x", count: padding))""# : ""
    return #"{"t":"\#(t)",\#(cpu ? #""cpuPercent":12.5,"# : "")"memoryUsedPercent":50,"memoryPressure":"\#(pressure)","receivedBytesPerSecond":1,"sentBytesPerSecond":2,"diskAvailableBytes":3\#(pad)}"#
}

private func writeHistory(_ text: String, to home: URL) throws -> URL {
    let url = home.appendingPathComponent("history.jsonl")
    try Data(text.utf8).write(to: url)
    return url
}

private func json(_ report: HealthReport) throws -> Object {
    try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? Object)
}

private func files(_ folder: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

struct BuildIdentityTests {
    @Test func theBuildIdIsTheUUIDOfTheSliceForThisCPU() throws {
        let folder = TestTemp.dir()
        let mine = UUID(), theirs = UUID()
        func id(_ data: Data, _ name: String = UUID().uuidString) throws -> String? {
            let url = folder.appendingPathComponent(name)
            try data.write(to: url)
            return MachOImage.buildID(file: url)
        }
        #expect(try id(thinImage(mine)) == mine.uuidString)
        #expect(try id(fatImage([(otherCPU, thinImage(theirs, cpu: otherCPU)), (thisCPU, thinImage(mine))])) == mine.uuidString)
        #expect(try id(fatImage([(thisCPU, thinImage(mine)), (otherCPU, thinImage(theirs, cpu: otherCPU))], wide: true)) == mine.uuidString)
        #expect(try id(fatImage([(otherCPU, thinImage(theirs, cpu: otherCPU))])) == nil, "no slice for this CPU")
        #expect(try id(thinImage(nil)) == nil, "an image without a UUID")
        #expect(try id(Data("#!/bin/sh\necho cydeck\n".utf8)) == nil)
        #expect(try id(Data()) == nil && id(Data([0xCF, 0xFA])) == nil)
        // A header that promises more commands than the file has.
        var cut = thinImage(mine)
        cut.removeLast(20)
        #expect(try id(cut) == nil)
        var huge = [UInt8](thinImage(mine))
        huge.replaceSubrange(20..<24, with: little(UInt32(MachOImage.maxCommandBytes + 1)))
        #expect(try id(Data(huge)) == nil)
        #expect(try id(Data(big(0xCAFE_BABE) + big(4000))) == nil)
        #expect(MachOImage.buildID(file: folder.appendingPathComponent("missing")) == nil && MachOImage.buildID(file: folder) == nil)
    }

    @Test func theBuiltCLIHasABuildId() throws {
        let cli = try locateCydeckBinary()
        let id = try #require(MachOImage.buildID(file: cli))
        #expect(UUID(uuidString: id) != nil && HealthSources.imageBuildID(cli) == id)
        #expect(MachOImage.runningBuildID().flatMap(UUID.init(uuidString:)) != nil)
    }
}

struct HistoryTailTests {
    @Test func theNewestCompleteSampleComesFromTheEndOfTheFile() throws {
        let home = TestTemp.dir()
        let missing = HistoryTail.latest(home.appendingPathComponent("history.jsonl"))
        #expect(missing.point == nil && missing.error == ENOENT)
        #expect(files(home).isEmpty, "a read creates nothing")

        var url = try writeHistory("", to: home)
        #expect(HistoryTail.latest(url).point == nil && HistoryTail.latest(url).error == 0)
        url = try writeHistory(sample(30) + "\n" + sample(5) + "\n", to: home)
        #expect(HistoryTail.latest(url).point?.t == noon.addingTimeInterval(-5))
        #expect(HistoryTail.latest(url).point?.cpuPercent == 12.5)

        // The writer is in the middle of the next sample.
        url = try writeHistory(sample(30) + "\n" + sample(5) + "\n" + sample(0).dropLast(40), to: home)
        #expect(HistoryTail.latest(url).point?.t == noon.addingTimeInterval(-5))
        url = try writeHistory(String(sample(0).dropLast(1)), to: home)
        #expect(HistoryTail.latest(url).point == nil, "a sample without its end is none")
        // A complete line that is no sample does not hide the one before.
        url = try writeHistory(sample(7) + "\n{\"t\":5}\n\n", to: home)
        #expect(HistoryTail.latest(url).point?.t == noon.addingTimeInterval(-7))
    }

    @Test func aLongFileIsReadFromItsLastBytesOnly() throws {
        let home = TestTemp.dir()
        let lines = (0..<400).map { sample(TimeInterval(1000 - $0)) }
        var url = try writeHistory(lines.joined(separator: "\n") + "\n", to: home)
        #expect(try Data(contentsOf: url).count > 4 * HistoryTail.window)
        #expect(HistoryTail.latest(url).point?.t == noon.addingTimeInterval(-601))

        // The only complete sample starts before the window: there is no second, longer read.
        url = try writeHistory(sample(3, padding: 2 * HistoryTail.window) + "\n", to: home)
        let cut = HistoryTail.latest(url)
        #expect(cut.point == nil && cut.error == 0)
        url = try writeHistory(sample(9) + "\n" + sample(3, padding: 2 * HistoryTail.window) + "\n", to: home)
        #expect(HistoryTail.latest(url).point == nil, "the older sample is outside the window too")
        url = try writeHistory(sample(3, padding: 2 * HistoryTail.window) + "\n" + sample(1) + "\n", to: home)
        #expect(HistoryTail.latest(url).point?.t == noon.addingTimeInterval(-1))

        let elsewhere = TestTemp.dir().appendingPathComponent("history.jsonl")
        try FileManager.default.createSymbolicLink(at: elsewhere, withDestinationURL: url)
        #expect(HistoryTail.latest(elsewhere).point == nil && HistoryTail.latest(elsewhere).error == ELOOP)
    }
}

struct MenuInstanceTests {
    private static let path = "/fixture/Cydeck.app/Contents/MacOS/Cydeck"
    private static let record = MenuInstance(bootID: "boot", pid: 300, startToken: "30", version: "1.2.3", buildID: "BUILD",
                                             bundleID: CydeckPaths.appBundleIdentifier, executablePath: path, collectorRole: "history")

    @Test func theRecordIsBelievedOnlyWhileItsProcessLivesWithItsExecutable() throws {
        let home = TestTemp.dir(create: false)
        #expect(MenuInstance.status(home: home, probe: table()) == .init(state: .unknown), "no record: nothing says which app runs")
        #expect(Self.record.write(home: home))
        #expect(files(home) == [MenuInstance.fileName] && MenuInstance.fileURL(home: home).lastPathComponent == "menu-instance.json")
        #expect(try filePermissions(MenuInstance.fileURL(home: home)) == 0o600)
        func state(_ processes: [Int32: Proc.Observation], path: String? = Self.path, writer: LineageIdentity? = nil) -> MenuInstance.Status {
            MenuInstance.status(home: home, probe: table(processes, paths: path.map { [300: $0] } ?? [:]), alertWriter: writer)
        }
        let live: [Int32: Proc.Observation] = [300: .running(start: 30, uid: geteuid())]
        #expect(state(live) == .init(state: .verified, instance: Self.record))
        #expect(state(live, writer: .init(pid: 300, startToken: "30")) == .init(state: .verified, instance: Self.record), "the alert writer is this app")
        #expect(state(live, path: "/fixture/Other.app/Contents/MacOS/Cydeck") == .init(state: .ambiguous), "another executable under that pid")
        #expect(state(live, writer: .init(pid: 301, startToken: "31")) == .init(state: .ambiguous), "a second live instance")
        #expect(state(live, path: nil) == .init(state: .unknown))
        #expect(state([300: .denied]) == .init(state: .unknown), "a refused read is not a stopped app")
        #expect(state([300: .running(start: nil, uid: geteuid())]) == .init(state: .unknown))
        #expect(state([:]) == .init(state: .stopped))
        #expect(state([300: .zombie]) == .init(state: .stopped))
        #expect(state([300: .running(start: 31, uid: geteuid())]) == .init(state: .stopped), "the pid was used again")
        #expect(state([:], writer: .init(pid: 301, startToken: "31")) == .init(state: .ambiguous), "another app runs without a record")
        #expect(MenuInstance.status(home: home, probe: ProcessProbe(bootID: "later", uid: geteuid(), observe: { _ in .running(start: 30, uid: geteuid()) },
                                                                    path: { _ in Self.path })) == .init(state: .stopped), "a record of the boot before")
        #expect(files(home) == [MenuInstance.fileName], "a status read removes nothing")
    }

    @Test func aRecordThatCannotBeReadIsUnknown() throws {
        let home = TestTemp.dir()
        let url = MenuInstance.fileURL(home: home)
        try Data("{".utf8).write(to: url)
        #expect(MenuInstance.status(home: home, probe: table()) == .init(state: .unknown))
        var later = Self.record
        later.schema = 2
        try JSONLinesFile.encoder.encode(later).write(to: url)
        #expect(MenuInstance.status(home: home, probe: table([300: .running(start: 30, uid: geteuid())], paths: [300: Self.path])) == .init(state: .unknown))
        guard geteuid() != 0 else { return }
        #expect(Self.record.write(home: home) && chmod(url.path, 0) == 0)
        #expect(MenuInstance.status(home: home, probe: table()) == .init(state: .unknown, denied: true))
    }

    @Test func onlyTheOwnerOrAProvenEndRemovesTheRecord() throws {
        let home = TestTemp.dir()
        #expect(!MenuInstance.remove(home: home, pid: 300, startToken: "30"), "nothing to remove")
        #expect(Self.record.write(home: home))
        #expect(!MenuInstance.remove(home: home, pid: 301, startToken: "30") && !MenuInstance.remove(home: home, pid: 300, startToken: "31"))
        #expect(!MenuInstance.remove(home: home), "this process is not that app")
        #expect(!MenuInstance.prune(home: home, probe: table([300: .running(start: 30, uid: geteuid())])))
        #expect(!MenuInstance.prune(home: home, probe: table([300: .denied])))
        #expect(files(home) == [MenuInstance.fileName])
        #expect(MenuInstance.prune(home: home, probe: table()) && files(home).isEmpty)
        #expect(Self.record.write(home: home) && MenuInstance.remove(home: home, pid: 300, startToken: "30") && files(home).isEmpty)
    }

    @Test func thisProcessCanRecordAndRemoveItself() throws {
        let home = TestTemp.dir()
        let own = try #require(MenuInstance.current(collectorRole: "history"))
        #expect(own.pid == getpid() && own.bootID == Alerts.bootID() && own.schema == 1 && own.collectorRole == "history")
        #expect(own.write(home: home))
        #expect(MenuInstance.status(home: home) == .init(state: .verified, instance: own))
        #expect(!MenuInstance.prune(home: home))
        #expect(MenuInstance.remove(home: home) && files(home).isEmpty)
    }
}

struct HealthCheckTests {
    @Test func whatIsNotKnownIsNullAndNothingIsCreated() throws {
        let home = TestTemp.dir(), app = missingApp()
        let report = HealthCheck.collect(link: healthyLink, launch: LaunchIdentity(bootID: "boot", pid: 100, startToken: "7", version: "1.0.0"),
                                         home: home, sources: sources(app: app))
        #expect(report.schema == 1 && report.link == healthyLink)
        #expect(report.installed == .init(state: .missing, version: nil) && report.server == .init(version: "1.0.0"))
        #expect(report.menu == .init(state: .unknown) && report.collector == .init(state: .unknown, ageSeconds: nil, unavailable: []))
        #expect(report.permissions == .init(state: .unknown), "files that are not there prove nothing")
        #expect(report.alerts == .init(state: .off))
        #expect(files(home).isEmpty, "a health check writes nothing")

        let object = try json(report)
        #expect(Set(object.keys) == ["schema", "link", "server", "installed", "menu", "collector", "permissions", "alerts"])
        #expect(object["schema"] as? Int == 1)
        let wire = try #require(object["link"] as? Object)
        #expect(wire["phase"] as? String == "connected" && wire["protocol"] as? String == "2025-06-18" && wire["managed"] as? Bool == false)
        #expect(wire["reverseProbe"] as? String == "not_requested" && wire["registry"] as? String == "written")
        let server = try #require(object["server"] as? Object)
        #expect(server["pathMatch"] is NSNull && server["buildMatch"] is NSNull && server["replaced"] == nil)
        #expect((object["installed"] as? Object)?["version"] is NSNull)
        #expect((object["menu"] as? Object)?["pid"] is NSNull && (object["menu"] as? Object)?["version"] is NSNull)
        #expect((object["collector"] as? Object)?["ageSeconds"] is NSNull && (object["collector"] as? Object)?["unavailableOmitted"] == nil)
        #expect((object["alerts"] as? Object)?["open"] is NSNull && (object["alerts"] as? Object)?["needsReview"] is NSNull)
        #expect(report.summaryLine == "Link connected, protocol 2025-06-18, registry written. CLI 1.0.0, installed unknown (missing), "
                + "path match unknown, build match unknown. Menu unknown. Collector unknown. Permissions unknown. Reviews off.")
    }

    @Test func theRunningCLIIsComparedWithTheInstalledAppByPathAndBuild() throws {
        let build = UUID(), app = try FixtureApp(build: build)
        let home = TestTemp.dir()
        let launch = app.launch(build: build)
        let same = HealthCheck.collect(link: healthyLink, launch: launch, home: home, sources: sources(app: app.url))
        #expect(same.installed == .init(state: .readable, version: "9.9.9"))
        #expect(same.server == .init(version: "9.9.9", pathMatch: true, buildMatch: true, replaced: nil))
        #expect(HealthCheck.pathMatch(launch, app: app.url) == .same)

        // An update replaced the app while this server ran: the same path, another file and another build.
        let update = UUID()
        try thinImage(update).write(to: app.cli, options: .atomic)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": CydeckPaths.appBundleIdentifier, "CFBundleShortVersionString": "10.0.0"],
                                           format: .binary, options: 0).write(to: app.info)
        let swapped = HealthCheck.collect(link: healthyLink, launch: launch, home: home, sources: sources(app: app.url))
        #expect(swapped.installed == .init(state: .readable, version: "10.0.0"), "the versions differ")
        #expect(swapped.server == .init(version: "9.9.9", pathMatch: true, buildMatch: false, replaced: true))
        #expect((try json(swapped)["server"] as? Object)?["replaced"] as? Bool == true)

        // A CLI of a build folder beside an installed app of the same build, and of another one.
        let elsewhere = try FixtureApp(build: update)
        var other = elsewhere.launch(version: "10.0.0", build: update)
        #expect(HealthCheck.pathMatch(other, app: app.url) == .different)
        #expect(HealthCheck.collect(link: healthyLink, launch: other, home: home, sources: sources(app: app.url)).server
                == .init(version: "10.0.0", pathMatch: false, buildMatch: true, replaced: nil))
        other.buildID = build.uuidString
        #expect(HealthCheck.collect(link: healthyLink, launch: other, home: home, sources: sources(app: app.url)).server.buildMatch == false)
        // Without a build id on one side the builds are not compared.
        other.buildID = nil
        #expect(HealthCheck.collect(link: healthyLink, launch: other, home: home, sources: sources(app: app.url)).server.buildMatch == nil)
        other.executablePath = nil
        #expect(HealthCheck.collect(link: healthyLink, launch: other, home: home, sources: sources(app: app.url)).server.pathMatch == nil)
        #expect(HealthCheck.pathMatch(other, app: app.url) == .unknown)
        let noImage = try FixtureApp(build: nil)
        #expect(HealthCheck.collect(link: healthyLink, launch: launch, home: home, sources: sources(app: noImage.url)).server
                == .init(version: "9.9.9", pathMatch: false, buildMatch: nil, replaced: nil))
    }

    @Test func anAppThatMovedOrCannotBeReadIsNamedAsSuch() throws {
        let home = TestTemp.dir()
        let build = UUID(), moved = try FixtureApp(version: "9.9.8", build: build)
        let relocated = HealthCheck.collect(link: healthyLink, launch: moved.launch(build: build), home: home, sources: sources(app: missingApp()))
        #expect(relocated.installed == .init(state: .relocated, version: "9.9.8"))
        #expect(relocated.server == .init(version: "9.9.9", pathMatch: false, buildMatch: nil, replaced: nil))

        func installed(_ app: FixtureApp) -> HealthReport {
            HealthCheck.collect(link: healthyLink, launch: app.launch(build: build), home: home, sources: sources(app: app.url))
        }
        let foreign = try installed(FixtureApp(bundleID: "com.example.other", build: build))
        #expect(foreign.installed == .init(state: .ambiguous, version: nil) && foreign.server.pathMatch == nil && foreign.server.buildMatch == nil)
        #expect(try installed(FixtureApp(version: nil, build: build)).installed.state == .ambiguous)
        let damaged = try FixtureApp(build: build)
        try Data("not a property list".utf8).write(to: damaged.info)
        #expect(installed(damaged).installed.state == .ambiguous)
        let long = try installed(FixtureApp(version: String(repeating: "9", count: 500) + "\u{7}", build: build))
        #expect(long.installed.version?.count == 32)

        guard geteuid() != 0 else { return }
        let locked = try FixtureApp(build: build)
        #expect(chmod(locked.info.path, 0) == 0)
        let denied = installed(locked)
        #expect(denied.installed == .init(state: .denied, version: nil) && denied.permissions == .init(state: .denied))
        #expect(denied.server.pathMatch == nil)
    }

    @Test func theCollectorIsFreshStaleOrUnknown() throws {
        let home = TestTemp.dir(), history = TestTemp.dir()
        func collector(_ text: String) throws -> HealthReport {
            _ = try writeHistory(text, to: history)
            return HealthCheck.collect(link: healthyLink, launch: LaunchIdentity(bootID: "boot", pid: 100, startToken: "7"), home: home, history: history,
                                       sources: sources(app: missingApp()))
        }
        let fresh = try collector(sample(60) + "\n" + sample(14) + "\n")
        #expect(fresh.collector == .init(state: .fresh, ageSeconds: 14, unavailable: ["gpu"]))
        #expect(fresh.permissions == .init(state: .ok), "a read that worked")
        #expect(try collector(sample(15) + "\n").collector == .init(state: .stale, ageSeconds: 15, unavailable: ["gpu"]))
        #expect(try collector(sample(86_400) + "\n").collector.state == .stale)
        // A sample from the future is a changed clock, not a fresh sample.
        #expect(try collector(sample(-60) + "\n").collector == .init(state: .unknown, ageSeconds: nil, unavailable: ["gpu"]))
        #expect(try collector(sample(1, cpu: false, pressure: "unknown") + "\n").collector.unavailable == ["cpu", "gpu", "memoryPressure"])
        let partial = try collector(String(sample(1).dropLast(3)))
        #expect(partial.collector == .init(state: .unknown, ageSeconds: nil, unavailable: []) && partial.permissions == .init(state: .unknown))
        #expect(files(home).isEmpty && files(history) == ["history.jsonl"])
        #expect((try json(fresh)["collector"] as? Object)?["ageSeconds"] as? Int == 14)

        guard geteuid() != 0 else { return }
        #expect(chmod(history.appendingPathComponent("history.jsonl").path, 0) == 0)
        #expect(HealthCheck.collect(link: healthyLink, launch: LaunchIdentity(bootID: "boot", pid: 100, startToken: "7"), home: home, history: history,
                                        sources: sources(app: missingApp())).permissions == .init(state: .denied))
    }

    @Test func reviewsAreCountedOnlyFromAFreshFileOfALiveWriter() throws {
        let home = TestTemp.dir()
        let writer = LineageIdentity(pid: 400, startToken: "40")
        let live = table([400: .running(start: 40, uid: geteuid())])
        func alerts(_ other: ProcessProbe? = nil, _ change: (inout AlertState) -> Void = { _ in }) throws -> HealthReport.Alerts {
            let probe = other ?? live
            var state = AlertState(boot: "boot", writer: writer, checkedAt: noon, checkedAwake: awakeNow - 1_000_000_000)
            for i in 0..<4 {
                var item = AlertItem(id: "left.\(i).1", kind: .leftProcesses, since: noon)
                item.name = "secret-process-\(i)"
                item.session = "secret-session"
                if i < 3 { item.openedAt = noon }
                if i == 0 { item.muted = true }
                state.items.append(item)
            }
            change(&state)
            try AlertFile.replace(state, home: home)
            return HealthCheck.collect(link: healthyLink, launch: LaunchIdentity(bootID: "boot", pid: 100, startToken: "7"), home: home,
                                       sources: sources(app: missingApp(), probe)).alerts
        }
        #expect(try alerts() == .init(state: .fresh, open: 3, needsReview: 2, lowerBound: nil), "a muted review is open and needs no look")
        #expect(try alerts { $0.incomplete = true } == .init(state: .fresh, open: 3, needsReview: 2, lowerBound: true))
        #expect(try alerts { $0.items = [] } == .init(state: .fresh, open: 0, needsReview: 0, lowerBound: nil))
        #expect(try alerts { $0.enabled = false } == .init(state: .off))
        #expect(try alerts { $0.checkedAwake = awakeNow - Alerts.staleNs - 1 } == .init(state: .stale), "old data has no counts")
        #expect(try alerts { $0.boot = "before" } == .init(state: .unavailable))
        #expect(try alerts(table()) == .init(state: .unavailable), "the writer ended: never \"no reviews\"")
        #expect(try alerts(table([400: .running(start: 41, uid: geteuid())])) == .init(state: .unavailable))
        try Data("{".utf8).write(to: Alerts.fileURL(home: home))
        #expect(HealthCheck.collect(link: healthyLink, launch: LaunchIdentity(bootID: "boot", pid: 100, startToken: "7"), home: home,
                                    sources: sources(app: missingApp(), live)).alerts == .init(state: .unavailable))
    }

    @Test func theMenuAppAndTheAlertWriterMustAgree() throws {
        let home = TestTemp.dir()
        let path = "/fixture/Cydeck.app/Contents/MacOS/Cydeck"
        let menu = MenuInstance(bootID: "boot", pid: 300, startToken: "30", version: String(repeating: "\"", count: 400), executablePath: path)
        #expect(menu.write(home: home))
        func report(_ processes: [Int32: Proc.Observation], writer: LineageIdentity) throws -> HealthReport {
            try AlertFile.replace(AlertState(boot: "boot", writer: writer, checkedAt: noon, checkedAwake: awakeNow), home: home)
            return HealthCheck.collect(link: healthyLink, launch: LaunchIdentity(bootID: "boot", pid: 100, startToken: "7"), home: home,
                                       sources: sources(app: missingApp(), table(processes, paths: [300: path])))
        }
        let me: Proc.Observation = .running(start: 30, uid: geteuid()), other: Proc.Observation = .running(start: 31, uid: geteuid())
        let one = try report([300: me], writer: .init(pid: 300, startToken: "30"))
        #expect(one.menu.state == .verified && one.menu.pid == 300 && one.menu.version?.count == 32, "a version from a file is cut")
        #expect(one.alerts.state == .fresh)
        #expect(try report([300: me, 301: other], writer: .init(pid: 301, startToken: "31")).menu == .init(state: .ambiguous))
        #expect(try report([301: other], writer: .init(pid: 301, startToken: "31")).menu == .init(state: .ambiguous))
        #expect(try report([:], writer: .init(pid: 301, startToken: "31")).menu == .init(state: .stopped), "a writer that ended is no second app")
        #expect(HealthCheck.alertWriter(home: home, probe: table([301: other])) == LineageIdentity(pid: 301, startToken: "31"))
        #expect(HealthCheck.alertWriter(home: home, probe: table()) == nil)
    }
}

@Suite(.serialized) struct HealthToolTests {
    private func structured(_ response: Object?) -> Object? { (response?["result"] as? Object)?["structuredContent"] as? Object }

    @Test func theToolTakesNoArgumentAndIsListedAsReadOnly() async throws {
        let tool = try #require(MCPServer.tools.first { $0["name"] as? String == "get_health" })
        #expect(tool["title"] as? String == "Health")
        let schema = try #require(tool["inputSchema"] as? Object)
        #expect(schema["type"] as? String == "object" && (schema["properties"] as? Object)?.isEmpty == true)
        #expect(schema["additionalProperties"] as? Bool == false && schema["required"] == nil)
        #expect(tool["annotations"] as? [String: Bool] == ["readOnlyHint": true, "openWorldHint": false])
        let description = try #require(tool["description"] as? String)
        for word in ["report", "notify", "tell", "user", "must", "always"] { #expect(!description.lowercased().contains(word), "\(word): facts only") }

        // The pointer sits in the part of the instructions that every client keeps.
        let text = MCPServer.instructions
        let index = try #require(text.range(of: "\nHealth on demand: get_health\n"))
        #expect(text.utf8.distance(from: text.startIndex, to: index.upperBound) <= 512 && text.utf8.count <= 768)
        #expect(text.split(separator: "\n").count(where: { $0.contains("get_health") }) == 1)
    }

    @Test func aHealthCheckAnswersFromRecordedStateAndCompletesTheExchange() async throws {
        let home = TestTemp.dir(), h = MCPHarness(home: home)
        defer { h.close() }
        await h.initialize()
        h.call(1, "get_health")
        let early = try #require(structured(await h.response(1)))
        #expect((early["link"] as? Object)?["phase"] as? String == "observedWithoutReady", "asked before the client confirmed the handshake")
        await h.ready()
        h.call(2, "get_health")
        let response = try #require(await h.response(2))
        let result = try #require(response["result"] as? Object)
        #expect(result["isError"] as? Bool == false)
        let content = try #require(structured(response))
        #expect(Set(content.keys) == ["schema", "link", "server", "installed", "menu", "collector", "permissions", "alerts"] && content["schema"] as? Int == 1)
        let wire = try #require(content["link"] as? Object)
        #expect(wire["phase"] as? String == "connected" && wire["protocol"] as? String == "2025-06-18" && wire["registry"] as? String == "written")
        #expect(wire["managed"] as? Bool == false && wire["reverseProbe"] as? String == "not_requested")
        #expect((content["server"] as? Object)?["version"] as? String == CydeckVersion.current)
        #expect((content["installed"] as? Object)?["state"] as? String == "missing" && (content["server"] as? Object)?["pathMatch"] is NSNull)
        #expect((content["menu"] as? Object)?["state"] as? String == "unknown" && (content["collector"] as? Object)?["state"] as? String == "unknown")
        #expect((content["alerts"] as? Object)?["state"] as? String == "off" && (content["permissions"] as? Object)?["state"] as? String == "unknown")

        // The text ends with the same object.
        let text = try #require((result["content"] as? [Object])?.first?["text"] as? String)
        let last = try #require(text.split(separator: "\n").last)
        #expect(NSDictionary(dictionary: content).isEqual(to: try #require(JSONSerialization.jsonObject(with: Data(last.utf8)) as? Object)))
        #expect(text.hasPrefix("Link connected, protocol 2025-06-18, registry written. CLI \(CydeckVersion.current), installed unknown (missing)"))
        let line = try #require(await h.line(2))
        #expect(line.utf8.count <= MCPServer.maxResponseBytes)
        #expect(!line.contains(home.path) && !line.contains("/Volumes") && !line.contains("/Users"), "no path")
        for word in ["Report", "notify", "tell the user"] { #expect(!line.contains(word)) }

        // The request and its answer are one exchange in the record. No sample, no log line and no new file came of it.
        #expect(await eventually(10) { await h.record?.impulses?.contains { $0.exchange == .mutualHealthCheck } == true })
        #expect(await h.record?.impulses?.contains { $0.exchange == .inboundRequest(.health) } == true)
        #expect(await h.record?.impulses?.contains { $0.exchange == .outboundTelemetry(.health) } == false)
        #expect(ActivityStore(directory: home).recentCalls(limit: 50).isEmpty)
        for name in ["activity.jsonl", "history.jsonl", "alerts.json", MenuInstance.fileName] { #expect(!files(home).contains(name), "\(name)") }
    }

    @Test func aHealthCheckWithArgumentsIsRefusedAndIsNoCompletedCheck() async throws {
        let h = MCPHarness()
        defer { h.close() }
        await h.initialize()
        await h.ready()
        h.call(1, "get_health", ["verbose": true])
        let result = try #require(await h.response(1)?["result"] as? Object)
        #expect(result["isError"] as? Bool == true)
        #expect(((result["content"] as? [Object])?.first?["text"] as? String)?.contains("get_health takes no arguments") == true)
        #expect(await eventually(10) { await h.record?.impulses?.contains { $0.exchange == .outboundTelemetry(.health) } == true })
        #expect(await h.record?.impulses?.contains { $0.exchange == .mutualHealthCheck } == false)
    }

    @Test func theLargestHealthAnswerFitsWithTheLongestEscapedId() async throws {
        let h = MCPHarness()
        defer { h.close() }
        let quotes = String(repeating: "\"", count: 32)
        var report = HealthReport(link: .init(phase: .observedWithoutReady, protocol: "2025-11-25", managed: true, registry: "unavailable"),
                                  server: .init(version: quotes, pathMatch: false, buildMatch: false, replaced: true),
                                  installed: .init(state: .ambiguous, version: quotes), menu: .init(state: .ambiguous, pid: .max, version: quotes),
                                  collector: .init(state: .unknown, ageSeconds: 1_000_000_000, unavailable: ["cpu", "gpu", "memory", "memoryPressure", "network", "disk"]),
                                  permissions: .init(state: .unknown), alerts: .init(state: .unavailable, open: .max, needsReview: .max, lowerBound: true))
        for id in [String(repeating: "\u{1}", count: MCPServer.maxIDBytes), String(repeating: "\"", count: MCPServer.maxIDBytes), String(repeating: "가", count: 85)] {
            #expect(MCPServer.validID(id))
            let line = MCPServer.line(try h.server.healthResponse(report, id: id), toolCall: true)
            #expect(line.count <= MCPServer.maxResponseBytes, "\(line.count)")
            let object = try #require(JSONSerialization.jsonObject(with: line) as? Object)
            #expect(object["id"] as? String == id)
            let result = try #require(object["result"] as? Object)
            let content = try #require(result["structuredContent"] as? Object)
            #expect(content["schema"] as? Int == 1 && (content["alerts"] as? Object)?["lowerBound"] as? Bool == true)
        }
        // The list of missing readings is the one part that can go.
        let trimmed = report.trim(), again = report.trim()
        #expect(trimmed && !again && report.collector.unavailable.isEmpty && report.collector.unavailableOmitted == 6)
        #expect((try json(report)["collector"] as? Object)?["unavailableOmitted"] as? Int == 6)
    }
}
