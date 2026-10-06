// AI-generated (Claude, Gridlock): per-cell header look, chosen from the palette button in a header.
import Foundation
import GridlockCore
import SwiftUI

/// The look of one cell header: a solid or a see-through background, and an optional tint.
struct HeaderStyle: Codable, Equatable {
  /// The tint names in menu order. Each maps to a system colour, so tints follow light and dark mode.
  /// `rainbow`, `gold`, and `silver` have no single colour; the header draws them as a moving gradient.
  static let tints = [
    "red", "orange", "yellow", "green", "mint", "teal", "blue", "indigo", "purple", "pink", "gray", "black",
    "rainbow", "gold", "silver",
  ]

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

  var tintColor: Color? {
    switch tint {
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

/// Header styles by cell, kept in user defaults. A cell without an entry uses the default style.
@MainActor
final class HeaderStyleStore {
  private static let key = "headerStyles"
  private var styles: [String: HeaderStyle]

  init() {
    styles =
      UserDefaults.standard.data(forKey: Self.key).flatMap {
        try? JSONDecoder().decode([String: HeaderStyle].self, from: $0)
      } ?? [:]
  }

  func style(of cell: CellRef) -> HeaderStyle {
    styles[Self.name(cell)] ?? HeaderStyle()
  }

  func set(_ style: HeaderStyle, for cell: CellRef) {
    styles[Self.name(cell)] = style == HeaderStyle() ? nil : style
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
