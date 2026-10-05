// AI-generated (Claude, Gridlock M3): one nonactivating panel per visible cell header.
import AppKit
import GridlockCore
import GridlockEngine
import SwiftUI

/// Shows the cell headers that the engine reports.
///
/// Each panel sits at `.normal` level, ordered just above the active window of its cell (M0
/// header probe). A panel never activates Gridlock, so a click keeps the managed app frontmost.
/// Raises and app activation finish after the engine reports a change, and they put the window
/// above its panel. So the overlay orders the panels again after `settleDelay`. That pass waits
/// while a mouse button is down, because a reorder during a window drag cancels the drag.
@MainActor
final class HeaderOverlay {
  private static let settleDelay = Duration.milliseconds(150)
  private var panels: [CellRef: (panel: NSPanel, host: HeaderHostingView)] = [:]
  private var activeWindows: [CellRef: WindowID] = [:]
  private var reorderTask: Task<Void, Never>?
  private let send: (Event) -> Void

  /// - Parameter send: Receives the events of header clicks.
  init(send: @escaping (Event) -> Void) {
    self.send = send
  }

  /// Shows `headers`, hides panels for cells that are not in the list, and fixes the order.
  func update(_ headers: [Header]) {
    let visible = Set(headers.map(\.cell))
    for (ref, entry) in panels where !visible.contains(ref) {
      entry.panel.orderOut(nil)
      panels[ref] = nil
    }
    activeWindows = headers.reduce(into: [:]) { $0[$1.cell] = $1.activeWindow }
    for header in headers {
      show(header)
    }
    scheduleReorder()
  }

  /// Orders every panel above its active window again after `settleDelay` and after the mouse
  /// buttons are up. Repeated calls in that time give one pass.
  func scheduleReorder() {
    reorderTask?.cancel()
    reorderTask = Task { [weak self] in
      repeat {
        try? await Task.sleep(for: Self.settleDelay)
      } while NSEvent.pressedMouseButtons != 0 && !Task.isCancelled
      guard !Task.isCancelled else {
        return
      }
      self?.reorder()
    }
  }

  private func reorder() {
    for (ref, entry) in panels {
      order(entry.panel, above: activeWindows[ref])
    }
  }

  private func order(_ panel: NSPanel, above window: WindowID?) {
    if let window {
      panel.order(.above, relativeTo: Int(window))
    } else {
      panel.orderFront(nil)
    }
  }

  private func show(_ header: Header) {
    let entry = panels[header.cell] ?? makePanel()
    panels[header.cell] = entry
    entry.host.rootView = HeaderView(header: header, send: send)
    entry.panel.setFrame(appKitFrame(header.frame), display: true)
    order(entry.panel, above: header.activeWindow)
  }

  private func makePanel() -> (panel: NSPanel, host: HeaderHostingView) {
    let panel = NSPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .normal
    panel.hidesOnDeactivate = false
    panel.isFloatingPanel = false
    panel.becomesKeyOnlyIfNeeded = true
    panel.isReleasedWhenClosed = false
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = false
    panel.collectionBehavior = [.managed, .fullScreenNone]
    let host = HeaderHostingView(rootView: HeaderView(header: nil, send: send))
    panel.contentView = host
    return (panel, host)
  }
}

/// Converts an AX frame (top-left origin on the primary display) to AppKit coordinates.
private func appKitFrame(_ frame: CGRect) -> CGRect {
  let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
  return CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
}

/// Takes the first click, so a header button works while another app is frontmost.
final class HeaderHostingView: NSHostingView<HeaderView> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }
}

/// The tab strip and the cell controls of one header.
struct HeaderView: View {
  let header: Header?
  let send: (Event) -> Void

  var body: some View {
    if let header {
      HStack(spacing: 2) {
        ForEach(Array(header.tabs.enumerated()), id: \.element.id) { index, tab in
          TabButton(tab: tab, isActive: index == header.activeIndex) {
            send(.selectTab(header.cell, index: index))
          }
        }
        if header.tabs.isEmpty {
          Text(header.name).font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 6)
        }
        Spacer(minLength: 4)
        if header.isOverflowing {
          Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
            .help("The window is bigger than its cell")
            .accessibilityLabel("Window bigger than cell")
        }
        control("rectangle.split.2x1", "Split horizontal", .split(.horizontal), header)
        control("rectangle.split.1x2", "Split vertical", .split(.vertical), header)
        control("arrow.left.and.right", "Expand horizontal", .expand(.horizontal), header)
        control("arrow.up.and.down", "Expand vertical", .expand(.vertical), header)
        control("arrow.up.left.and.arrow.down.right", "Zoom", .expand(.zoom), header)
      }
      .padding(.horizontal, 4)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(
        RoundedRectangle(cornerRadius: 6)
          .fill(.regularMaterial)
          .stroke(header.isFocused ? Color.accentColor : .clear, lineWidth: 1.5))
    }
  }

  /// A cell control. It focuses the cell first, because Core commands act on the focused cell.
  private func control(_ symbol: String, _ label: String, _ event: Event, _ header: Header) -> some View {
    Button {
      send(.focus(header.cell))
      send(event)
    } label: {
      Image(systemName: symbol).font(.system(size: 10)).frame(width: 18, height: 18)
    }
    .buttonStyle(.borderless)
    .help(label)
    .accessibilityLabel(label)
  }
}

/// One tab: the app icon and the window title.
private struct TabButton: View {
  let tab: Header.Tab
  let isActive: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 4) {
        if let icon = appIcon(tab.bundleID) {
          Image(nsImage: icon).resizable().frame(width: 14, height: 14).accessibilityHidden(true)
        }
        Text(tab.title.isEmpty ? "Untitled" : tab.title).font(.system(size: 11)).lineLimit(1)
      }
      .padding(.horizontal, 6)
      .frame(maxWidth: 220, minHeight: 20)
      .background(RoundedRectangle(cornerRadius: 4).fill(isActive ? Color.primary.opacity(0.15) : .clear))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(tab.title.isEmpty ? "Untitled tab" : tab.title)
    .accessibilityAddTraits(isActive ? .isSelected : [])
  }
}

/// The app icon for a bundle ID, cached because the header redraws on every change.
@MainActor
private func appIcon(_ bundleID: String) -> NSImage? {
  if let cached = iconCache[bundleID] {
    return cached
  }
  let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map {
    NSWorkspace.shared.icon(forFile: $0.path)
  }
  iconCache[bundleID] = icon
  return icon
}

@MainActor private var iconCache: [String: NSImage?] = [:]
