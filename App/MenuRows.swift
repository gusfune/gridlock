// AI-generated (Claude, OmniWM comparison follow-up): menu rows with an SF Symbol and a switch, in
// the style of the OmniWM menu-bar menu. A switch row keeps the menu open, so several settings change
// in one visit.
import AppKit

/// A menu item that shows `symbol`, `title`, and a switch. `onChange` gets the new switch state.
///
/// - Parameters:
///   - title: The row text. It is also the accessibility label of the switch.
///   - symbol: An SF Symbol name.
///   - isOn: The current state.
///   - onChange: Called on the main actor after the user flips the switch or clicks the row.
@MainActor
func toggleRow(
  _ title: String, symbol: String, isOn: Bool, onChange: @escaping @MainActor (Bool) -> Void
) -> NSMenuItem {
  let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
  item.view = ToggleRowView(title: title, symbol: symbol, isOn: isOn, onChange: onChange)
  return item
}

/// Gives `item` an SF Symbol image and returns it, for plain action rows.
@MainActor
func withSymbol(_ item: NSMenuItem, _ symbol: String) -> NSMenuItem {
  item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
  return item
}

/// The content of a `toggleRow`. A click anywhere on the row flips the switch.
@MainActor
private final class ToggleRowView: NSView {
  /// Matches the inset of standard menu items, so icons line up with `withSymbol` rows.
  private static let leading: CGFloat = 14
  private static let size = NSSize(width: 280, height: 28)
  private let toggle = NSSwitch()
  private let onChange: @MainActor (Bool) -> Void

  init(title: String, symbol: String, isOn: Bool, onChange: @escaping @MainActor (Bool) -> Void) {
    self.onChange = onChange
    super.init(frame: NSRect(origin: .zero, size: Self.size))
    let icon = NSImageView(
      image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
    icon.contentTintColor = .secondaryLabelColor
    icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
    let label = NSTextField(labelWithString: title)
    label.font = .menuFont(ofSize: 0)
    label.lineBreakMode = .byTruncatingTail
    toggle.controlSize = .mini
    toggle.state = isOn ? .on : .off
    toggle.target = self
    toggle.action = #selector(switched)
    toggle.setAccessibilityLabel(title)
    let stack = NSStackView(views: [icon, label, NSView(), toggle])
    stack.orientation = .horizontal
    stack.spacing = 8
    stack.edgeInsets = NSEdgeInsets(top: 0, left: Self.leading, bottom: 0, right: Self.leading)
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor),
      stack.topAnchor.constraint(equalTo: topAnchor),
      stack.bottomAnchor.constraint(equalTo: bottomAnchor),
      icon.widthAnchor.constraint(equalToConstant: 16),
    ])
    // The switch carries the meaning for VoiceOver, so the row itself is not a second element.
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  override func mouseUp(with event: NSEvent) {
    toggle.state = toggle.state == .on ? .off : .on
    switched()
  }

  @objc private func switched() {
    onChange(toggle.state == .on)
  }
}
