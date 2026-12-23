import Swiftal
import Foundation
import CydeckCore
import Testing
@testable import CydeckMenu

private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test(KoreanUI()) func launchAtLoginStateRefreshMapsAllStatuses() {
    let enabled = LaunchAtLoginState.refreshed(from: .enabled)
    #expect(enabled.isEnabled)
    #expect(enabled.message == nil && !enabled.offerSettings && !enabled.messageIsError)

    let off = LaunchAtLoginState.refreshed(from: .notRegistered)
    #expect(!off.isEnabled && off.message == nil && !off.offerSettings)

    let approval = LaunchAtLoginState.refreshed(from: .requiresApproval)
    #expect(!approval.isEnabled)
    #expect(approval.message == "시스템 설정 › 로그인 항목에서 Cydeck을 허용하세요.")
    #expect(!approval.messageIsError && approval.offerSettings)

    let notFound = LaunchAtLoginState.refreshed(from: .notFound)
    #expect(!notFound.isEnabled && notFound.message == nil && !notFound.offerSettings)

    let unsupported = LaunchAtLoginState.refreshed(from: .unsupported)
    #expect(!unsupported.isEnabled && unsupported.message == nil && !unsupported.offerSettings)
}

@Test(KoreanUI()) func launchAtLoginStateAppliedHandlesSuccessApprovalAndErrors() {
    struct FakeError: Error {}

    let turnedOn = LaunchAtLoginState.applied(requested: true, after: .enabled, error: nil)
    #expect(turnedOn.isEnabled && turnedOn.message == nil && !turnedOn.offerSettings)

    let turnedOff = LaunchAtLoginState.applied(requested: false, after: .notRegistered, error: nil)
    #expect(!turnedOff.isEnabled && turnedOff.message == nil && !turnedOff.offerSettings)

    let needsApproval = LaunchAtLoginState.applied(requested: true, after: .requiresApproval, error: FakeError())
    #expect(!needsApproval.isEnabled && needsApproval.offerSettings && !needsApproval.messageIsError)
    #expect(needsApproval.message?.contains("로그인 항목") == true)

    let enableFailed = LaunchAtLoginState.applied(requested: true, after: .notRegistered, error: FakeError())
    #expect(!enableFailed.isEnabled && enableFailed.messageIsError && enableFailed.offerSettings)
    #expect(enableFailed.message?.contains("켜지 못했습니다") == true)

    let disableFailed = LaunchAtLoginState.applied(requested: false, after: .enabled, error: FakeError())
    #expect(disableFailed.isEnabled && disableFailed.messageIsError && disableFailed.offerSettings)
    #expect(disableFailed.message?.contains("끄지 못했습니다") == true)

    let unsupported = LaunchAtLoginState.applied(requested: true, after: .unsupported, error: nil)
    #expect(unsupported.status == .unsupported && !unsupported.offerSettings && !unsupported.messageIsError)
    #expect(unsupported.message == "로그인 시 자동 실행을 설정하려면 Cydeck 앱을 여세요.")

    let notFound = LaunchAtLoginState.applied(requested: true, after: .notFound, error: nil)
    #expect(notFound.status == .notFound && notFound.messageIsError && !notFound.offerSettings)
    #expect(notFound.message?.contains("/Applications") == true)
}

@Test func liveLaunchAtLoginMatchesTestHost() async {
    // Xcode runs this suite inside Cydeck.app. SwiftPM uses a standalone runner.
    let hosted = Bundle.main.bundleIdentifier == "com.oozoofrog.cydeck"
    #expect(LaunchAtLoginOperations.supportsLoginItem == hosted)
    #expect((await LaunchAtLoginOperations.live.status() != .unsupported) == hosted)
}

@Test @MainActor func appModelTogglesAndRefreshesLaunchAtLoginState() async throws {
    struct FakeError: Error {}
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    let current = Box(LaunchAtLoginState.Status.notRegistered)
    let calls = Box([Bool]())
    let shouldFail = Box(false)
    var settingsOpened = 0

    let operations = LaunchAtLoginOperations(
        status: { await current.value },
        setEnabled: { enabled in
            await calls.change { $0.append(enabled) }
            if await shouldFail.value { throw FakeError() }
            await current.set(enabled ? .enabled : .notRegistered)
        },
        openSettings: { settingsOpened += 1 }
    )

    let environment = RegistrationEnvironment(home: directory, variables: [:], cliSearchPaths: [], appSearchPaths: [])
    let registrar = AgentRegistrar(binaryPath: "/fixtures/cydeck", environment: environment)
    let model = AppModel(directory: directory, registration: .init(registrar), launchAtLogin: operations)
    let host = PanelHost(id: "window", model: model, theme: Theme()) { _, _ in }
    host.open(on: nil)
    host.attachExposedContent()
    defer { host.close() }

    let view = try #require(host.swiftalHostView)
    func activate(_ id: String) async {
        await view.engine.waitUntilIdle()
        view.setFocus(id: id)
        #expect(view.focusedID == id)
        #expect(view.engine.activateFocus())
        await Task.yield()
    }
    host.toggleSettings()
    try await waitUntil { view.engine.latestScene?.accessibilityNodes.contains { $0.identifier == "cydeck.launchAtLogin" } == true }
    await activate("cydeck.launchAtLogin")
    try await waitUntil { host.appliedData?.screen.launchAtLogin.status == .enabled && host.appliedData?.screen.launchAtLogin.busy == false }
    #expect(await calls.value == [true])

    await shouldFail.set(true)
    await activate("cydeck.launchAtLogin")
    try await waitUntil { host.appliedData?.screen.launchAtLogin.messageIsError == true && host.appliedData?.screen.launchAtLogin.busy == false }
    #expect(host.appliedData?.screen.launchAtLogin.isEnabled == true)
    #expect(host.appliedData?.screen.launchAtLogin.offerSettings == true)

    await current.set(.requiresApproval)
    model.refreshLaunchAtLogin()
    try await waitUntil { host.appliedData?.screen.launchAtLogin.status == .requiresApproval }
    #expect(host.appliedData?.screen.launchAtLogin.offerSettings == true)
    #expect(host.appliedData?.screen.launchAtLogin.messageIsError == false)

    await activate("cydeck.loginSettings")
    try await waitUntil { settingsOpened == 1 }
    #expect(settingsOpened == 1)

    await current.set(.enabled)
    model.refreshLaunchAtLogin()
    try await waitUntil { host.appliedData?.screen.launchAtLogin.status == .enabled }
    #expect(host.appliedData?.screen.launchAtLogin.message == nil)
    #expect(host.appliedData?.screen.launchAtLogin.offerSettings == false)
}

@Test(KoreanUI()) @MainActor func unsupportedEnvironmentSkipsServiceMutation() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let calls = Box(0)
    let operations = LaunchAtLoginOperations(
        status: { .unsupported },
        setEnabled: { _ in await calls.change { $0 += 1 } },
        openSettings: {}
    )
    let environment = RegistrationEnvironment(home: directory, variables: [:], cliSearchPaths: [], appSearchPaths: [])
    let registrar = AgentRegistrar(binaryPath: "/fixtures/cydeck", environment: environment)
    let model = AppModel(directory: directory, registration: .init(registrar), launchAtLogin: operations)
    model.setLaunchAtLogin(true)
    try await waitUntil { !model.screen.launchAtLogin.busy && model.screen.launchAtLogin.message != nil }
    #expect(await calls.value == 0)
    #expect(model.screen.launchAtLogin.status == .unsupported)
    #expect(model.screen.launchAtLogin.message == "로그인 시 자동 실행을 설정하려면 Cydeck 앱을 여세요.")
}
