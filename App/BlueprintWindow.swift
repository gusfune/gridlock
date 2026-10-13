// AI-generated (Claude, Gridlock M9): the "Apply blueprint" window for one display. Prompt:
// "blueprints should not be a dropdown, but a 'apply blueprint' and open the window to apply in
// that monitor".
import AppKit
import GridlockCore
import SwiftUI

/// A window that picks a blueprint for one display. It opens centred on that display.
@MainActor
final class BlueprintWindowController {
  private let window: NSWindow

  /// - Parameters:
  ///   - blueprints: The choices, custom blueprints first.
  ///   - displayName: The display name for the title, such as "Left: DELL U2723QE".
  ///   - screen: The screen to open on. `nil` opens on the main screen.
  ///   - onApply: Applies the chosen blueprint to the visible workspace of the display.
  ///   - onReset: Puts back the config layout of the visible workspace of the display.
  init(
    blueprints: [Blueprint], displayName: String, screen: NSScreen?,
    onApply: @escaping (Blueprint) -> Void, onReset: @escaping () -> Void
  ) {
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.title = "Apply blueprint: \(displayName)"
    window.isReleasedWhenClosed = false
    // Above the managed windows, so it shows on a display full of tiles.
    window.level = .floating
    let close: () -> Void = { [weak window] in window?.close() }
    window.contentView = NSHostingView(
      rootView: BlueprintWindowView(
        blueprints: blueprints,
        onApply: {
          onApply($0)
          close()
        },
        onReset: {
          onReset()
          close()
        },
        onCancel: close))
    if let frame = (screen ?? NSScreen.main)?.visibleFrame {
      window.setFrameOrigin(
        NSPoint(x: frame.midX - window.frame.width / 2, y: frame.midY - window.frame.height / 2))
    } else {
      window.center()
    }
  }

  func show() {
    // A menu-bar app is not active, so the window would open behind other windows.
    NSApp.activate()
    window.makeKeyAndOrderFront(nil)
  }
}

private struct BlueprintWindowView: View {
  let blueprints: [Blueprint]
  let onApply: (Blueprint) -> Void
  let onReset: () -> Void
  let onCancel: () -> Void
  @State private var chosen: String?

  private var selection: Blueprint? {
    blueprints.first { $0.name == chosen }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(
        "Gridlock replaces the layout of the visible workspace and moves open windows into the cells of their apps."
      )
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      BlueprintGrid(blueprints: blueprints, chosen: $chosen)
      HStack {
        Button("Reset to config layout", action: onReset)
          .help("Puts back the layout from gridlock.toml")
        Spacer()
        Button("Cancel", action: onCancel)
          .keyboardShortcut(.cancelAction)
        Button("Apply") {
          if let selection {
            onApply(selection)
          }
        }
        .keyboardShortcut(.defaultAction)
        .disabled(selection == nil)
      }
    }
    .padding(20)
    .frame(width: 600, height: 500)
  }
}

/// A grid of blueprint cards with a preview, a name, and a summary. A click selects a card.
struct BlueprintGrid: View {
  let blueprints: [Blueprint]
  @Binding var chosen: String?

  var body: some View {
    ScrollView {
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
        ForEach(blueprints, id: \.name) { blueprint in
          card(blueprint, isSelected: chosen == blueprint.name)
        }
      }
      .padding(2)
    }
  }

  private func card(_ blueprint: Blueprint, isSelected: Bool) -> some View {
    Button {
      chosen = blueprint.name
    } label: {
      VStack(alignment: .leading, spacing: 4) {
        BlueprintPreview(layout: blueprint.layout, isSelected: isSelected)
        Text(blueprint.name).font(.headline)
        Text(blueprint.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(8)
      .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
      .background(
        RoundedRectangle(cornerRadius: 8)
          .strokeBorder(
            isSelected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: isSelected ? 2 : 1)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focusable()
    .accessibilityLabel("\(blueprint.name): \(blueprint.summary)")
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}
