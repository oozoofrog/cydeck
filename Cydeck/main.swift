import AppKit
import CydeckMenu

MainActor.assumeIsolated {
    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.run()
    } else {
        CydeckAppEntry.run()
    }
}
