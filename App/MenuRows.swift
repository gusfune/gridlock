// AI-generated (Claude, OmniWM comparison follow-up): the top of the menu-bar menu, inspired by the
// OmniWM menu: a header with the app state, and a grid of switch tiles with a description card that
// follows the pointer. A tile click keeps the menu open, so several settings change in one visit.
import AppKit
import SwiftUI

/// One switch tile of the menu.
struct MenuTile: Identifiable {
  let id: String
  let symbol: String
  /// Shown in the description card while the pointer is on the tile. Three short lines at most.
  let summary: String
  var isOn: Bool
  let onChange: @MainActor (Bool) -> Void
}

/// The tile states while the menu is open. The menu rebuilds the model each time it opens.
@MainActor
@Observable
final class MenuTilesModel {
  var tiles: [MenuTile]
  var hoveredTile: String?

  init(tiles: [MenuTile]) {
    self.tiles = tiles
  }

  /// Sets a tile and sends the change. A repeated value does nothing: the menu can deliver one
  /// click twice, and a blind toggle undid the first change.
  func set(_ id: String, isOn: Bool) {
    guard let index = tiles.firstIndex(where: { $0.id == id }), tiles[index].isOn != isOn else {
      return
    }
    tiles[index].isOn = isOn
    tiles[index].onChange(isOn)
  }
}

/// The narrowest width of the hosted menu views. A wider menu stretches them.
private let menuContentWidth: CGFloat = 300

/// Wraps a SwiftUI view in a menu item at its fitting height. The width follows the menu, which
/// grows to its widest item.
@MainActor
func hostedMenuItem(_ view: some View) -> NSMenuItem {
  let host = NSHostingView(rootView: view.frame(minWidth: menuContentWidth, maxWidth: .infinity))
  // Measure first: without sizing options the fitting size is zero. Then the menu sets the width,
  // so the host imposes no size constraints of its own.
  host.frame.size = host.fittingSize
  host.sizingOptions = []
  host.autoresizingMask = [.width]
  let item = NSMenuItem()
  item.view = host
  return item
}

/// Gives `item` an SF Symbol image and returns it, for plain action rows.
///
/// macOS 27 hides menu item images unless the item asks for them.
/// @see https://blakecrosley.com/blog/menu-images-hidden-macos-27
@MainActor
func withSymbol(_ item: NSMenuItem, _ symbol: String) -> NSMenuItem {
  item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
  if #available(macOS 27, *) {
    item.preferredImageVisibility = .visible
  }
  return item
}

/// The app icon, the name with a state dot, the version, and the status text.
struct MenuHeaderView: View {
  let isManaging: Bool
  let status: String
  let version: String

  var body: some View {
    HStack(spacing: 10) {
      Image(nsImage: NSApp.applicationIconImage)
        .resizable()
        .frame(width: 34, height: 34)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 6) {
          Text("Gridlock").font(.system(size: 14, weight: .semibold))
          Circle()
            .fill(isManaging ? Color.green : Color.orange)
            .frame(width: 7, height: 7)
            .accessibilityLabel(isManaging ? "Managing" : "Not managing")
          Text(version).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
        }
        Text(status)
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
          .lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 6)
  }
}

/// "Controls": the tile grid, three per row, and the description card below it.
struct MenuTilesView: View {
  let model: MenuTilesModel
  private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("CONTROLS")
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(.secondary)
        .accessibilityAddTraits(.isHeader)
      LazyVGrid(columns: columns, spacing: 6) {
        ForEach(model.tiles) { tile in
          Toggle(isOn: Binding(get: { tile.isOn }, set: { model.set(tile.id, isOn: $0) })) {
            Label(tile.id, systemImage: tile.symbol)
          }
          .toggleStyle(TileToggleStyle(isHovered: model.hoveredTile == tile.id))
          .accessibilityHint(tile.summary)
          .onHover { isHovering in
            if isHovering {
              model.hoveredTile = tile.id
            } else if model.hoveredTile == tile.id {
              model.hoveredTile = nil
            }
          }
        }
      }
      description
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 6)
  }

  /// A fixed-height card, so the menu item keeps its size while the text changes.
  private var description: some View {
    let tile = model.tiles.first { $0.id == model.hoveredTile }
    return VStack(alignment: .leading, spacing: 2) {
      Text(tile?.id ?? "Controls").font(.system(size: 12, weight: .semibold))
      Text(tile?.summary ?? "Point at a control to see what it does. Click it to turn it on or off.")
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .lineLimit(3)
        .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, minHeight: 58, maxHeight: 58, alignment: .topLeading)
    .padding(8)
    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    .accessibilityHidden(true)
  }
}

/// A square tile: accent fill when on, a faint fill when off.
private struct TileToggleStyle: ToggleStyle {
  let isHovered: Bool
  @Environment(\.accessibilityReduceMotion) private var isReduceMotion

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: 10)
    return Button {
      configuration.isOn.toggle()
    } label: {
      configuration.label
        .labelStyle(TileLabelStyle())
        .foregroundStyle(configuration.isOn ? Color.white : Color.primary)
        .frame(maxWidth: .infinity, minHeight: 64, maxHeight: 64)
        .background(shape.fill(configuration.isOn ? Color.accentColor : Color.primary.opacity(0.08)))
        .overlay(shape.strokeBorder(Color.primary.opacity(isHovered ? 0.25 : 0), lineWidth: 1))
        .contentShape(shape)
        .animation(isReduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isOn)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(.isToggle)
    .accessibilityValue(configuration.isOn ? "On" : "Off")
  }
}

/// The icon above a title of up to two lines.
private struct TileLabelStyle: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    VStack(spacing: 4) {
      configuration.icon.font(.system(size: 17, weight: .regular)).frame(height: 20)
      configuration.title
        .font(.system(size: 11, weight: .medium))
        .multilineTextAlignment(.center)
        .lineLimit(2)
        .minimumScaleFactor(0.85)
    }
    .padding(.horizontal, 4)
    .padding(.vertical, 6)
  }
}
