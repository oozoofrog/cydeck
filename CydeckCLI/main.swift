import Foundation
import CydeckCore

let usage = """
cydeck — lets AI agents (and you) read this Mac's stats

USAGE
  cydeck find (--pid N [--start-token T] | --name NAME | --path PATH | --port N [--probe-free])
              [--match exact|glob] [--args-contain TEXT] [--limit N] [--include-baseline] [--json]
  cydeck diagnose [--purpose slowdown|heavy_work] [--json]
  cydeck env [--no-toolchain] [--json]
  cydeck wait CONDITION [--pid N] [--start-token T] [--name NAME | --path PATH] [--match exact|glob]
              [--args-contain TEXT] [--port N] [--new-instances-only] [--volume-path PATH] [--above-gib N]
              [--below P] [--metric M] [--threshold N] [--timeout S] [--json]
              cpu_idle | process_exit | process_started | memory_pressure_normal | disk_free_above | port_listening | load_alert
  cydeck preflight [--agent claude-code|codex] [--json]
  cydeck stats [--json]                          CPU, memory, disk, network, battery
  cydeck top [--sort cpu|memory|gpu|disk|network|power] [--limit N] [--json]
  cydeck history [--minutes N] [--json]          trend recorded by the Cydeck app (1–60 min)
  cydeck tree [--sort cpu|mem|disk]               process tree and subtree totals
  cydeck sims [--json]                           CPU and memory per booted simulator device
  cydeck storage [--json]                        volume free space, developer folder sizes, drain rate
  cydeck orphans [--json]                        live processes left by ended agent sessions (read-only)
  cydeck alerts [--json]                         open resource reviews of the menu app (read-only)
  cydeck alerts --hook AGENT                     one line for the SessionStart hook of claude-code, codex or antigravity;
                                                  silent when there is nothing to report
  cydeck load-alerts [get|set|remove|events] [--metric cpu|memory|disk|gpu|network|power]
                     [--threshold N] [--disabled] [--since ID] [--limit N] [--json]
                                                 configure 6-axis load alert rules or read fired events
  cydeck devices [--json]                        connected external hardware grouped into six implant slots
  cydeck agents [--json] [--calls N] [--no-attribute]  connected agents and their recent calls
  cydeck mcp [--name NAME]                       run the MCP server on stdio
  cydeck status [AGENT|all] [--json]             is the MCP server registered with each agent
  cydeck install AGENT|all [--replace ENTRY]     register this binary's MCP server with an agent
                                                  (--replace ENTRY overwrites another server named cydeck, only
                                                  if it is still the entry with that fingerprint; see status;
                                                  'cydeck install --help' says what is changed)
  cydeck install claude-code --hooks             opt-in: install PreToolUse + SessionStart hooks in Claude Code's settings.json
                                                  (in $CLAUDE_CONFIG_DIR when it is set, else in ~/.claude)
  cydeck uninstall AGENT|all                     remove the registration
  cydeck uninstall claude-code --hooks           remove only Cydeck's hooks from the same settings.json
  cydeck track (--pid N [--start-token T] | --name NAME | --path PATH) [--match exact|glob]
                [--args-contain TEXT] [--children] [--duration S] [--interval S] [--spike-cpu P] [--sample-on-spike]
                [--jsonl FILE]                    track processes in the foreground, print the summary
  cydeck baselines clear                         delete recorded job durations and replace their signature key
  cydeck setup [AGENT]                           print manual MCP registration and hook snippets

AGENT is one of: claude-code, codex, antigravity, claude-desktop, cursor.

Data (including backups of agent configs taken before a change) lives in $CYDECK_HOME
or ~/Library/Application Support/Cydeck.
"""

struct Arguments {
    var options: [String: String] = [:]
    var flags: Set<String> = []

    init(_ raw: ArraySlice<String>, valueOptions: Set<String>) throws {
        var it = raw.makeIterator()
        while let arg = it.next() {
            guard arg.hasPrefix("--") else { throw CLIError("unexpected argument '\(arg)'") }
            let key = String(arg.dropFirst(2))
            if let eq = key.firstIndex(of: "=") {
                guard valueOptions.contains(String(key[..<eq])) else { throw CLIError("unknown option --\(key[..<eq])") }
                options[String(key[..<eq])] = String(key[key.index(after: eq)...])
            } else if valueOptions.contains(key) {
                guard let value = it.next() else { throw CLIError("--\(key) needs a value") }
                options[key] = value
            } else {
                flags.insert(key)
            }
        }
    }

    func int(_ key: String, default value: Int, in range: ClosedRange<Int>) throws -> Int {
        guard let raw = options[key] else { return value }
        guard let n = Int(raw), range.contains(n) else {
            throw CLIError("--\(key) must be a number from \(range.lowerBound) to \(range.upperBound)")
        }
        return n
    }
}

struct CLIError: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}


let encoder: JSONEncoder = {
    let e = JSONEncoder()
    e.dateEncodingStrategy = .iso8601
    e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return e
}()

func printJSON<T: Encodable>(_ value: T) throws {
    print(String(decoding: try encoder.encode(value), as: UTF8.self))
}

func executablePath() -> String {
    let arg0 = CommandLine.arguments[0]
    if arg0.contains("/") {
        return URL(fileURLWithPath: arg0).standardizedFileURL.resolvingSymlinksInPath().path
    }
    return Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? arg0
}

func run() async throws {
    let all = CommandLine.arguments
    guard all.count > 1 else { print(usage); return }
    let command = all[1]
    if ["find", "diagnose", "env", "wait"].contains(command) {
        try await diagnosticCommand(command, raw: Array(all.dropFirst(2)))
        return
    }
    if command == "device-battery" {
        // Not in the usage: `DeviceBatteryReader` runs it, and ends it when the device takes too long.
        guard all.count == 3, let location = UInt32(all[2]) else { throw CLIError("usage: cydeck device-battery LOCATION") }
        print(String(decoding: try JSONEncoder().encode(DeviceBatteryReader.measure(location)), as: UTF8.self))
        return
    }
    if command == "preflight" {
        try preflight(Array(all.dropFirst(2)))
        return
    }
    if command == "alerts" {
        try alerts(Array(all.dropFirst(2)))
        return
    }
    if command == "load-alerts" {
        try loadAlertsCLI(Array(all.dropFirst(2)))
        return
    }
    if command == "baselines" {
        guard all.dropFirst(2) == ["clear"] else { throw CLIError("usage: cydeck baselines clear") }
        try await DurationStore.clear(home: CydeckPaths.home)
        print("Deleted recorded job durations and replaced the signature key.")
        return
    }
    if ["install", "uninstall", "status"].contains(command) {
        try await registration(command, Array(all.dropFirst(2)))
        return
    }
    if command == "setup" {
        try setupCommand(Array(all.dropFirst(2)))
        return
    }
    let args = try Arguments(all.dropFirst(2), valueOptions: ["sort", "calls", "limit", "minutes", "name", "pid", "start-token", "path",
                                                              "match", "duration", "interval", "spike-cpu", "jsonl", "args-contain"])

    switch command {
    case "stats":
        let sampler = SystemSampler()
        var snapshot = await sampler.measure(interval: 0.5, includeProcesses: true)
        snapshot.topProcesses = sampler.topProcesses(sortedBy: .cpu, limit: 5, from: snapshot.topProcesses ?? [])
        if args.flags.contains("json") { try printJSON(snapshot) } else { print(snapshot.summary) }

    case "top":
        guard let sort = ProcessSort(rawValue: args.options["sort"] ?? "cpu") else {
            throw CLIError("--sort must be cpu, memory, gpu, disk, network or power")
        }
        let limit = try args.int("limit", default: 10, in: 1...200)
        let sampler = SystemSampler()
        let snapshot = await sampler.measure(interval: 1.0, includeProcesses: true,
                                             includeGPU: sort == .gpu, includeNetwork: sort == .network)
        let top = sampler.topProcesses(sortedBy: sort, limit: limit, from: snapshot.topProcesses ?? [])
        if args.flags.contains("json") { try printJSON(top) } else { print(ProcessTable.text(top, sort: sort)) }

    case "history":
        let minutes = try args.int("minutes", default: 10, in: 1...60)
        let store = HistoryStore()
        let summary = HistorySummary.make(from: store.points(since: Date().addingTimeInterval(-Double(minutes) * 60)),
                                          maxPoints: args.flags.contains("json") ? 10 : 60)
        if args.flags.contains("json") {
            try printJSON(HistoryResult(minutes: minutes, recording: store.isRecording(), summary: summary))
        } else if let summary {
            print(summary.text)
            if !store.isRecording() { print("The Cydeck app is not recording now.") }
        } else {
            print("No history for the last \(minutes) minutes. Start the Cydeck app to record it: open -b \(CydeckPaths.appBundleIdentifier)")
        }

    case "tree":
        guard args.flags.isEmpty, Set(args.options.keys).isSubset(of: ["sort"]),
              let metric = OriginMetric.treeSort(args.options["sort"] ?? "cpu") else {
            throw CLIError("usage: cydeck tree [--sort cpu|mem|disk]")
        }
        print(await ProcessTree.measure(store: ActivityStore()).text(sort: metric))

    case "sims":
        guard args.options.isEmpty, args.flags.isSubset(of: ["json"]) else { throw CLIError("usage: cydeck sims [--json]") }
        let report = await SimulatorUsage.measure(store: ActivityStore())
        if args.flags.contains("json") { try printJSON(report) } else { print(report.text()) }

    case "storage":
        guard args.options.isEmpty, args.flags.isSubset(of: ["json"]) else { throw CLIError("usage: cydeck storage [--json]") }
        let report = await DeveloperStorage.collect()
        if args.flags.contains("json") { try printJSON(report) } else { print(report.text()) }

    case "orphans":
        guard args.options.isEmpty, args.flags.isSubset(of: ["json"]) else { throw CLIError("usage: cydeck orphans [--json]") }
        let report = OrphanReport.collect()
        if args.flags.contains("json") { try printJSON(report) } else { print(report.text()) }

    case "devices":
        guard args.options.isEmpty, args.flags.isSubset(of: ["json"]) else { throw CLIError("usage: cydeck devices [--json]") }
        let report = await ExternalDeviceProbe.collect()
        if args.flags.contains("json") { try printJSON(report) } else { print(report.text()) }

    case "agents":
        let activity = ActivityStore()
        let count = try args.int("calls", default: 5, in: 0...20)
        var report = await AgentSessions.collect(store: activity, calls: count, attribute: !args.flags.contains("no-attribute"))
        if args.flags.contains("json") {
            let compact = JSONEncoder()
            compact.dateEncodingStrategy = .iso8601
            compact.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            try report.fit { try compact.encode($0).count <= MCPServer.maxResponseBytes }
            try printJSON(report)
            return
        }
        let agents = report.sessions
        print(agents.isEmpty ? "No agents connected." : "Connected:")
        for a in agents { print("  \(a.name)\tpid \(a.serverPid)\t\(a.client ?? "")") }
        let calls = activity.recentCalls(limit: count)
        if !calls.isEmpty {
            let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
            print("Recent calls:")
            for c in calls { print("  \(f.string(from: c.date))  \(c.agent)  \(c.tool)\(c.detail.map { " (\($0))" } ?? "")") }
        }

        for row in report.busy ?? [] {
            print("  \(row.name) pid \(row.pid): " + (row.agentPid.map { "agent pid \($0)" } ?? "unattributed"))
        }

    case "mcp":
        // Who this launch is (peer id, boot, Start Token, build, executable, CYDECK_MANAGED), read before anything else.
        let launch = LaunchIdentity.capture()
        // A client that no longer reads stdout ends the session as a closed stdin does. The process then ends too,
        // because stdin can stay open.
        let server = MCPServer(history: HistoryStore(), activity: ActivityStore(), tracks: TrackManager(),
                               name: args.options["name"] ?? ProcessInfo.processInfo.environment["CYDECK_AGENT_NAME"],
                               launch: launch, outputFailed: { exit(0) })
        // A client that kills the server (instead of closing stdin) still gets tracks saved and the
        // presence record removed.
        let signals = KernelEvents.signals([SIGTERM, SIGINT, SIGHUP]) { _ in
            Task { await server.shutdown(); exit(0) }
        }
        signal(SIGPIPE, SIG_IGN)
        await server.run()
        withExtendedLifetime(signals) {}

    case "track":
        try await track(args)

    case "help", "--help", "-h":
        print(usage)

    case "version", "--version":
        print(CydeckVersion.current)

    default:
        throw CLIError("unknown command '\(command)'. Run 'cydeck help'.")
    }
}

do {
    try await run()
} catch {
    FileHandle.standardError.write(Data("cydeck: \(error)\n".utf8))
    let hook = CommandLine.arguments.dropFirst(2).contains { $0 == "--agent" || $0.hasPrefix("--agent=") }
    exit(CommandLine.arguments.dropFirst().first == "preflight" && hook ? 0 : 1)
}

// MARK: - Setup & Registration

func setupCommand(_ rest: [String]) throws {
    let filter: AgentTarget?
    if rest.isEmpty {
        filter = nil
    } else if rest.count == 1, let target = AgentTarget(rawValue: rest[0]) {
        filter = target
    } else {
        let all = AgentTarget.allCases.map(\.rawValue).joined(separator: ", ")
        throw CLIError("usage: cydeck setup [\(all)]")
    }
    let path = executablePath()
    let quoted = ClaudeHookRegistrar.shellQuote(path)
    let registrar = ClaudeHookRegistrar(binaryPath: path)
    let hooks = ["hooks": ["PreToolUse": [registrar.preflightGroup], "SessionStart": [registrar.sessionStartGroup]]]
    let settings = (ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] ?? "").isEmpty ? "~/.claude/settings.json" : registrar.environment.claudeSettingsURL().path
    let snippet = try JSONSerialization.data(withJSONObject: hooks, options: [.sortedKeys, .withoutEscapingSlashes])
    var sections: [String] = []
    if filter == nil || filter == .claudeCode {
        sections.append("""
        Claude Code:
          claude mcp add --scope user cydeck -e CYDECK_MANAGED=1 -- \(quoted) mcp

        Claude Code hooks (\(settings) — PreToolUse preflight + SessionStart resource/load alerts):
          \(String(decoding: snippet, as: UTF8.self))
        """)
    }
    if filter == nil || filter == .codex {
        sections.append("""
        Codex:
          codex mcp add cydeck --env CYDECK_MANAGED=1 -- \(quoted) mcp
          # Optional SessionStart hook command: \(quoted) alerts --hook codex
        """)
    }
    if filter == nil || filter == .antigravity || filter == .claudeDesktop || filter == .cursor {
        let label: String = switch filter {
        case .claudeDesktop: "Claude Desktop (~/Library/Application Support/Claude/claude_desktop_config.json)"
        case .cursor: "Cursor (~/.cursor/mcp.json)"
        case .antigravity: "Antigravity (~/.gemini/config/mcp_config.json)"
        default: "Antigravity (~/.gemini/config/mcp_config.json) and other JSON MCP clients"
        }
        let jsonPath = String(decoding: try JSONSerialization.data(withJSONObject: path, options: [.fragmentsAllowed, .withoutEscapingSlashes]), as: UTF8.self)
        var block = """
        \(label):
          { "mcpServers": { "cydeck": { "command": \(jsonPath), "args": ["mcp"], "env": { "CYDECK_MANAGED": "1" } } } }
        """
        if filter == nil || filter == .antigravity {
            block += "\n  # Optional Antigravity SessionStart hook command (injectSteps JSON): \(quoted) alerts --hook antigravity"
        }
        sections.append(block)
    }
    sections.append("""
    Notes:
      - CYDECK_MANAGED=1 marks the entry as Cydeck's own, so 'cydeck install' can update it later.
      - SessionStart resource reviews require Resource Alerts enabled in Cydeck Settings > Alerts.
    """)
    print(sections.joined(separator: "\n\n"))
}

func registration(_ command: String, _ rest: [String]) async throws {
    var json = false
    var hooks = false
    var replacing: String?
    var names: [String] = []
    if rest.contains(where: { $0 == "--help" || $0 == "-h" }) { print(registrationHelp()); return }
    var it = rest.makeIterator()
    while let a = it.next() {
        if a == "--json" { json = true }
        else if a == "--hooks" { hooks = true }
        else if command == "install", a == "--replace" || a.hasPrefix("--replace=") {
            let value = a == "--replace" ? it.next() : String(a.dropFirst("--replace=".count))
            guard let value, !value.isEmpty, !value.hasPrefix("-") else {
                throw CLIError("--replace needs the fingerprint of the entry to overwrite (shown by 'cydeck status' as entry …)")
            }
            replacing = value
        }
        else if a.hasPrefix("-") { throw CLIError("unknown option '\(a)'") }
        else { names.append(a) }
    }
    guard names.count <= 1 else { throw CLIError("give one agent or 'all'") }
    let all = AgentTarget.allCases.map(\.rawValue).joined(separator: ", ")
    let targets: [AgentTarget]
    if let name = names.first, name != "all" {
        guard let t = AgentTarget(rawValue: name) else { throw CLIError("unknown agent '\(name)'; use one of: \(all), or all") }
        targets = [t]
    } else if names.isEmpty && command != "status" {
        throw CLIError("\(command) needs an agent (\(all)) or 'all'")
    } else {
        targets = AgentTarget.allCases
    }
    if replacing != nil, targets.count != 1 { throw CLIError("--replace applies to one agent, not 'all'") }
    if hooks {
        // SDD 0007 PRE-039: opt-in hook registration is supported only for claude-code.
        guard targets == [.claudeCode] else {
            let named = names.first ?? "all"
            throw CLIError("--hooks is only supported for claude-code (got '\(named)'); run 'cydeck setup' for manual snippets")
        }
        let hookRegistrar = ClaudeHookRegistrar(binaryPath: executablePath())
        if command == "status" {
            let st = hookRegistrar.status(for: .claudeCode)
            if json {
                try printJSON([StatusRow(agent: "claude-code-hooks", state: st.state.code, detail: st.state.detail,
                                         config: st.location, cli: nil, entry: st.entryFingerprint)])
            } else {
                let detail = st.state.detail.map { " (\($0))" } ?? ""
                let entry = (st.state.code == "name_conflict" ? st.entryFingerprint.map { " entry \($0)" } : nil) ?? ""
                print("\("claude-code-hooks".padding(toLength: 15, withPad: " ", startingAt: 0)) \(st.state.code)\(detail)\(entry)")
                if let loc = st.location { print("settings: \(loc)") }
            }
            return
        }
        let o = command == "install" ? await hookRegistrar.install(for: .claudeCode, replacing: replacing) : await hookRegistrar.uninstall(for: .claudeCode)
        let row = StatusRow(agent: "claude-code-hooks", state: o.ok ? o.action : "failed",
                            detail: o.ok ? nil : o.message, config: o.status.location, cli: nil,
                            backup: o.backup, entry: o.ok ? nil : o.status.entryFingerprint)
        if json {
            try printJSON([row])
        } else {
            print("claude-code-hooks \(o.ok ? o.action : "failed"): \(o.message)")
            if command == "install", o.ok, ["registered", "updated", "replaced"].contains(o.action) {
                print("  - Start a new Claude Code session to activate the hooks.")
                print("  - SessionStart resource reviews also require Resource Alerts enabled in Cydeck Settings > Alerts.")
            }
        }
        if !o.ok { exit(1) }
        return
    }
    let registrar = AgentRegistrar(binaryPath: executablePath())

    if command == "status" {
        var rows: [RegistrationStatus] = []
        for t in targets { rows.append(await registrar.status(t)) }
        if json {
            try printJSON(rows.map { StatusRow(agent: $0.target.rawValue, state: $0.state.code, detail: $0.state.detail,
                                               config: $0.location, cli: $0.cliPath, entry: $0.entryFingerprint) })
        } else {
            for r in rows {
                let detail = r.state.detail.map { " (\($0))" } ?? ""
                var entry = ""
                if case .nameConflict = r.state, let fp = r.entryFingerprint { entry = " entry \(fp)" }
                let cli = r.cliPath.map { " via \($0)" } ?? ""
                print("\(r.target.rawValue.padding(toLength: 15, withPad: " ", startingAt: 0)) \(r.state.code)\(detail)\(entry)\(cli)")
            }
            print("binary: \(registrar.binaryPath)")
            let menu = MenuInstance.status()
            let appLine: String = switch menu.state {
            case .verified:
                "running (pid \(menu.instance?.pid ?? 0))"
            case .ambiguous:
                "unknown (the records of the app disagree)"
            case .stopped:
                "not running"
            case .unknown:
                "unknown"
            }
            let alertReport = AlertReport.read()
            let alertsLine: String = if alertReport.state == "ok" {
                "on"
            } else if let reason = alertReport.reason {
                reason.rawValue
            } else {
                alertReport.state
            }
            let rulesLine = (try? LoadAlertStore().readRules()).map { "\($0.count(where: \.enabled)) enabled" } ?? "unreadable"
            let hookState = ClaudeHookRegistrar(binaryPath: registrar.binaryPath).status(for: .claudeCode).state.code
            print("app: \(appLine) · resource-alerts: \(alertsLine) · load-rules: \(rulesLine) · claude-hooks: \(hookState)")
        }
        return
    }

    var failed = false
    var results: [StatusRow] = []
    var installedTargets: [AgentTarget] = []
    for t in targets {
        let o = command == "install" ? await registrar.install(t, replacing: replacing) : await registrar.uninstall(t)
        // `all` skips agents that aren't installed on this Mac instead of failing on them.
        if targets.count > 1, o.status.state == .agentNotFound, !o.ok {
            results.append(StatusRow(agent: t.rawValue, state: "skipped", detail: "agent not found", config: o.status.location, cli: nil))
            if !json { print("\(t.rawValue.padding(toLength: 15, withPad: " ", startingAt: 0)) skipped (not found on this Mac)") }
            continue
        }
        if !o.ok { failed = true }
        if command == "install", o.ok, ["registered", "updated", "replaced"].contains(o.action) {
            installedTargets.append(t)
        }
        results.append(StatusRow(agent: t.rawValue, state: o.ok ? o.action : "failed", detail: o.ok ? nil : o.message,
                                 config: o.status.location, cli: o.status.cliPath, backup: o.backup,
                                 entry: o.ok ? nil : o.status.entryFingerprint))
        if !json { print("\(t.rawValue.padding(toLength: 15, withPad: " ", startingAt: 0)) \(o.ok ? o.action : "failed"): \(o.message)") }
    }
    if !json, command == "install", !installedTargets.isEmpty {
        let restartHint = installedTargets.contains(.claudeDesktop)
            ? "Restart Claude Desktop (and start a new session in CLI agents) to load Cydeck."
            : "Start a new agent session to load Cydeck."
        print("")
        print("Next steps:")
        print("  - \(restartHint)")
        let menu = MenuInstance.status()
        if menu.state != .verified && menu.state != .ambiguous {
            print("  - Launch Cydeck.app (open -a Cydeck) to record history for heavy_work and Resource Alerts.")
        }
        if installedTargets.contains(.claudeCode) {
            print("  - Optional: run 'cydeck install claude-code --hooks' (or 'cydeck setup') for PreToolUse/SessionStart hooks, and enable Resource Alerts in Cydeck Settings > Alerts.")
        } else {
            print("  - Optional: run 'cydeck setup' for hooks, and enable Resource Alerts in Cydeck Settings > Alerts.")
        }
    }
    if json { try printJSON(results) }
    if failed { exit(1) }
}

/// A function: top-level code above runs before a stored global declared here would be initialized.
func registrationHelp() -> String {
    """
cydeck status|install|uninstall AGENT|all — register this binary's MCP server with an agent

  cydeck status [AGENT|all] [--json]
  cydeck install AGENT|all [--replace ENTRY] [--json]
  cydeck install claude-code --hooks [--replace ENTRY] [--json]
  cydeck uninstall AGENT|all [--json]
  cydeck uninstall claude-code --hooks [--json]

AGENT is one of: claude-code, codex, antigravity, claude-desktop, cursor.

What Cydeck changes without --hooks: only the "cydeck" entry of the agent's config. Antigravity, Claude Desktop and
Cursor JSON is edited as text, so every byte outside that entry stays as it was; Claude Code and Codex are
changed through their own CLI (claude/codex mcp add|remove).
With --hooks: only Cydeck's own two groups in hooks.PreToolUse and hooks.SessionStart of Claude Code's settings.json,
edited as text. The MCP entry stays as it is. A group that you changed (command patterns, timeout, matcher or other
keys) counts as yours: install needs --replace for it, and uninstall leaves it.
Before a change, a byte-exact copy of the config is saved in $CYDECK_HOME/backups/<agent>/ (claude-code-hooks/ for --hooks; default
~/Library/Application Support/Cydeck); the newest 5 that Cydeck made are kept.

An entry is Cydeck's own only if it runs this binary (or an Cydeck.app bundle's, or carries
CYDECK_MANAGED=1) with args ["mcp"] and nothing else. Any other "cydeck" entry is left alone unless
you name it: 'cydeck status' shows "entry <fingerprint>" (SHA-256 of the entry's exact text), and
--replace <fingerprint> overwrites it only while it is still exactly that entry. Configs Cydeck can't
judge unambiguously (duplicate keys, comments in a format without them, a file the agent can't parse)
are reported as check_failed and not changed.

Relative CLAUDE_CONFIG_DIR, CODEX_HOME and CYDECK_HOME are resolved against the
current directory, and the agent CLIs get that same absolute path.

Not controlled by Cydeck (the agents' own CLIs do this to their own files when Cydeck runs them):
  - Claude Code adds its own keys to .claude.json and keeps backups/.claude.json.backup.* next to it.
  - Codex creates $CODEX_HOME/tmp/arg0-* (even for a read like 'codex mcp get').
Also not handled: another program rewriting the same config in the few milliseconds between Cydeck's
last check and its write, and wrappers that change the config right before the agent CLI runs.
"""
}

struct StatusRow: Encodable {
    var agent: String
    var state: String
    var detail: String?
    var config: String?
    var cli: String?
    var backup: String?
    /// Fingerprint of the existing cydeck entry (what --replace must name).
    var entry: String?
}

// MARK: - Track

func track(_ args: Arguments) async throws {
    var pid: Int?
    if let raw = args.options["pid"] {
        guard let p = Int(raw) else { throw CLIError("--pid must be a number") }
        pid = p
    }
    let selector = try ProcessSelector.parse(pid: pid, startToken: args.options["start-token"], name: args.options["name"],
                                             path: args.options["path"], match: args.options["match"],
                                             argsContain: args.options["args-contain"])
    func double(_ key: String, _ value: Double) throws -> Double {
        guard let raw = args.options[key] else { return value }
        guard let d = Double(raw) else { throw CLIError("--\(key) must be a number") }
        return d
    }
    let options = try TrackOptions(
        selector: selector, includeChildren: args.flags.contains("children"),
        durationSeconds: try args.int("duration", default: 300, in: TrackOptions.durationRange),
        intervalSeconds: try double("interval", 2), spikeCpuPercent: try double("spike-cpu", 150),
        sampleOnSpike: args.flags.contains("sample-on-spike"))
    let unknown = args.flags.subtracting(["children", "sample-on-spike"])
    if let f = unknown.first { throw CLIError("unknown option --\(f)") }

    var jsonl: FileHandle?
    if let path = args.options["jsonl"] {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CLIError("can't create \(url.path)")
            }
        }
        jsonl = try FileHandle(forWritingTo: url)
        jsonl?.seekToEndOfFile()
    }
    let rowEncoder = JSONEncoder()
    rowEncoder.dateEncodingStrategy = .iso8601
    rowEncoder.outputFormatting = [.sortedKeys]

    let manager = TrackManager()
    let (ended, end) = AsyncStream<TrackReport>.makeStream()
    let report = try await manager.start(options, onTick: { [jsonl] row in
        if let jsonl, var data = try? rowEncoder.encode(row) {
            data.append(UInt8(ascii: "\n"))
            jsonl.write(data)
        }
    }, onFinish: { r in
        end.yield(r)
        end.finish()
    })
    FileHandle.standardError.write(Data("cydeck: tracking as \(report.trackId) for up to \(options.durationSeconds) s (Ctrl-C stops)\n".utf8))

    let signals = KernelEvents.signals([SIGINT, SIGTERM]) { _ in
        Task { _ = try? await manager.stop(report.trackId) }
    }
    var final: TrackReport?
    for await r in ended { final = r }
    // Reap `sample` captures (they are cancelled with the track) before exiting, then print the summary
    // as saved after they finished.
    if let saved = await manager.finalReport(report.trackId) { final = saved }
    withExtendedLifetime(signals) {}
    // A stalled writer may outlive the bounded drain. Its last FileHandle reference closes the file.
    if let final { try printJSON(final) }
}

// MARK: - Load alerts

func loadAlertsCLI(_ rest: [String]) throws {
    var input = rest[...]
    let action: String
    if let first = input.first, !first.hasPrefix("-") {
        action = first
        input = input.dropFirst()
    } else {
        action = "get"
    }
    guard ["get", "set", "remove", "events"].contains(action) else {
        throw CLIError("usage: cydeck load-alerts [get|set|remove|events] [--metric M] [--threshold N] [--disabled] [--since ID] [--limit N] [--json]")
    }
    let args = try Arguments(input, valueOptions: ["metric", "threshold", "since", "limit"])
    let allowedFlags: Set<String> = ["json", "disabled"]
    if let unknown = args.flags.subtracting(allowedFlags).sorted().first {
        throw CLIError("unknown option --\(unknown)")
    }
    let metric: LoadAlertMetric?
    if let raw = args.options["metric"] {
        guard let m = LoadAlertMetric(rawValue: raw) else {
            throw CLIError("--metric must be cpu, memory, disk, gpu, network or power")
        }
        metric = m
    } else {
        metric = nil
    }
    let store = LoadAlertStore()
    let json = args.flags.contains("json")
    var events: [LoadAlertEvent]?
    var cursor: String?
    var resumed: String?
    let rules: [LoadAlertRule]

    switch action {
    case "get":
        rules = try store.readRules()
        let recent = store.readEvents(metric: metric, limit: 5)
        if !recent.isEmpty { events = recent; cursor = recent.last?.id }
    case "set":
        guard let metric else { throw CLIError("set requires --metric (cpu|memory|disk|gpu|network|power)") }
        let threshold: Double?
        if let raw = args.options["threshold"] {
            guard let v = Double(raw), metric.range.contains(v) else {
                throw CLIError("--threshold for \(metric.rawValue) must be from \(Int(metric.range.lowerBound)) to \(Int(metric.range.upperBound)) \(metric.unit)")
            }
            threshold = v
        } else {
            threshold = nil
        }
        rules = try store.upsertRule(metric: metric, threshold: threshold, enabled: !args.flags.contains("disabled"), updatedBy: "cli")
    case "remove":
        // "Remove what is disabled" is not what remove does.
        if let other = args.flags.subtracting(["json"]).union(Set(args.options.keys).subtracting(["metric"])).sorted().first {
            throw CLIError("remove takes only --metric and --json, not --\(other)")
        }
        rules = try store.removeRule(metric: metric)
    case "events":
        rules = store.loadRules()
        let limit = try args.int("limit", default: 10, in: 1...50)
        let read = store.readEvents(since: args.options["since"], metric: metric, limit: limit)
        events = read
        cursor = read.last?.id ?? args.options["since"]
        resumed = args.options["since"]
    default:
        throw CLIError("unknown action '\(action)'")
    }

    let report = LoadAlertReport(action: action, rules: rules, subscribed: false, events: events, cursor: cursor, since: resumed)
    if json {
        try printJSON(report)
        return
    }
    print(report.summaryLine)
    for r in rules {
        print("  \(r.metric.rawValue.padding(toLength: 8, withPad: " ", startingAt: 0)) \(r.enabled ? "on " : "off")  >= \(String(format: "%.1f", r.threshold)) \(r.unit)")
    }
    for e in events ?? [] {
        print("  [\(e.id)] \(e.summaryLine)")
    }
}
