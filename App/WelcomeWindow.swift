// AI-generated (Claude, Gridlock onboarding): first-run window with a welcome, a short tour, and
// the permission steps. Prompt: "one window, welcome to gridlock, then a quick explanation, then
// asks for all necessary permissions, then unblocks start when all are granted".
import AppKit
import GridlockAX
import GridlockCore
import SwiftUI

/// Shows the onboarding window and calls `onFinish` with the chosen blueprint (or `nil` for none)
/// when the user clicks "Start using Gridlock".
///
/// The button stays disabled until every required permission is granted. The engine does not start
/// before `onFinish`, so Gridlock never moves windows while the user reads the tour.
@MainActor
final class WelcomeWindowController {
  /// UserDefaults key. `defaults delete com.duckrubberduck.gridlock hasCompletedOnboarding` shows the
  /// window again on the next launch.
  static let completedKey = "hasCompletedOnboarding"

  static var hasCompleted: Bool {
    UserDefaults.standard.bool(forKey: completedKey)
  }

  private let window: NSWindow
  private let onFinish: (Blueprint?) -> Void

  /// - Parameters:
  ///   - step: The first page. A returning user who lost a permission starts at `.permissions`.
  ///   - blueprints: The choices of the layout page.
  init(step: WelcomeStep, blueprints: [Blueprint], onFinish: @escaping (Blueprint?) -> Void) {
    self.onFinish = onFinish
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 560, height: 460),
      styleMask: [.titled, .closable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.isMovableByWindowBackground = true
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(
      rootView: WelcomeView(step: step, blueprints: blueprints) { [weak self] in self?.finish($0) })
    window.center()
  }

  func show() {
    window.showInFront()
  }

  private func finish(_ blueprint: Blueprint?) {
    UserDefaults.standard.set(true, forKey: Self.completedKey)
    window.close()
    onFinish(blueprint)
  }
}

/// The pages of the onboarding window, in order.
enum WelcomeStep: Int, CaseIterable {
  case welcome, tour, layout, telemetry, permissions
}

/// One permission that the permissions page shows.
private struct PermissionItem: Identifiable {
  let id: String
  let symbol: String
  let title: String
  let reason: String
  let isRequired: Bool
  let isGranted: () -> Bool
  /// Shows the system prompt where one exists, then opens the System Settings pane.
  let request: () -> Void
}

@MainActor
private let permissionItems = [
  PermissionItem(
    id: "accessibility", symbol: "hand.raised.square", title: "Accessibility",
    reason: "Gridlock moves and resizes the windows of other apps, and watches window drags.",
    isRequired: true, isGranted: { isAccessibilityTrusted(prompt: false) },
    request: {
      _ = isAccessibilityTrusted(prompt: true)
      openPrivacyPane("Privacy_Accessibility")
    }),
  PermissionItem(
    id: "screen-recording", symbol: "rectangle.dashed.badge.record", title: "Screen Recording",
    reason:
      "Optional. Gridlock samples title-bar colours for the window button cover and the corner fill. "
      + "It records nothing. Restart Gridlock after you allow it.",
    isRequired: false, isGranted: { hasScreenRecordingAccess() },
    request: {
      CGRequestScreenCaptureAccess()
      openPrivacyPane("Privacy_ScreenCapture")
    }),
]

private func openPrivacyPane(_ anchor: String) {
  if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
    NSWorkspace.shared.open(url)
  }
}

private struct WelcomeView: View {
  @State var step: WelcomeStep
  let blueprints: [Blueprint]
  let onFinish: (Blueprint?) -> Void
  /// The blueprint name picked on the layout page. `nil` keeps the config layout.
  @State private var chosen: String?
  /// IDs of the granted permissions. The window polls them once a second, because macOS sends no
  /// notification when the user changes a grant.
  @State private var granted: Set<String> = []

  private var isReady: Bool {
    permissionItems.filter(\.isRequired).allSatisfy { granted.contains($0.id) }
  }

  var body: some View {
    VStack(spacing: 0) {
      Group {
        switch step {
        case .welcome: WelcomePage()
        case .tour: TourPage()
        case .layout: LayoutPage(blueprints: blueprints, chosen: $chosen)
        case .telemetry: TelemetryPage()
        case .permissions: PermissionsPage(granted: granted)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .padding(.horizontal, 40)
      .padding(.top, 36)
      .transition(
        .asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .leading)).combined(
          with: .opacity)
      )
      .id(step)
      footer
    }
    .frame(width: 560, height: 460)
    .animation(.easeInOut(duration: 0.25), value: step)
    .task {
      while !Task.isCancelled {
        granted = Set(permissionItems.filter { $0.isGranted() }.map(\.id))
        try? await Task.sleep(for: .seconds(1))
      }
    }
  }

  /// Back on the left, the page dots in the centre, and the next step on the right.
  private var footer: some View {
    ZStack {
      PageDots(current: step)
      HStack {
        if let previous = WelcomeStep(rawValue: step.rawValue - 1) {
          Button("Back") { step = previous }
        }
        Spacer()
        if let next = WelcomeStep(rawValue: step.rawValue + 1) {
          Button("Continue") { step = next }
            .keyboardShortcut(.defaultAction)
        } else {
          Button("Start using Gridlock") { onFinish(blueprints.first { $0.name == chosen }) }
            .keyboardShortcut(.defaultAction)
            .disabled(!isReady)
            .help(isReady ? "" : "Allow Accessibility first")
        }
      }
    }
    .padding(20)
  }
}

private struct PageDots: View {
  let current: WelcomeStep

  var body: some View {
    HStack(spacing: 6) {
      ForEach(WelcomeStep.allCases, id: \.self) { step in
        Circle()
          .fill(step == current ? Color.accentColor : Color.secondary.opacity(0.3))
          .frame(width: 6, height: 6)
      }
    }
    .accessibilityElement()
    .accessibilityLabel("Step \(current.rawValue + 1) of \(WelcomeStep.allCases.count)")
  }
}

private struct WelcomePage: View {
  var body: some View {
    VStack(spacing: 16) {
      Spacer()
      if let icon = NSImage(named: "AboutIcon") {
        Image(nsImage: icon).resizable().frame(width: 128, height: 128).accessibilityHidden(true)
      }
      Text("Welcome to Gridlock").font(.largeTitle.bold())
      Text("Every window gets a parking bay. No more circling the desktop.")
        .font(.title3)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
      Spacer()
    }
  }
}

private struct TourPage: View {
  private let points: [(symbol: String, title: String, text: String)] = [
    (
      "square.grid.2x2", "A fixed grid",
      "Each workspace is a grid of cells. Rules send each app to its home cell."
    ),
    (
      "rectangle.stack", "Tabs in a header",
      "A cell with more than one window shows its windows as tabs. Click a tab to show its window."
    ),
    (
      "lock", "Windows stay put",
      "A window that moves out of its cell snaps back. Drag a tab or a title bar onto another cell to move it."
    ),
    (
      "menubar.rectangle", "Run from the menu bar",
      "Gridlock has no Dock icon. Its menu holds the workspaces, the settings, and Restore all windows."
    ),
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      Text("How Gridlock works").font(.title.bold())
      ForEach(points, id: \.title) { point in
        HStack(alignment: .top, spacing: 14) {
          Image(systemName: point.symbol)
            .font(.title2)
            .foregroundStyle(Color.accentColor)
            .frame(width: 32)
            .accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 2) {
            Text(point.title).font(.headline)
            Text(point.text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      Spacer()
    }
  }
}

/// Picks a starting blueprint for the main display. "Keep my layout" leaves the config layout.
private struct LayoutPage: View {
  let blueprints: [Blueprint]
  @Binding var chosen: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Pick a starting layout").font(.title.bold())
      Text("Gridlock applies it to your main display and moves open windows into the cells of their apps.")
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      BlueprintGrid(blueprints: blueprints, chosen: $chosen)
      Button("Keep my layout") { chosen = nil }
        .buttonStyle(.link)
        .accessibilityAddTraits(chosen == nil ? .isSelected : [])
    }
  }
}

/// Asks whether to send anonymous crash reports. The toggle writes at once, so a user who leaves
/// the window open or never reaches the last page keeps the choice.
private struct TelemetryPage: View {
  @State private var isOn = isTelemetryEnabled

  private let sent = [
    "Crash stack traces: code names, and the names of macOS and Gridlock code libraries such as AppKit. Other libraries show as [image].",
    "The crash type, a code name such as EXC_BAD_ACCESS.",
    "macOS version, Gridlock version, and Mac model.",
  ]
  private let notSent = [
    "Crash or error messages, file names, or paths.",
    "Window titles, or the contents of windows and apps.",
    "Your name, user name, or a device ID.",
    "What you do in Gridlock.",
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Crash reports").font(.title.bold())
      Text(telemetryPromise).bold().fixedSize(horizontal: false, vertical: true)
      Toggle("Send anonymous crash reports", isOn: $isOn)
        .disabled(!isOfficialBuild)
        .onChange(of: isOn) { _, value in
          if value != isTelemetryEnabled {
            setTelemetry(value)
          }
        }
      if !isOfficialBuild {
        Text(officialBuildsOnly).font(.callout).foregroundStyle(.secondary)
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          TelemetryList(title: "Sent", items: sent)
          TelemetryList(title: "Never sent", items: notSent)
          Text(telemetryTiming).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .telemetryChanged)) { _ in
      isOn = isTelemetryEnabled
    }
  }
}

private struct TelemetryList: View {
  let title: String
  let items: [String]

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).font(.headline)
      ForEach(items, id: \.self) { item in
        Label(item, systemImage: "circle.fill")
          .labelStyle(BulletLabelStyle())
          .foregroundStyle(.secondary)
      }
    }
  }
}

private struct BulletLabelStyle: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      configuration.icon.font(.system(size: 4)).accessibilityHidden(true)
      configuration.title.fixedSize(horizontal: false, vertical: true)
    }
  }
}

private struct PermissionsPage: View {
  let granted: Set<String>

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Permissions").font(.title.bold())
      Text("Click Allow, then turn on Gridlock in System Settings. This page updates when you do.")
        .foregroundStyle(.secondary)
      ForEach(permissionItems) { item in
        PermissionRow(item: item, isGranted: granted.contains(item.id))
      }
      Spacer()
    }
  }
}

private struct PermissionRow: View {
  let item: PermissionItem
  let isGranted: Bool

  var body: some View {
    HStack(alignment: .top, spacing: 14) {
      Image(systemName: item.symbol)
        .font(.title2)
        .frame(width: 32)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(item.title).font(.headline)
          if item.isRequired {
            Text("Required")
              .font(.caption2.weight(.semibold))
              .padding(.horizontal, 6)
              .padding(.vertical, 1)
              .background(Capsule().fill(Color.accentColor.opacity(0.15)))
          }
        }
        Text(item.reason).font(.callout).foregroundStyle(.secondary).fixedSize(
          horizontal: false, vertical: true)
      }
      Spacer(minLength: 12)
      if isGranted {
        Label("Granted", systemImage: "checkmark.circle.fill")
          .foregroundStyle(.green)
          .labelStyle(.titleAndIcon)
      } else {
        Button("Allow…", action: item.request)
      }
    }
    .padding(12)
    .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
  }
}
