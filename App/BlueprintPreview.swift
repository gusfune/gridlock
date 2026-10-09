// AI-generated (Claude, Gridlock M9): a small drawing of a blueprint layout for onboarding.
import GridlockCore
import SwiftUI

/// Draws the cells of a layout as rounded boxes with their names, in a 16:10 frame.
struct BlueprintPreview: View {
  let layout: GridlockCore.Layout
  var isSelected = false

  var body: some View {
    GeometryReader { geometry in
      let frames = LayoutFrames(
        layout: layout, display: CGRect(origin: .zero, size: geometry.size),
        settings: FrameSettings(gap: 3, headerHeight: 0))
      ZStack(alignment: .topLeading) {
        ForEach(layout.cellIDs, id: \.self) { id in
          if let rect = frames.cells[id]?.cell {
            RoundedRectangle(cornerRadius: 3)
              .fill(isSelected ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.18))
              .overlay(
                Text(layout.name(of: id) ?? id)
                  .font(.system(size: 9))
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
                  .minimumScaleFactor(0.7)
                  .padding(2)
              )
              .frame(width: rect.width, height: rect.height)
              .offset(x: rect.minX, y: rect.minY)
          }
        }
      }
    }
    .aspectRatio(16 / 10, contentMode: .fit)
    .accessibilityHidden(true)
  }
}
