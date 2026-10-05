// AI-generated (Claude, Gridlock M5): parking corners for hidden workspaces (PLAN.md "Workspaces").
import CoreGraphics

/// The display corner where hidden windows park, with a 1 pt sliver left on the display.
public enum ParkingCorner: Sendable, Equatable {
  case bottomRight, bottomLeft
}

/// Returns the first safe corner of `display`: bottom-right, then bottom-left.
///
/// A corner is safe when a parked window as big as the display does not intersect another
/// display. So every window size is safe. `nil` means an unsupported display arrangement, and
/// hidden windows on that display are minimized.
public func parkingCorner(of display: Display, among displays: some Collection<Display>) -> ParkingCorner? {
  let others = displays.filter { $0.id != display.id }.map(\.frame)
  return [ParkingCorner.bottomRight, .bottomLeft].first { corner in
    let parked = parkedFrame(size: display.frame.size, display: display.frame, corner: corner)
    return !others.contains { $0.intersects(parked) }
  }
}

/// The frame of a parked window of `size`. Its top-left or top-right point stays 1 pt inside the
/// bottom corner of `display`, so a user can pull the window back if Gridlock cannot. macOS lifts
/// the window until its title bar is on screen (about 32 pt), and the engine accepts that frame.
public func parkedFrame(size: CGSize, display: CGRect, corner: ParkingCorner) -> CGRect {
  let x = corner == .bottomRight ? display.maxX - 1 : display.minX - size.width + 1
  return CGRect(origin: CGPoint(x: x, y: display.maxY - 1), size: size)
}
