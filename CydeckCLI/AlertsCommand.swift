import Foundation
import CydeckCore

/// `--hook` never fails a session start: it prints one line, or nothing when no review is open or the check is unavailable.
func alerts(_ raw: [String]) throws {
    let args = try Arguments(raw[...], valueOptions: ["hook"])
    guard args.flags.isSubset(of: ["json"]) else { throw CLIError("usage: cydeck alerts [--json] | --hook claude-code|codex|antigravity") }
    let report = AlertReport.read()
    if let name = args.options["hook"] {
        guard let agent = AlertReport.HookAgent(rawValue: name) else { throw CLIError("--hook takes claude-code, codex or antigravity") }
        if let line = report.hookOutput(for: agent) { print(line) }
    } else if args.flags.contains("json") {
        try printJSON(report)
    } else {
        print(report.text())
    }
}
