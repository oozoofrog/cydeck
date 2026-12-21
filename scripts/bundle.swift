#!/usr/bin/env swift
import Darwin
import Foundation

struct InstallError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

let files = FileManager.default
let project = URL(fileURLWithPath: #filePath).standardizedFileURL
    .deletingLastPathComponent().deletingLastPathComponent()

@discardableResult
func run(_ tool: String, _ arguments: [String], capture: Bool = false) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.currentDirectoryURL = project
    let pipe = capture ? Pipe() : nil
    if let pipe { process.standardOutput = pipe }
    try process.run()
    let output = pipe?.fileHandleForReading.readDataToEndOfFile() ?? Data()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw InstallError("\(tool) \(arguments.joined(separator: " ")) exited with status \(process.terminationStatus).")
    }
    return String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

func temporaryDirectory(in parent: URL, prefix: String) throws -> URL {
    var template = Array(parent.appendingPathComponent(prefix + ".XXXXXX").path.utf8CString)
    guard mkdtemp(&template) != nil else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    return URL(fileURLWithPath: String(cString: template), isDirectory: true)
}

func buildAndInstall(in destination: URL) throws {
    var isDirectory: ObjCBool = false
    guard files.fileExists(atPath: destination.path, isDirectory: &isDirectory),
          isDirectory.boolValue, files.isWritableFile(atPath: destination.path) else {
        throw InstallError("Install directory must exist and be writable: \(destination.path)")
    }
    let volume = URL(fileURLWithPath: "/Volumes/InternalFast")
    let eyebuild = (ProcessInfo.processInfo.environment["PATH"] ?? "").components(separatedBy: ":")
        .map { URL(fileURLWithPath: $0).appendingPathComponent("eyebuild").path }
        .first(where: files.isExecutableFile(atPath:))
    let usesVolume = project.path.hasPrefix(volume.path + "/") || files.fileExists(atPath: volume.path)
    var scratchParent = files.temporaryDirectory
    if usesVolume {
        guard try volume.resourceValues(forKeys: [.volumeURLKey]).volume?.standardizedFileURL.path == volume.path else {
            throw InstallError("\(volume.path) must be mounted before building Cydeck.")
        }
        let buildRoot = volume.appendingPathComponent("build", isDirectory: true)
        let temporaryRoot = volume.appendingPathComponent("tmp", isDirectory: true)
        for root in [buildRoot, temporaryRoot] {
            guard try root.resolvingSymlinksInPath().resourceValues(forKeys: [.volumeURLKey]).volume?.path == volume.path,
                  files.isWritableFile(atPath: root.path) else {
                throw InstallError("Expected a writable directory on \(volume.path): \(root.path)")
            }
        }
        scratchParent = buildRoot.appendingPathComponent("cydeck", isDirectory: true)
        try files.createDirectory(at: scratchParent, withIntermediateDirectories: true)
        setenv("EYEBUILD_ROOT", buildRoot.path, 1)
        setenv("TMPDIR", temporaryRoot.path, 1)
    }

    let scratch = try temporaryDirectory(in: scratchParent, prefix: "install")
    defer { try? files.removeItem(at: scratch) }
    let buildTool = eyebuild ?? "/usr/bin/xcodebuild"
    let prefix = eyebuild == nil ? [] : ["lock", "cydeck-install", "--", "xcodebuild"]
    try run(buildTool, prefix + [
        "build",
        "-project", "Cydeck.xcodeproj",
        "-scheme", "Cydeck",
        "-configuration", "Release",
        "-destination", "platform=macOS",
        "-derivedDataPath", scratch.path,
        "CODE_SIGNING_ALLOWED=NO",
    ])
    let builtApp = scratch.appendingPathComponent("Build/Products/Release/Cydeck.app", isDirectory: true)
    try stageApp(from: builtApp, in: destination)
}

func stageApp(from builtApp: URL, in destination: URL) throws {
    guard files.fileExists(atPath: builtApp.path) else {
        throw InstallError("Built app not found at \(builtApp.path).")
    }
    let stage = try temporaryDirectory(in: destination, prefix: ".cydeck-install")
    defer { try? files.removeItem(at: stage) }
    let app = stage.appendingPathComponent("Cydeck.app", isDirectory: true)
    try run("/usr/bin/ditto", [builtApp.path, app.path])

    let contents = app.appendingPathComponent("Contents")
    let executables = contents.appendingPathComponent("MacOS")
    let frameworks = contents.appendingPathComponent("Frameworks")
    let resources = contents.appendingPathComponent("Resources")

    // Remove stray synchronized-folder Info.plist copy in Resources if present.
    let strayInfo = resources.appendingPathComponent("Info.plist")
    if files.fileExists(atPath: strayInfo.path) {
        try files.removeItem(at: strayInfo)
    }

    let menuResources = frameworks.appendingPathComponent("CydeckMenu.framework/Versions/A/Resources")
    for name in ["Orbitron-Black.ttf", "Orbitron-Bold.ttf", "JetBrainsMono-Regular.ttf",
                 "JetBrainsMono-Bold.ttf", "Orbitron-OFL.txt", "JetBrainsMono-OFL.txt", "NOTICE.md"] {
        let font = menuResources.appendingPathComponent(name)
        guard (try font.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 0 else {
            throw InstallError("Empty or missing font resource at \(font.path).")
        }
    }

    let plist = contents.appendingPathComponent("Info.plist")
    let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any]
    let cli = executables.appendingPathComponent("cydeck")
    let appBin = executables.appendingPathComponent("CydeckMenu")
    guard files.isExecutableFile(atPath: cli.path), files.isExecutableFile(atPath: appBin.path) else {
        throw InstallError("Expected CydeckMenu and cydeck executables inside \(executables.path).")
    }

    let configuredIdentity = ProcessInfo.processInfo.environment["CYDECK_SIGN_IDENTITY"] ?? ""
    let identity = configuredIdentity.isEmpty ? "-" : configuredIdentity
    let swiftalMetal = resources.appendingPathComponent("Swiftal_SwiftalMetal.bundle")
    if files.fileExists(atPath: swiftalMetal.path) {
        try run("/usr/bin/codesign", ["--force", "--sign", identity, swiftalMetal.path])
    }
    if let fwEntries = try? files.contentsOfDirectory(at: frameworks, includingPropertiesForKeys: nil) {
        for entry in fwEntries where entry.pathExtension == "framework" {
            try run("/usr/bin/codesign", ["--force", "--sign", identity, entry.path])
        }
    }
    try run("/usr/bin/codesign", ["--force", "--identifier", "com.oozoofrog.cydeck.cli", "--sign", identity, cli.path])
    try run("/usr/bin/codesign", ["--force", "--sign", identity, appBin.path])
    try run("/usr/bin/codesign", ["--force", "--sign", identity, app.path])
    try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])

    let version = try run(cli.path, ["version"], capture: true)
    guard let appVersion = info?["CFBundleShortVersionString"] as? String, appVersion == version else {
        throw InstallError("CLI version \(version) does not match the staged Info.plist.")
    }

    let installed = destination.appendingPathComponent("Cydeck.app")
    if renamex_np(app.path, installed.path, UInt32(RENAME_EXCL)) != 0 {
        guard errno == EEXIST else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard let identifier = info?["CFBundleIdentifier"] as? String,
              Bundle(url: installed)?.bundleIdentifier == identifier else {
            throw InstallError("Another bundle occupies \(installed.path).")
        }
        guard renamex_np(app.path, installed.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
    print(installed.path)
}

do {
    let args = Array(CommandLine.arguments.dropFirst())
    if args.first == "--from-app", args.count == 3 {
        try stageApp(from: URL(fileURLWithPath: args[1]), in: URL(fileURLWithPath: args[2]))
    } else {
        guard args.count <= 1, args.first != "--from-app" else {
            throw InstallError("Usage: bundle.swift [install-directory] | --from-app Cydeck.app destination")
        }
        try buildAndInstall(in: URL(fileURLWithPath: args.first ?? "/Applications", isDirectory: true))
    }
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
