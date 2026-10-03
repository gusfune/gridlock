// AI-generated (Claude, Gridlock M0 spike): command-line trigger for spike probes.
// Usage: swift scripts/probe.swift <dump|spaces|new-tab|new-tab:<bundle-id>>
import Foundation

let name = CommandLine.arguments.dropFirst().first ?? "dump"
DistributedNotificationCenter.default().postNotificationName(
  Notification.Name("dev.gridlock.spike.probe"), object: name, userInfo: nil, deliverImmediately: true)
