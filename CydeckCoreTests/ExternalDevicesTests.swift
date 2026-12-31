import Foundation
import Testing
@testable import CydeckCore

@Test func externalDeviceAssembleClassifiesSixImplantSlotsDeterministically() {
    let raw = ExternalDeviceProbe.RawInputs(
        thunderbolt: [.init(depth: 1, name: nil, vendor: nil)],
        usb: [
            .init(name: "UGREEN TBT5 Docking Station 10-in-1", vendor: "UGREEN", speedCode: 5),
            .init(name: "USB3.1 Hub", vendor: "VIA Labs, Inc.", speedCode: 5),
            .init(name: "USB 2.0 BILLBOARD", vendor: "VLI Inc.", speedCode: 1),
            .init(name: "RTL9210B-CG", vendor: "Realtek", speedCode: 3),
            .init(name: "External Disk 3.0", vendor: "JMicron", speedCode: 3),
            .init(name: "Apple iPad", vendor: "Apple Inc.", speedCode: 3),
            .init(name: "AX88179A", vendor: "ASIX", speedCode: 3),
            .init(name: "USB PnP Audio Device", vendor: nil, speedCode: 1),
        ],
        volumes: [
            .init(name: "eyemac", path: "/", totalBytes: 2_000_000_000_000, availableBytes: 1_118_000_000_000),
            .init(name: "medias", path: "/Volumes/medias", totalBytes: 525_000_000_000, availableBytes: 406_000_000_000),
            .init(name: "datas", path: "/Volumes/datas", totalBytes: 480_000_000_000, availableBytes: 357_000_000_000),
        ],
        displays: [.init(name: "LS32D80xU", width: 3840, height: 2160, refreshHz: 60)],
        audio: [.init(name: "LS32D80xU", transport: "HDMI"), .init(name: "USB PnP Audio Device", transport: "USB")]
    )

    let report = ExternalDeviceProbe.assemble(raw)
    #expect(report.slots.map(\.slot) == ImplantSlotID.allCases)
    #expect(report.linkedCount == 6)

    #expect(report.slot(.dock).primaryName == "UGREEN TBT5 Docking Station 10-in-1")
    #expect(report.slot(.dock).badge == "TB5")
    #expect(report.slot(.optics).primaryName == "LS32D80xU")
    #expect(report.slot(.optics).badge == "60Hz")
    #expect(report.slot(.audio).primaryName == "USB PnP Audio Device")
    #expect(report.slot(.storage).primaryName == "3 EXT VOLS")
    #expect(report.slot(.storage).badge == "1.88T")
    #expect(report.slot(.link).primaryName == "Apple iPad")
    #expect(report.slot(.uplink).primaryName == "AX88179A")
    #expect(report.slot(.uplink).badge == "GbE")
    #expect(!report.text().contains("BILLBOARD"))
}

@Test func externalDeviceReportTrimsWithinMCPBudgetAndAnswersToolCall() async throws {
    let big = ExternalDeviceProbe.RawInputs(
        usb: (0..<40).map { i in .init(name: "External Device Number \(i) With A Very Long Product Descriptor", vendor: "Vendor \(i)", speedCode: 3) }
    )
    var report = ExternalDeviceProbe.assemble(big)
    let initialDevices = report.slots.reduce(0) { $0 + $1.devices.count }
    #expect(initialDevices > 0)
    let trimmed = report.trim()
    #expect(trimmed)
    #expect((report.omittedDevices ?? 0) == 1)

    let dir = TestTemp.dir()
    let server = MCPServer(history: HistoryStore(directory: dir),
                           activity: ActivityStore(directory: dir),
                           tracks: TrackManager(),
                           name: "test")
    let reply = try server.externalDevicesResponse(await ExternalDeviceProbe.collect(), id: 42)
    let line = MCPServer.line(reply, toolCall: true)
    #expect(line.count <= MCPServer.maxResponseBytes)
    let parsed = try JSONSerialization.jsonObject(with: line)
    let msg = try #require(parsed as? [String: Any])
    let result = try #require(msg["result"] as? [String: Any])
    #expect(result["isError"] as? Bool == false)
    let structured = try #require(result["structuredContent"] as? [String: Any])
    let slots = try #require(structured["slots"] as? [[String: Any]])
    #expect(slots.count == 6)
}

@Test func aBatteryIsTheLevelThatTheDeviceGives() {
    func battery(_ capacity: Any?, _ charging: Any?, _ full: Any?) -> DeviceBattery { .init(capacity: capacity, charging: charging, full: full) }
    #expect(battery(88, true, false) == .init(percent: 88, state: .charging))
    #expect(battery(100, false, true) == .init(percent: 100, state: .full))
    #expect(battery(80, false, false) == .init(percent: 80, state: .notCharging))
    #expect(battery(0, true, false) == .init(percent: 0, state: .charging))
    #expect(battery(88, nil, nil) == .init(percent: 88, state: .unknown))
    // No level, or one that cannot be: never 0 %.
    for capacity in [nil, "88", -1, 101] as [Any?] { #expect(battery(capacity, true, false) == .unknown) }
}

@Test func onlyMeasuredSlotsHaveAFraction() throws {
    func report(_ battery: DeviceBattery?, volumes: [ExternalDeviceProbe.RawExternalVolume] = []) -> ExternalDeviceReport {
        ExternalDeviceProbe.assemble(.init(
            thunderbolt: [.init(depth: 1)],
            usb: [.init(name: "USB Keyboard", speedCode: 2), .init(name: "iPad", vendor: "Apple Inc.", speedCode: 2, battery: battery),
                  .init(name: "AX88179A", speedCode: 3), .init(name: "USB PnP Audio Device", speedCode: 1), .init(name: "External Disk 3.0", speedCode: 3)],
            volumes: volumes, displays: [.init(name: "LS32D80xU", width: 3840, height: 2160, refreshHz: 60)]))
    }
    let charging = report(.init(percent: 57, state: .charging), volumes: [.init(name: "a", path: "/a", totalBytes: 1000, availableBytes: 950)])
    #expect(charging.linkedCount == 6)
    let link = charging.slot(.link)
    #expect(link.primaryName == "iPad" && link.badge == "57%" && link.fillFraction == 0.57 && link.battery?.state == .charging && link.count == 2)
    #expect(abs((charging.slot(.storage).fillFraction ?? 0) - 0.05) < 0.0001)
    #expect(charging.text().contains("LINK: iPad (57% · charging"))
    for id in [ImplantSlotID.dock, .optics, .audio, .uplink] { #expect(charging.slot(id).fillFraction == nil, "\(id)") }

    let silent = report(.unknown)
    #expect(silent.slot(.link).badge == "--%" && silent.slot(.link).battery == .unknown && silent.text().contains("battery unknown"))
    // The count of attached devices is no level.
    #expect(report(nil).slot(.link).badge == "USB")
    for report in [silent, report(nil)] {
        let slots = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any])["slots"] as? [[String: Any]]
        #expect(slots?.count == 6 && slots?.allSatisfy { $0["fillFraction"] == nil } == true)
    }
}

@Test func twoDevicesOfOneNameKeepTheirOwnBattery() {
    let report = ExternalDeviceProbe.assemble(.init(usb: [
        .init(name: "iPad", speedCode: 2, battery: .init(percent: 40, state: .charging)), .init(name: "iPad", speedCode: 2, battery: .init(percent: 90, state: .full)),
        .init(name: "USB Keyboard", speedCode: 2), .init(name: "USB Keyboard", speedCode: 2),
    ]))
    #expect(report.slot(.link).devices.map(\.battery?.percent) == [40, 90, nil])
}

@Test func aBatteryLevelIsNeverOlderThanItsLimitOrItsCable() async {
    typealias Port = DeviceBatteryReader.Port
    let reader = DeviceBatteryReader(), start = ContinuousClock.now
    /// The levels that the reader gives, -1 for unknown, and the locations it asked.
    func read(_ ports: [Port], at second: Int, _ percent: Int?) async -> ([Port: Int], asked: [UInt32]) {
        let (asked, ask) = AsyncStream<UInt32>.makeStream()
        let levels = await reader.read(ports, at: start + .seconds(second)) { location in
            ask.yield(location)
            return percent.map { .init(percent: $0, state: .charging) } ?? .unknown
        }
        ask.finish()
        return (levels.mapValues { $0.percent ?? -1 }, await asked.reduce(into: []) { $0.append($1) })
    }
    let port = Port(location: 7, entry: 1), again = Port(location: 7, entry: 2), other = Port(location: 8, entry: 3)
    #expect(await read([port], at: 0, 50) == ([port: 50], [7]))
    #expect(await read([port], at: 29, 51) == ([port: 50], []))
    #expect(await read([port], at: 30, 51) == ([port: 51], [7]))
    // Attached again on the same port: the old level is gone, also when the device does not answer.
    #expect(await read([again], at: 31, nil) == ([again: -1], [7]))
    #expect(await read([again], at: 40, 52) == ([again: -1], []))
    #expect(await read([again], at: 41, 52) == ([again: 52], [7]))
    #expect(await read([again, other], at: 42, 60) == ([again: 52, other: 60], [8]))
    // Detached: nothing is asked and nothing is kept.
    #expect(await read([], at: 43, 53) == ([:], []))
    #expect(await read([again], at: 44, 54) == ([again: 54], [7]))
    // Too old and no answer.
    #expect(await read([again], at: 74, nil) == ([again: -1], [7]))
}

@Test(.timeLimit(.minutes(1))) func aSilentDeviceHoldsUpNoOther() async {
    let (answered, answer) = AsyncStream<Void>.makeStream()
    let levels = await DeviceBatteryReader().read([.init(location: 7, entry: 1), .init(location: 8, entry: 2)]) { location in
        if location == 7 { for await _ in answered {} } else { answer.finish() }
        return .init(percent: Int(location), state: .full)
    }
    #expect(levels.count == 2)
}

@Test func aDeviceIsAskedInAProcessThatEnds() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "cydeck-battery-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func ask(_ script: String, limit: TimeInterval = 20) async throws -> DeviceBattery {
        let tool = folder.appending(path: UUID().uuidString)
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        return await DeviceBatteryReader.ask(7, tool: tool.path, limit: limit)
    }
    let json = #"echo '{"percent":57,"state":"charging"}'"#
    #expect(try await ask(#"[ "$*" = "device-battery 7" ] && "# + json) == .init(percent: 57, state: .charging))
    #expect(try await ask(json + "; exit 1") == .unknown)
    #expect(try await ask("echo 57") == .unknown)
    #expect(await DeviceBatteryReader.ask(7, tool: folder.appending(path: "none").path) == .unknown)
    #expect(await DeviceBatteryReader.ask(7, tool: nil) == .unknown)
    let start = ContinuousClock.now
    #expect(try await ask(json + "; exec sleep 60", limit: 0.2) == .unknown)
    #expect(ContinuousClock.now - start < .seconds(20))
}
