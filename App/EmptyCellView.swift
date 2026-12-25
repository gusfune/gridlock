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
/// apps of the cell's blueprint slot. A fixed grid also shows the "Recently seen here" apps. A cell
/// whose tabs are all hidden (Cmd-H) shows the hidden apps instead, and a click shows them again.
/// Small cells show only the symbol.
struct EmptyCellView: View {
  private typealias InstalledApp = (name: String, bundleID: String, url: URL)

  /// Below this size the text does not fit, so only the symbol shows.
  private static let compactSize = CGSize(width: 160, height: 100)
  /// At most this many app buttons, so they fit in a normal cell.
  private static let maxApps = 3
  private static let maxRecentApps = 5
  private static let iconButtonSize: CGFloat = 44
  private static let spacing: CGFloat = 8
  private static let padding: CGFloat = 12

  let name: String
  let slotApps: [String]
  /// Bundle IDs for the "Recently seen here" row, in order.
  var recentApps: [String] = []
  /// The names of the hidden apps of a cell whose tabs are all hidden. Empty for an empty cell.
  var hiddenApps: [String] = []
  let isRounded: Bool
  /// Focuses the cell, so the next new window goes there.
  let onFocus: () -> Void
  /// Opens the app with the bundle ID and URL in this cell.
  let onLaunch: (String, URL) -> Void
  /// Shows a tooltip, or hides it for `nil`.
  let onHover: (String?) -> Void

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
            if !isHiddenCell && geometry.size.height > (apps.isEmpty ? 240 : 300) {
              recentRow(width: geometry.size.width)
            }
          }
        }
        .padding(Self.padding)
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
  private var apps: [InstalledApp] { installed(slotApps, limit: Self.maxApps) }

  private func installed(_ bundleIDs: [String], limit: Int) -> [InstalledApp] {
    bundleIDs.lazy.compactMap { bundleID in
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map {
        (
          FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: ""),
          bundleID, $0
        )
      }
    }
    .prefix(limit).map { $0 }
  }

  @ViewBuilder
  private func recentRow(width: CGFloat) -> some View {
    let fitting = Int((width - 2 * Self.padding + Self.spacing) / (Self.iconButtonSize + Self.spacing))
    let recent = installed(recentApps, limit: min(fitting, Self.maxRecentApps))
    if !recent.isEmpty {
      Text("Recently seen here").font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 6)
      HStack(spacing: Self.spacing) {
        ForEach(recent, id: \.bundleID) { app in
          let label = "Open \(app.name) in this cell"
          Button {
            onHover(nil)
            onLaunch(app.bundleID, app.url)
          } label: {
            Image(nsImage: appIcon(app.bundleID) ?? NSWorkspace.shared.icon(forFile: app.url.path))
              .resizable().frame(width: 32, height: 32)
              .frame(width: Self.iconButtonSize, height: Self.iconButtonSize)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .onHover { onHover($0 ? label : nil) }
          .accessibilityLabel(label)
        }
      }
    }
  }

  private var appButtons: some View {
    HStack(spacing: 8) {
      ForEach(apps, id: \.bundleID) { app in
        Button {
          onLaunch(app.bundleID, app.url)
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
