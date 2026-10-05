// AI-generated (Claude, Gridlock M2): app entry point.
import AppKit

/// Starts Gridlock as a menu-bar accessory app with no Dock icon.
@main
@MainActor
enum GridlockMain {
  static func main() {
    let app = NSApplication.shared
    let controller = AppController()
    app.setActivationPolicy(.accessory)
    app.delegate = controller
    if CommandLine.arguments.contains("--restore") {
      controller.restoreFromCommandLine()
    } else {
      controller.start()
    }
    withExtendedLifetime(controller) {
      app.run()
    }
  }
}
