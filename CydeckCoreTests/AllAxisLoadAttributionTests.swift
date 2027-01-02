import Darwin
import Foundation
import Testing
@testable import CydeckCore

struct AllAxisLoadAttributionTests {
    // MARK: - 1. Zero external CLI tools for load analysis

    /// A zone that a person opens asks for a scan at once. Less than `minProcessInterval` after the last one it only primes
    /// the counters, so the last rows stay, but never longer than the counters count.
    @Test func aScanThatOnlyPrimesKeepsTheLastRows() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        func rows(_ name: String) -> [ZoneProcessRow] { [ZoneProcessRow(pid: 1, name: name, fraction: 0.4, primaryValue: 42)] }
        func primes(after seconds: Double) -> ZoneProcessSnapshot {
            ZoneProcessSnapshot(observedAt: start + seconds, rows: [.cpu: rows("idle"), .memory: rows("Xcode")], isPrimed: false, primedZones: [.memory])
        }
        let last = ZoneProcessSnapshot(observedAt: start, rows: [.cpu: rows("WindowServer"), .memory: rows("Safari")], isPrimed: false, primedZones: [.cpu, .memory])
        let soon = primes(after: 0.1).keepingRows(of: last)
        #expect(soon.isPrimed(for: .cpu) && soon.rows(for: .cpu) == rows("WindowServer") && soon.rows(for: .memory) == rows("Xcode") && !soon.isPrimed)
        #expect(!soon.isPrimed(for: .gpu))
        let again = primes(after: 0.2).keepingRows(of: soon)
        #expect(again.rows(for: .cpu) == rows("WindowServer"))
        #expect(!primes(after: SystemSampler.maxProcessInterval + 0.1).keepingRows(of: again).isPrimed(for: .cpu), "kept rows do not get younger")
        #expect(last.keepingRows(of: again).rows(for: .cpu) == rows("WindowServer"))
    }

    @Test func loadAnalysisSourcesContainZeroExternalNetworkOrProfilingCLIs() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let loadFiles = [
            "CydeckCore/ZoneProcessSampler.swift",
            "CydeckCore/KernelNetworkStats.swift",
            "CydeckCore/GPUProcessSampler.swift",
            "CydeckCore/SystemSampler.swift",
            "CydeckCore/Diagnosis.swift",
        ]
        let forbidden = ["/usr/bin/nettop", "/usr/bin/lsof", "/usr/bin/top", "/usr/bin/iotop", "/usr/bin/powermetrics"]
        for relative in loadFiles {
            let source = try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
            for tool in forbidden {
                #expect(!source.contains(tool), "\(relative) must not invoke external CLI \(tool)")
            }
        }
    }

    // MARK: - 2. KernelNetworkStats binary parser & live non-root smoke test

    private func makePacket(length: Int, type: UInt32 = 10006, srcRef: UInt64, provider: UInt32,
                            rx: UInt64, tx: UInt64, pid: Int32, epid: Int32 = 0, name: String) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: length)
        bytes.withUnsafeMutableBytes { buf in
            buf.storeBytes(of: UInt64(7).littleEndian, toByteOffset: 0, as: UInt64.self)
            buf.storeBytes(of: type.littleEndian, toByteOffset: 8, as: UInt32.self)
            buf.storeBytes(of: UInt16(length).littleEndian, toByteOffset: 12, as: UInt16.self)
            buf.storeBytes(of: srcRef.littleEndian, toByteOffset: 16, as: UInt64.self)
            buf.storeBytes(of: rx.littleEndian, toByteOffset: 40, as: UInt64.self)
            buf.storeBytes(of: tx.littleEndian, toByteOffset: 56, as: UInt64.self)
            buf.storeBytes(of: provider.littleEndian, toByteOffset: 144, as: UInt32.self)
            if provider == KernelNetworkStats.providerTCPKernel || provider == KernelNetworkStats.providerTCPUserland {
                buf.storeBytes(of: pid.littleEndian, toByteOffset: 268, as: Int32.self)
                buf.storeBytes(of: epid.littleEndian, toByteOffset: 272, as: Int32.self)
                for (i, b) in Array(name.utf8.prefix(63)).enumerated() { buf[348 + i] = b }
            } else if provider == KernelNetworkStats.providerUDPKernel || provider == KernelNetworkStats.providerUDPUserland {
                buf.storeBytes(of: pid.littleEndian, toByteOffset: 276, as: Int32.self)
                buf.storeBytes(of: epid.littleEndian, toByteOffset: 280, as: Int32.self)
                for (i, b) in Array(name.utf8.prefix(63)).enumerated() { buf[284 + i] = b }
            }
        }
        return bytes
    }

    @Test func kernelNetworkStatsDecodesTCPAndUDPAndRejectsMalformedPackets() {
        let tcp = makePacket(length: 512, srcRef: 10, provider: KernelNetworkStats.providerTCPKernel,
                             rx: 12_345_678, tx: 9_876_543, pid: 100, epid: 4242, name: "language_server")
        let tcpParsed = tcp.withUnsafeBytes { KernelNetworkStats.parseSourceUpdate($0) }
        #expect(tcpParsed?.srcRef == 10)
        #expect(tcpParsed?.pid == 4242, "effective PID takes precedence over raw PID")
        #expect(tcpParsed?.name == "language_server")
        #expect(tcpParsed?.rxBytes == 12_345_678 && tcpParsed?.txBytes == 9_876_543)

        let udp = makePacket(length: 432, srcRef: 22, provider: KernelNetworkStats.providerUDPKernel,
                             rx: 444_000, tx: 888_000, pid: 0, epid: 53932, name: "RemoteDebug")
        let udpParsed = udp.withUnsafeBytes { KernelNetworkStats.parseSourceUpdate($0) }
        #expect(udpParsed?.srcRef == 22 && udpParsed?.pid == 53932 && udpParsed?.name == "RemoteDebug")
        #expect(udpParsed?.rxBytes == 444_000 && udpParsed?.txBytes == 888_000)

        // Malformed / short / zero-length packets must never crash or loop.
        #expect([UInt8](repeating: 0, count: 64).withUnsafeBytes { KernelNetworkStats.parseSourceUpdate($0) } == nil)
        let unknownProv = makePacket(length: 512, srcRef: 3, provider: 99, rx: 1, tx: 2, pid: 5, name: "x")
        #expect(unknownProv.withUnsafeBytes { KernelNetworkStats.parseSourceUpdate($0) } == nil)
        var visited = 0
        let stream = tcp + udp + [UInt8](repeating: 0, count: 16)
        stream.withUnsafeBytes { raw in
            KernelNetworkStats.walkMessages(raw) { _, type, _ in
                if type == 10006 { visited += 1 }
            }
        }
        #expect(visited == 2)
    }

    @Test func kernelNetworkStatsSamplesLiveWithoutRootOrExternalTools() {
        let stats = KernelNetworkStats()
        let first = stats.sample(pids: Proc.allPids())
        #expect(!first.socketFallback, "com.apple.network.statistics should connect natively without root")
        #expect(!first.primed)
    }

    // MARK: - 3. All 6 ProcessSort axes rank and serialize cleanly

    @Test func topProcessesRanksAndSerializesAllSixAxesWithinBudget() throws {
        var cpuProc = ProcessUsage(startToken: nil, ppid: 1, pid: 10, name: "compiler", cpuPercent: 240, memoryBytes: 200 << 20)
        cpuProc.gpuPercent = 1; cpuProc.readBytesPerSecond = 1_000; cpuProc.writeBytesPerSecond = 2_000
        cpuProc.networkRxBytesPerSecond = 100; cpuProc.networkTxBytesPerSecond = 100; cpuProc.energyWatts = 2.0; cpuProc.wakeupsPerSecond = 20

        var memProc = ProcessUsage(startToken: nil, ppid: 1, pid: 20, name: "browser", cpuPercent: 15, memoryBytes: 8 << 30)
        memProc.pageInsPerSecond = 45.2

        var gpuProc = ProcessUsage(startToken: nil, ppid: 1, pid: 30, name: "renderer", cpuPercent: 30, memoryBytes: 500 << 20)
        gpuProc.gpuPercent = 88.5

        var diskProc = ProcessUsage(startToken: nil, ppid: 1, pid: 40, name: "archiver", cpuPercent: 20, memoryBytes: 100 << 20)
        diskProc.readBytesPerSecond = 120_000_000; diskProc.writeBytesPerSecond = 240_000_000

        var netProc = ProcessUsage(startToken: nil, ppid: 1, pid: 50, name: "downloader", cpuPercent: 12, memoryBytes: 90 << 20)
        netProc.networkRxBytesPerSecond = 85_000_000; netProc.networkTxBytesPerSecond = 5_000_000; netProc.networkSockets = 14

        var pwrProc = ProcessUsage(startToken: nil, ppid: 1, pid: 60, name: "encoder", cpuPercent: 95, memoryBytes: 300 << 20)
        pwrProc.energyWatts = 19.45; pwrProc.wakeupsPerSecond = 420.6

        let all = [cpuProc, memProc, gpuProc, diskProc, netProc, pwrProc]
        let sampler = SystemSampler()
        let expectedLeaders: [(ProcessSort, Int32, String)] = [
            (.cpu, 10, "CPU"),
            (.memory, 20, "MEMORY"),
            (.gpu, 30, "GPU"),
            (.disk, 40, "READ"),
            (.network, 50, "RX"),
            (.power, 60, "POWER"),
        ]
        for (sort, expectedPid, expectedHeader) in expectedLeaders {
            let ranked = sampler.topProcesses(sortedBy: sort, limit: 3, from: all)
            #expect(ranked.first?.pid == expectedPid, "sort \(sort) leader mismatch")
            let table = ProcessTable.text(ranked, sort: sort)
            #expect(table.contains(expectedHeader), "table for \(sort) missing header \(expectedHeader)")

            let data = try MCPServer.encoder.encode(ranked.first!)
            let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            switch sort {
            case .cpu:
                #expect(json["gpuPercent"] == nil && json["energyWatts"] == nil && json["networkRxBytesPerSecond"] == nil)
            case .memory:
                #expect(json["pageInsPerSecond"] as? Double == 45.2)
            case .gpu:
                #expect(json["gpuPercent"] as? Double == 88.5)
            case .disk:
                #expect(json["readBytesPerSecond"] as? Double == 120_000_000)
                #expect(json["writeBytesPerSecond"] as? Double == 240_000_000)
            case .network:
                #expect(json["networkRxBytesPerSecond"] as? Double == 85_000_000)
                #expect(json["networkSockets"] as? Int == 14)
            case .power:
                #expect(json["energyWatts"] as? Double == 19.45)
                #expect(json["wakeupsPerSecond"] as? Double == 420.6)
            }
        }
    }

    // MARK: - 4. Diagnosis detects all 6 axes & produces ordered root-cause attribution

    @Test func diagnosisDetectsGPUAndDiskIOAndNetworkAndPowerWithCulprits() {
        var sample = Snapshot(
            timestamp: Date(timeIntervalSince1970: 1_800_000_000), sampleIntervalSeconds: 1.0,
            cpu: .init(usagePercent: 32, userPercent: 24, systemPercent: 8, logicalCores: 12,
                       loadAverage1m: 4.0, loadAverage5m: 3.5, loadAverage15m: 3.0),
            gpu: .init(usagePercent: 92, rendererPercent: 89, tilerPercent: 35, memoryInUseBytes: 4 << 30,
                       memoryAllocatedBytes: 6 << 30, name: "Apple M4 Pro"),
            memory: .init(totalBytes: 32 << 30, usedBytes: 18 << 30, appBytes: 10 << 30, wiredBytes: 4 << 30,
                          compressedBytes: 4 << 30, cachedBytes: 4 << 30, swapUsedBytes: 0, pressure: "normal"),
            disk: .init(mountPath: "/", totalBytes: 1000 << 30, availableBytes: 400 << 30,
                        availableForImportantUsageBytes: 400 << 30, readBytesPerSecond: 150_000_000, writeBytesPerSecond: 320_000_000),
            network: .init(receivedBytesPerSecond: 90_000_000, sentBytesPerSecond: 15_000_000,
                           receivedTotalBytes: 10 << 30, sentTotalBytes: 2 << 30, interfaces: ["en0"]),
            battery: .init(percent: 65, isCharging: false, powerSource: "Battery Power", minutesRemaining: 90),
            uptimeSeconds: 3600, thermalState: "nominal",
            sensors: .init(fans: [], cpuTempCelsius: 72, gpuTempCelsius: 81, ssdTempCelsius: 48, systemWatts: 36.4)
        )

        var gpuCulprit = ProcessUsage(startToken: "1", ppid: 1, pid: 101, name: "Blender", cpuPercent: 25, memoryBytes: 3 << 30)
        gpuCulprit.gpuPercent = 87.3; gpuCulprit.energyWatts = 22.1; gpuCulprit.wakeupsPerSecond = 180
        var diskCulprit = ProcessUsage(startToken: "2", ppid: 1, pid: 202, name: "rsync", cpuPercent: 18, memoryBytes: 400 << 20)
        diskCulprit.readBytesPerSecond = 140_000_000; diskCulprit.writeBytesPerSecond = 300_000_000; diskCulprit.diskRate = 440_000_000
        var netCulprit = ProcessUsage(startToken: "3", ppid: 1, pid: 303, name: "curl", cpuPercent: 8, memoryBytes: 80 << 20)
        netCulprit.networkRxBytesPerSecond = 88_000_000; netCulprit.networkTxBytesPerSecond = 12_000_000; netCulprit.networkSockets = 4

        let all = [gpuCulprit, diskCulprit, netCulprit]
        let diag = Diagnosis.make(purpose: "slowdown", snapshot: sample, top: [gpuCulprit],
                                  allProcesses: all, networkSource: "ntstat")
        #expect(diag.status == "issue_detected")
        let metrics = Set(diag.evidence.map(\.metric))
        #expect(metrics == ["gpu", "diskIO", "network", "power"])
        #expect(diag.evidence.first { $0.metric == "gpu" }?.detail.contains("Blender") == true)
        #expect(diag.evidence.first { $0.metric == "diskIO" }?.detail.contains("rsync") == true)
        #expect(diag.evidence.first { $0.metric == "network" }?.detail.contains("curl") == true)
        #expect(diag.evidence.first { $0.metric == "power" }?.detail.contains("Blender") == true)

        let causes = diag.causes ?? []
        #expect(causes.count == 6)
        // Busy axes (gpu, disk, network, power) must precede normal axes (cpu, memory).
        #expect(causes.prefix(4).allSatisfy { $0.state == "busy" || $0.state == "critical" })
        #expect(causes.first { $0.axis == "gpu" }?.culprits.first?.name == "Blender")
        #expect(causes.first { $0.axis == "disk" }?.culprits.first?.name == "rsync")
        #expect(causes.first { $0.axis == "network" }?.culprits.first?.name == "curl")
        #expect(causes.first { $0.axis == "power" }?.culprits.first?.name == "Blender")

        // Socket fallback mode sets source == "sockets" and unit == "sockets".
        sample.network.receivedBytesPerSecond = 0; sample.network.sentBytesPerSecond = 0
        let fallbackDiag = Diagnosis.make(purpose: "slowdown", snapshot: sample, top: [gpuCulprit],
                                          allProcesses: all, networkSource: "sockets")
        let netCause = fallbackDiag.causes?.first { $0.axis == "network" }
        #expect(netCause?.source == "sockets")
        #expect(netCause?.culprits.first?.unit == "sockets" && netCause?.culprits.first?.value == 4)
    }

    // MARK: - 5. MCP end-to-end: get_top_processes (all 6 sorts) & diagnose_system stay <= 4096 B

    @Test func mcpExposesAllSixAxesWithin4096ByteBudget() async throws {
        let harness = MCPHarness()
        defer { harness.close() }
        await harness.initialize()

        for (idx, sort) in ProcessSort.allCases.enumerated() {
            let id = 100 + idx
            harness.call(id, "get_top_processes", ["sort": sort.rawValue, "limit": 5])
            let response = try #require(await harness.response(id))
            let result = try #require(response["result"] as? [String: Any])
            #expect(result["isError"] as? Bool == false, "sort \(sort.rawValue) failed: \(result)")
            let body = try #require(result["structuredContent"] as? [String: Any])
            #expect(body["sort"] as? String == sort.rawValue)
            if sort == .network {
                #expect(["ntstat", "sockets"].contains(body["networkSource"] as? String ?? ""))
            }
            let lineBytes = try #require(await harness.line(id)?.utf8.count)
            #expect(lineBytes <= MCPServer.maxResponseBytes, "get_top_processes(\(sort.rawValue)) exceeded 4096 B: \(lineBytes)")
        }

        harness.call(200, "diagnose_system", ["purpose": "slowdown"])
        let diagResp = try #require(await harness.response(200))
        let diagResult = try #require(diagResp["result"] as? [String: Any])
        #expect(diagResult["isError"] as? Bool == false)
        let diagBody = try #require(diagResult["structuredContent"] as? [String: Any])
        let causes = try #require(diagBody["causes"] as? [[String: Any]])
        #expect(!causes.isEmpty)
        let diagLineBytes = try #require(await harness.line(200)?.utf8.count)
        #expect(diagLineBytes <= MCPServer.maxResponseBytes, "diagnose_system exceeded 4096 B: \(diagLineBytes)")
    }
}
