// AI-generated (Claude, Gridlock M2): command-line trigger for engine commands.
// Usage: swift scripts/probe.swift <command>
// Commands: dump, focus:<dir>, move:<dir>, swap:<dir>, split:<h|v>, expand:<h|v|zoom>
// where <dir> is left, right, up, or down.
import Foundation

let name = CommandLine.arguments.dropFirst().first ?? "dump"
DistributedNotificationCenter.default().postNotificationName(
  Notification.Name("com.duckrubberduck.gridlock.command"), object: name, userInfo: nil, deliverImmediately: true)
