import Darwin
import Foundation

/// Pure-Darwin in-process per-process network telemetry via the XNU `com.apple.network.statistics`
/// kernel control socket (`PF_SYSTEM` / `SYSPROTO_CONTROL`), with a native `proc_pidfdinfo` socket-count
/// fallback when the control channel is unavailable. Zero external CLI tools, zero root, zero locks/Dispatch.
///
/// Confined to one owner (actor or single task); never shared across threads.
public final class KernelNetworkStats: @unchecked Sendable {
    public struct ProcessCounters: Equatable, Sendable {
        public var pid: Int32
        public var name: String
        public var rxBytes: UInt64
        public var txBytes: UInt64
        public var socketCount: Int
    }

    public struct ProcessRate: Equatable, Sendable {
        public var pid: Int32
        public var name: String
        public var rxBytesPerSecond: Double
        public var txBytesPerSecond: Double
        public var lifetimeBytes: UInt64
        public var socketCount: Int
        public var isSocketFallback: Bool
    }

    public struct SampleResult: Equatable, Sendable {
        public var rates: [Int32: ProcessRate]
        public var primed: Bool
        public var socketFallback: Bool
    }

    public static let minInterval: Double = 0.25
    public static let maxInterval: Double = 15

    // MARK: XNU ntstat wire constants (bsd/net/ntstat.h)

    private static let controlName = "com.apple.network.statistics"
    private static let msgSuccess: UInt32 = 0
    private static let msgAddAllSrcs: UInt32 = 1002
    private static let msgGetUpdate: UInt32 = 1007
    private static let msgSrcRemoved: UInt32 = 10002
    private static let msgSrcUpdate: UInt32 = 10006

    static let providerTCPKernel: UInt32 = 2
    static let providerTCPUserland: UInt32 = 3
    static let providerUDPKernel: UInt32 = 4
    static let providerUDPUserland: UInt32 = 5
    static let providerQUICUserland: UInt32 = 8

    private static let subscribedProviders: [UInt32] = [
        providerTCPKernel, providerTCPUserland, providerUDPKernel, providerUDPUserland, providerQUICUserland
    ]

    /// Parsed subset of one `NSTAT_MSG_TYPE_SRC_UPDATE` message.
    public struct SourceUpdate: Equatable, Sendable {
        public var srcRef: UInt64
        public var provider: UInt32
        public var pid: Int32
        public var name: String
        public var rxBytes: UInt64
        public var txBytes: UInt64
    }

    private struct ActiveSource {
        var pid: Int32
        var name: String
        var rx: UInt64
        var tx: UInt64
    }

    private var fd: Int32 = -1
    private var nextContext: UInt64 = 100
    private var activeSources: [UInt64: ActiveSource] = [:]
    /// Bytes banked from sockets that closed while this channel stayed open, keeping per-PID totals monotonic.
    private var retiredTotals: [Int32: (name: String, rx: UInt64, tx: UInt64)] = [:]
    private var lastCounters: (at: UInt64, perPid: [Int32: ProcessCounters])?
    private var readBuffer = [UInt8](repeating: 0, count: 65536)

    public init() {}

    deinit {
        closeSocket()
    }

    public func reset() {
        closeSocket()
        activeSources.removeAll()
        retiredTotals.removeAll()
        lastCounters = nil
    }

    private func closeSocket() {
        if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
    }

    // MARK: - High-level rate sampling

    /// Samples per-process network byte rates via `com.apple.network.statistics`.
    /// Falls back to native `proc_pidfdinfo` IPv4/IPv6 socket counts if the kernel channel is unavailable.
    public func sample(pids: [Int32], now: UInt64 = Proc.nowNs()) -> SampleResult {
        if let counters = readKernelCounters(livePids: Set(pids)) {
            defer { lastCounters = (now, counters) }
            guard let prev = lastCounters else {
                var initial: [Int32: ProcessRate] = [:]
                initial.reserveCapacity(counters.count)
                for (pid, c) in counters {
                    initial[pid] = ProcessRate(pid: pid, name: Proc.name(pid) ?? c.name,
                                               rxBytesPerSecond: 0, txBytesPerSecond: 0,
                                               lifetimeBytes: c.rxBytes &+ c.txBytes,
                                               socketCount: c.socketCount, isSocketFallback: false)
                }
                return SampleResult(rates: initial, primed: false, socketFallback: false)
            }
            let wallSec = Double(now &- prev.at) / 1e9
            guard wallSec >= Self.minInterval, wallSec <= Self.maxInterval else {
                return SampleResult(rates: [:], primed: false, socketFallback: false)
            }
            var out: [Int32: ProcessRate] = [:]
            out.reserveCapacity(counters.count)
            for (pid, c) in counters {
                let old = prev.perPid[pid]
                let rxDelta: Double = if let old, c.rxBytes >= old.rxBytes { Double(c.rxBytes - old.rxBytes) / wallSec } else { 0 }
                let txDelta: Double = if let old, c.txBytes >= old.txBytes { Double(c.txBytes - old.txBytes) / wallSec } else { 0 }
                out[pid] = ProcessRate(pid: pid, name: Proc.name(pid) ?? c.name,
                                       rxBytesPerSecond: rxDelta, txBytesPerSecond: txDelta,
                                       lifetimeBytes: c.rxBytes &+ c.txBytes,
                                       socketCount: c.socketCount, isSocketFallback: false)
            }
            return SampleResult(rates: out, primed: true, socketFallback: false)
        }
        // Native Darwin libproc socket fallback (zero external tools).
        let sockets = Self.socketCounts(pids: pids)
        var fallback: [Int32: ProcessRate] = [:]
        fallback.reserveCapacity(sockets.count)
        for (pid, count) in sockets where count > 0 {
            fallback[pid] = ProcessRate(pid: pid, name: Proc.name(pid) ?? "pid \(pid)",
                                        rxBytesPerSecond: 0, txBytesPerSecond: 0,
                                        lifetimeBytes: 0, socketCount: count, isSocketFallback: true)
        }
        return SampleResult(rates: fallback, primed: true, socketFallback: true)
    }

    // MARK: - Kernel control socket (`com.apple.network.statistics`)

    private func ensureConnected() -> Bool {
        if fd >= 0 { return true }
        let sock = Darwin.socket(PF_SYSTEM, SOCK_DGRAM, SYSPROTO_CONTROL)
        guard sock >= 0 else { return false }

        var ctl = ctl_info()
        withUnsafeMutableBytes(of: &ctl.ctl_name) { dst in
            let bytes = Array(Self.controlName.utf8)
            for i in 0..<min(bytes.count, dst.count - 1) { dst[i] = bytes[i] }
        }
        // CTLIOCGINFO = _IOWR('N', 3, struct ctl_info) == 0xc0644e03 on macOS
        let ctlIOCGInfo: UInt = 0xc064_4e03
        guard Darwin.ioctl(sock, ctlIOCGInfo, &ctl) == 0, ctl.ctl_id != 0 else {
            Darwin.close(sock)
            return false
        }

        var addr = sockaddr_ctl()
        addr.sc_len = UInt8(MemoryLayout<sockaddr_ctl>.size)
        addr.sc_family = sa_family_t(AF_SYSTEM)
        addr.ss_sysaddr = UInt16(AF_SYS_CONTROL)
        addr.sc_id = ctl.ctl_id
        addr.sc_unit = 0
        let connected = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(sock, $0, socklen_t(MemoryLayout<sockaddr_ctl>.size)) == 0
            }
        }
        guard connected else {
            Darwin.close(sock)
            return false
        }

        let flags = Darwin.fcntl(sock, F_GETFL, 0)
        if flags >= 0 { _ = Darwin.fcntl(sock, F_SETFL, flags | O_NONBLOCK) }
        var rcvBuf: Int32 = 2 * 1024 * 1024
        _ = Darwin.setsockopt(sock, SOL_SOCKET, SO_RCVBUF, &rcvBuf, socklen_t(MemoryLayout<Int32>.size))

        fd = sock
        activeSources.removeAll()
        retiredTotals.removeAll()

        // Subscribe to TCP, UDP, and QUIC providers (non-root receives current-user kernel sources).
        var subscribedAny = false
        for prov in Self.subscribedProviders {
            var msg = [UInt8](repeating: 0, count: 64)
            nextContext &+= 1
            let ctx = nextContext
            msg.withUnsafeMutableBytes { buf in
                buf.storeBytes(of: ctx.littleEndian, toByteOffset: 0, as: UInt64.self)
                buf.storeBytes(of: Self.msgAddAllSrcs.littleEndian, toByteOffset: 8, as: UInt32.self)
                buf.storeBytes(of: UInt16(64).littleEndian, toByteOffset: 12, as: UInt16.self)
                buf.storeBytes(of: UInt16(0).littleEndian, toByteOffset: 14, as: UInt16.self)
                buf.storeBytes(of: prov.littleEndian, toByteOffset: 32, as: UInt32.self)
            }
            let sent = msg.withUnsafeBytes { Darwin.write(sock, $0.baseAddress, $0.count) }
            if sent == msg.count { subscribedAny = true }
        }
        guard subscribedAny else {
            closeSocket()
            return false
        }
        // Drain initial SRC_ADDED burst (non-blocking with short poll).
        drainMessages(untilContext: nil, maxWaitMs: 25)
        return true
    }

    private func readKernelCounters(livePids: Set<Int32>) -> [Int32: ProcessCounters]? {
        guard ensureConnected() else { return nil }
        // Drain any asynchronous SRC_ADDED / SRC_REMOVED notifications queued since the previous tick.
        drainMessages(untilContext: nil, maxWaitMs: 0)

        nextContext &+= 1
        let queryCtx = nextContext
        var req = [UInt8](repeating: 0, count: 24)
        req.withUnsafeMutableBytes { buf in
            buf.storeBytes(of: queryCtx.littleEndian, toByteOffset: 0, as: UInt64.self)
            buf.storeBytes(of: Self.msgGetUpdate.littleEndian, toByteOffset: 8, as: UInt32.self)
            buf.storeBytes(of: UInt16(24).littleEndian, toByteOffset: 12, as: UInt16.self)
            buf.storeBytes(of: UInt16(0).littleEndian, toByteOffset: 14, as: UInt16.self)
            buf.storeBytes(of: UInt64.max.littleEndian, toByteOffset: 16, as: UInt64.self)
        }
        let written = req.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        guard written == req.count else {
            closeSocket()
            return nil
        }

        var seenRefs = Set<UInt64>()
        seenRefs.reserveCapacity(activeSources.count + 64)
        let completed = drainMessages(untilContext: queryCtx, maxWaitMs: 120, seenRefs: &seenRefs)
        if !completed && seenRefs.isEmpty && activeSources.isEmpty {
            return nil
        }

        // Bank any previously active source that disappeared between updates (closed without explicit SRC_REMOVED).
        if completed {
            for (ref, src) in activeSources where !seenRefs.contains(ref) {
                bankRetired(src)
                activeSources.removeValue(forKey: ref)
            }
        }

        // Prune retired totals for exited processes so state stays bounded.
        if !livePids.isEmpty {
            retiredTotals = retiredTotals.filter { livePids.contains($0.key) }
        }

        var byPid: [Int32: ProcessCounters] = [:]
        for (pid, banked) in retiredTotals {
            byPid[pid] = ProcessCounters(pid: pid, name: banked.name, rxBytes: banked.rx, txBytes: banked.tx, socketCount: 0)
        }
        for src in activeSources.values {
            if var existing = byPid[src.pid] {
                existing.rxBytes &+= src.rx
                existing.txBytes &+= src.tx
                existing.socketCount += 1
                if existing.name.isEmpty { existing.name = src.name }
                byPid[src.pid] = existing
            } else {
                byPid[src.pid] = ProcessCounters(pid: src.pid, name: src.name,
                                                 rxBytes: src.rx, txBytes: src.tx, socketCount: 1)
            }
        }
        return byPid
    }

    private func bankRetired(_ src: ActiveSource) {
        if var existing = retiredTotals[src.pid] {
            existing.rx &+= src.rx
            existing.tx &+= src.tx
            if existing.name.isEmpty { existing.name = src.name }
            retiredTotals[src.pid] = existing
        } else {
            retiredTotals[src.pid] = (src.name, src.rx, src.tx)
        }
    }

    @discardableResult
    private func drainMessages(untilContext target: UInt64?, maxWaitMs: Int32) -> Bool {
        var ignored = Set<UInt64>()
        return drainMessages(untilContext: target, maxWaitMs: maxWaitMs, seenRefs: &ignored)
    }

    @discardableResult
    private func drainMessages(untilContext target: UInt64?, maxWaitMs: Int32, seenRefs: inout Set<UInt64>) -> Bool {
        guard fd >= 0 else { return false }
        let deadlineNs = Proc.nowNs() &+ UInt64(max(0, maxWaitMs)) * 1_000_000
        var reachedTarget = false
        while true {
            let n = readBuffer.withUnsafeMutableBytes { buf in
                Darwin.read(fd, buf.baseAddress, buf.count)
            }
            if n > 0 {
                readBuffer.withUnsafeBytes { raw in
                    let slice = UnsafeRawBufferPointer(rebasing: raw[0..<n])
                    Self.walkMessages(slice) { ctx, type, chunk in
                        if type == Self.msgSrcUpdate, let update = Self.parseSourceUpdate(chunk) {
                            seenRefs.insert(update.srcRef)
                            activeSources[update.srcRef] = ActiveSource(
                                pid: update.pid, name: update.name, rx: update.rxBytes, tx: update.txBytes
                            )
                        } else if type == Self.msgSrcRemoved, chunk.count >= 24 {
                            let ref = chunk.loadUnaligned(fromByteOffset: 16, as: UInt64.self)
                            if let old = activeSources.removeValue(forKey: ref) {
                                bankRetired(old)
                            }
                        } else if let target, type == Self.msgSuccess, ctx == target {
                            reachedTarget = true
                        }
                    }
                }
                if reachedTarget { return true }
                continue
            }
            if n == 0 {
                closeSocket()
                return reachedTarget
            }
            let err = errno
            if err == EINTR { continue }
            guard err == EAGAIN || err == EWOULDBLOCK else {
                closeSocket()
                return reachedTarget
            }
            guard maxWaitMs > 0 else { return reachedTarget }
            let now = Proc.nowNs()
            guard now < deadlineNs else { return reachedTarget }
            let remainMs = Int32(min(25, max(1, Int64((deadlineNs - now) / 1_000_000))))
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pr = Darwin.poll(&pfd, 1, remainMs)
            if pr <= 0 {
                if target == nil { return reachedTarget }
                if pr < 0 && errno != EINTR { return reachedTarget }
                if pr == 0 && Proc.nowNs() >= deadlineNs { return reachedTarget }
            }
        }
    }

    // MARK: - Pure binary packet parsers (unit-testable)

    static func walkMessages(_ buffer: UnsafeRawBufferPointer,
                             body: (_ context: UInt64, _ type: UInt32, _ chunk: UnsafeRawBufferPointer) -> Void) {
        var offset = 0
        while offset + 16 <= buffer.count {
            let ctx = buffer.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
            let type = buffer.loadUnaligned(fromByteOffset: offset + 8, as: UInt32.self)
            let length = Int(buffer.loadUnaligned(fromByteOffset: offset + 12, as: UInt16.self))
            guard length >= 16, offset + length <= buffer.count else { break }
            let chunk = UnsafeRawBufferPointer(rebasing: buffer[offset..<(offset + length)])
            body(ctx, type, chunk)
            offset += length
        }
    }

    /// Decodes one `NSTAT_MSG_TYPE_SRC_UPDATE` message into PID, process name, and RX/TX byte counters.
    public static func parseSourceUpdate(_ chunk: UnsafeRawBufferPointer) -> SourceUpdate? {
        guard chunk.count >= 152 else { return nil }
        let type = chunk.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
        guard type == msgSrcUpdate else { return nil }
        let srcRef = chunk.loadUnaligned(fromByteOffset: 16, as: UInt64.self)
        let rxBytes = chunk.loadUnaligned(fromByteOffset: 40, as: UInt64.self)
        let txBytes = chunk.loadUnaligned(fromByteOffset: 56, as: UInt64.self)
        let provider = chunk.loadUnaligned(fromByteOffset: 144, as: UInt32.self)

        let pid: Int32
        let pnameOffset: Int
        switch provider {
        case providerTCPKernel, providerTCPUserland, providerQUICUserland:
            guard chunk.count >= 412 else { return nil }
            let rawPid = chunk.loadUnaligned(fromByteOffset: 268, as: Int32.self)
            let epid = chunk.loadUnaligned(fromByteOffset: 272, as: Int32.self)
            pid = epid > 0 ? epid : rawPid
            pnameOffset = 348
        case providerUDPKernel, providerUDPUserland:
            guard chunk.count >= 348 else { return nil }
            let p0 = chunk.loadUnaligned(fromByteOffset: 276, as: Int32.self)
            let p1 = chunk.loadUnaligned(fromByteOffset: 280, as: Int32.self)
            pid = p1 > 0 ? p1 : p0
            pnameOffset = 284
        default:
            return nil
        }
        guard pid > 0 else { return nil }
        let name = readCString(chunk, offset: pnameOffset, maxLength: 64)
        return SourceUpdate(srcRef: srcRef, provider: provider, pid: pid,
                            name: name.isEmpty ? "pid \(pid)" : name,
                            rxBytes: rxBytes, txBytes: txBytes)
    }

    private static func readCString(_ buffer: UnsafeRawBufferPointer, offset: Int, maxLength: Int) -> String {
        guard offset >= 0, offset < buffer.count else { return "" }
        let end = min(buffer.count, offset + maxLength)
        var len = 0
        while offset + len < end, buffer[offset + len] != 0 { len += 1 }
        guard len > 0 else { return "" }
        return String(decoding: UnsafeRawBufferPointer(rebasing: buffer[offset..<(offset + len)]), as: UTF8.self)
    }

    // MARK: - Native Darwin libproc socket fallback

    /// Counts open IPv4/IPv6 sockets per PID via `proc_pidinfo(PROC_PIDLISTFDS)` + `proc_pidfdinfo(PROC_PIDFDSOCKETINFO)`.
    public static func socketCounts(pids: [Int32]) -> [Int32: Int] {
        let stride = MemoryLayout<proc_fdinfo>.stride
        var out: [Int32: Int] = [:]
        for pid in pids where pid > 0 {
            let estimate = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard estimate > 0 else { continue }
            var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(estimate) / stride + 16)
            let bytes = fds.withUnsafeMutableBytes {
                proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count))
            }
            guard bytes > 0 else { continue }
            var count = 0
            for fd in fds.prefix(Int(bytes) / stride) where fd.proc_fdtype == PROX_FDTYPE_SOCKET {
                var info = socket_fdinfo()
                let size = Int32(MemoryLayout<socket_fdinfo>.size)
                if proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                   info.psi.soi_family == AF_INET || info.psi.soi_family == AF_INET6 {
                    count += 1
                }
            }
            if count > 0 { out[pid] = count }
        }
        return out
    }
}
