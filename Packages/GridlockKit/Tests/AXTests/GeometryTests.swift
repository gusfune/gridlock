import CoreGraphics
import Testing

@testable import GridlockAX

@Suite("flipVertical")
struct GeometryTests {
  @Test("converts an AX rect at the top of the primary display to AppKit space")
  func topOfPrimary() {
    let ax = CGRect(x: 0, y: 25, width: 800, height: 600)
    let cocoa = flipVertical(ax, primaryHeight: 1000)
    #expect(cocoa == CGRect(x: 0, y: 375, width: 800, height: 600))
  }

  @Test("is its own inverse")
  func roundTrip() {
    let rect = CGRect(x: -1920, y: -300, width: 1920, height: 1080)
    #expect(flipVertical(flipVertical(rect, primaryHeight: 1117), primaryHeight: 1117) == rect)
  }

  @Test("handles a display above the primary display (negative AX y)")
  func displayAbove() {
    let ax = CGRect(x: 0, y: -1440, width: 2560, height: 1440)
    #expect(flipVertical(ax, primaryHeight: 1117) == CGRect(x: 0, y: 1117, width: 2560, height: 1440))
  }
}
