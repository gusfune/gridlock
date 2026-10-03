// AI-generated (Claude, Gridlock M0 spike): app entry point.
import AppKit

/// Starts Gridlock as a menu-bar accessory app with no Dock icon.
@main
@MainActor
enum GridlockMain {
  static func main() {
    let app = NSApplication.shared
    let controller = SpikeController()
    app.setActivationPolicy(.accessory)
    controller.start()
    withExtendedLifetime(controller) {
      app.run()
    }
  }
}
