// AI-generated (Claude, Gridlock): per-cell header look, chosen from the palette button in a header.
import AppKit
import GridlockCore
import SwiftUI

/// The look of one cell header: a solid or a see-through background, and an optional tint.
struct HeaderStyle: Codable, Equatable {
  /// The tint names in menu order. Each maps to a system colour, so tints follow light and dark mode.
  /// `app` takes the colour of the active app icon. `rainbow` through `ocean` have no single colour;
  /// the header draws them as a moving gradient.
  static let tints = [
    "app", "red", "orange", "yellow", "green", "mint", "teal", "blue", "indigo", "purple", "pink", "gray",
    "black", "rainbow", "gold", "silver", "sunset", "aurora", "ocean",
  ]

  /// The menu title of a tint.
  static func title(of tint: String?) -> String {
    switch tint {
    case nil: "None"
    case "app": "App icon"
    case let tint?: tint.capitalized
    }
  }

  /// The colours of a moving tint, in order along one loop. The first colour also ends the loop, so
  /// the band repeats without a seam. `nil` for a still tint.
  var shimmer: [Color]? {
    switch tint {
    case "rainbow":
      [.red, .orange, .yellow, .green, .teal, .blue, .purple, .pink, .red]
    case "gold":
      [
        rgb(0.55, 0.40, 0.10), rgb(0.85, 0.65, 0.20), rgb(1, 0.92, 0.60), rgb(0.85, 0.65, 0.20),
        rgb(0.55, 0.40, 0.10),
      ]
    case "silver":
      [
        rgb(0.45, 0.47, 0.50), rgb(0.72, 0.74, 0.77), rgb(0.97, 0.97, 0.98), rgb(0.72, 0.74, 0.77),
        rgb(0.45, 0.47, 0.50),
      ]
    case "sunset":
      [.orange, .pink, .purple, .pink, .orange]
    case "aurora":
      [.green, .teal, rgb(0.55, 0.35, 0.95), .teal, .green]
    case "ocean":
      [rgb(0.05, 0.25, 0.60), .blue, .teal, .blue, rgb(0.05, 0.25, 0.60)]
    default:
      nil
    }
  }

  private func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color {
    Color(red: red, green: green, blue: blue)
  }

  var isOpaque = false
  /// One of `tints`, or `nil` for no tint.
  var tint: String?

  /// The still tint colour. `appBundleID` is the app of the active tab, for the `app` tint.
  @MainActor func tintColor(appBundleID: String?) -> Color? {
    switch tint {
    case "app": appBundleID.flatMap(appColor)
    case "red": .red
    case "orange": .orange
    case "yellow": .yellow
    case "green": .green
    case "mint": .mint
    case "teal": .teal
    case "blue": .blue
    case "indigo": .indigo
    case "purple": .purple
    case "pink": .pink
    case "gray": .gray
    case "black": .black
    default: nil
    }
  }
}

/// Header styles by cell, kept in user defaults. A cell without an entry uses the default style, or
/// a random tint while random tints are on.
@MainActor
final class HeaderStyleStore {
  private static let key = "headerStyles"
  private static let randomKey = "randomTints"
  private static let fadeKey = "fadesUnfocusedTints"
  /// The tints a cell can get at random. Gray, black, and the moving tints are left out, so each
  /// header has a clear colour.
  private static let randomTints = [
    "red", "orange", "yellow", "green", "mint", "teal", "blue", "indigo", "purple", "pink",
  ]
  private var styles: [String: HeaderStyle]

  /// Gives each cell with no style a random tint the first time its header shows.
  var isRandom = UserDefaults.standard.bool(forKey: randomKey) {
    didSet {
      UserDefaults.standard.set(isRandom, forKey: Self.randomKey)
    }
  }

  init() {
    styles =
      UserDefaults.standard.data(forKey: Self.key).flatMap {
        try? JSONDecoder().decode([String: HeaderStyle].self, from: $0)
      } ?? [:]
  }

  /// Draws the tints of unfocused headers faint, so the focused cell stands out.
  var fadesUnfocused = UserDefaults.standard.bool(forKey: fadeKey) {
    didSet {
      UserDefaults.standard.set(fadesUnfocused, forKey: Self.fadeKey)
    }
  }

  func style(of cell: CellRef) -> HeaderStyle {
    if let style = styles[Self.name(cell)] {
      return style
    }
    guard isRandom else {
      return HeaderStyle()
    }
    // Prefer a tint no other cell of the workspace has, so neighbours look different.
    let prefix = "\(cell.workspace)/"
    let used = Set(styles.filter { $0.key.hasPrefix(prefix) }.compactMap(\.value.tint))
    let free = Self.randomTints.filter { !used.contains($0) }
    let style = HeaderStyle(tint: (free.isEmpty ? Self.randomTints : free).randomElement())
    set(style, for: cell)
    return style
  }

  /// Saves the style of a cell. A default style is saved too, so random tints do not replace a
  /// header the user set to no tint.
  func set(_ style: HeaderStyle, for cell: CellRef) {
    styles[Self.name(cell)] = style
    do {
      UserDefaults.standard.set(try JSONEncoder().encode(styles), forKey: Self.key)
    } catch {
      gridlockLog("header: cannot save styles: \(error)")
    }
  }

  private static func name(_ cell: CellRef) -> String {
    "\(cell.workspace)/\(cell.cell)"
  }
}

/// The main colour of an app icon, for the `app` tint. Cached per app. `nil` when the app or its
/// icon is not found.
@MainActor private func appColor(_ bundleID: String) -> Color? {
  if let cached = appColors[bundleID] {
    return cached
  }
  let color = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    .flatMap { averageColor(of: NSWorkspace.shared.icon(forFile: $0.path)) }
    .map(Color.init(nsColor:))
  appColors[bundleID] = color
  return color
}

@MainActor private var appColors: [String: Color?] = [:]

/// Averages the opaque pixels of an 8 by 8 copy of `image`, then raises the saturation, because the
/// average of a colourful icon is dull.
private func averageColor(of image: NSImage) -> NSColor? {
  let side = 8
  var rect = CGRect(x: 0, y: 0, width: 64, height: 64)
  guard let source = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
    return nil
  }
  var pixels = [UInt8](repeating: 0, count: side * side * 4)
  let isDrawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
    guard
      let context = CGContext(
        data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else {
      return false
    }
    context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
    return true
  }
  guard isDrawn else {
    return nil
  }
  // Premultiplied sums divided by the alpha sum give the colour of the opaque part.
  let sums = stride(from: 0, to: pixels.count, by: 4).reduce(into: [0.0, 0.0, 0.0, 0.0]) { sums, index in
    for channel in 0..<4 {
      sums[channel] += Double(pixels[index + channel])
    }
  }
  guard sums[3] > 0 else {
    return nil
  }
  let color = NSColor(
    deviceRed: sums[0] / sums[3], green: sums[1] / sums[3], blue: sums[2] / sums[3], alpha: 1)
  return NSColor(
    deviceHue: color.hueComponent, saturation: min(1, color.saturationComponent * 1.6),
    brightness: color.brightnessComponent, alpha: 1)
}
