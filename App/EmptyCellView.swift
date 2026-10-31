// AI-generated (Claude, Gridlock M9): the empty-cell state. Prompt: "when a box is empty but not
// being closed, should show up an empty state 'drop a window here'".
import AppKit
import SwiftUI

/// Takes the first click, so the empty-cell state works while another app is frontmost.
final class EmptyCellHostingView: NSHostingView<EmptyCellView> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }
}

/// The body of an empty cell: a dashed outline, "Drop a window here", and buttons that open the
/// apps of the cell's blueprint slot. A cell whose tabs are all hidden (Cmd-H) shows the hidden apps
/// instead, and a click shows them again. Small cells show only the symbol.
struct EmptyCellView: View {
  /// Below this size the text does not fit, so only the symbol shows.
  private static let compactSize = CGSize(width: 160, height: 100)
  /// At most this many app buttons, so they fit in a normal cell.
  private static let maxApps = 3

  let name: String
  let slotApps: [String]
  /// The names of the hidden apps of a cell whose tabs are all hidden. Empty for an empty cell.
  var hiddenApps: [String] = []
  let isRounded: Bool
  /// Focuses the cell, so the next new window goes there.
  let onFocus: () -> Void
  /// Opens the app at the URL.
  let onLaunch: (URL) -> Void

  var body: some View {
    GeometryReader { geometry in
      let isCompact =
        geometry.size.width < Self.compactSize.width || geometry.size.height < Self.compactSize.height
      ZStack {
        RoundedRectangle(cornerRadius: isRounded ? 10 : 0)
          .fill(Color.primary.opacity(0.04))
        RoundedRectangle(cornerRadius: isRounded ? 10 : 0)
          .strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
        VStack(spacing: 8) {
          Image(systemName: isHiddenCell ? "eye.slash" : "square.dashed")
            .font(.system(size: isCompact ? 18 : 30, weight: .light))
            .foregroundStyle(.secondary)
          if !isCompact {
            Text(
              isHiddenCell
                ? "\(ListFormatter.localizedString(byJoining: hiddenApps)) hidden" : "Drop a window here"
            )
            .font(.system(size: 15, weight: .semibold))
            .multilineTextAlignment(.center)
            Text(
              isHiddenCell
                ? "Click to show the windows again."
                : "Drag a window or tab in, or click to send the next new window here."
            )
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 280)
            if !isHiddenCell && !apps.isEmpty && geometry.size.height > 220 {
              appButtons.padding(.top, 6)
            }
          }
        }
        .padding(12)
      }
      .contentShape(Rectangle())
      .onTapGesture(perform: onFocus)
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(
      isHiddenCell
        ? "Cell \(name). \(ListFormatter.localizedString(byJoining: hiddenApps)) hidden."
        : "Empty cell \(name). Drop a window here."
    )
    .accessibilityAddTraits(.isButton)
    .accessibilityAction(named: isHiddenCell ? "Show windows" : "Focus cell", onFocus)
  }

  private var isHiddenCell: Bool { !hiddenApps.isEmpty }

  /// The installed slot apps, in slot order.
  private var apps: [(name: String, bundleID: String, url: URL)] {
    slotApps.lazy.compactMap { bundleID in
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map {
        (
          FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: ""),
          bundleID, $0
        )
      }
    }
    .prefix(Self.maxApps).map { $0 }
  }

  private var appButtons: some View {
    HStack(spacing: 8) {
      ForEach(apps, id: \.bundleID) { app in
        Button {
          onLaunch(app.url)
        } label: {
          HStack(spacing: 6) {
            if let icon = appIcon(app.bundleID) {
              Image(nsImage: icon).resizable().frame(width: 20, height: 20).accessibilityHidden(true)
            }
            Text("Open \(app.name)").font(.system(size: 12)).lineLimit(1)
          }
          .padding(.horizontal, 10)
          .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Open \(app.name) in this cell")
      }
    }
  }
}
