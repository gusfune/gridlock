// AI-generated (Claude, Gridlock M10): which copy of `gridlock.toml` wins between this Mac and iCloud.
// Prompt: "create a reader for toml to iCloud, if they diverge, override with one (prompt the user
// which one to use)".

/// What the iCloud sync does with the two copies of `gridlock.toml`.
public enum ConfigSyncAction: Equatable, Sendable {
  /// The copies match, or neither exists.
  case none
  case copyToCloud
  case copyToLocal
  /// Both copies changed since the last sync. The user picks the one that wins.
  case ask
}

/// Compares the copies with `base`, the content of the last sync. The copy that still equals `base`
/// did not change, so the other copy wins. A deleted copy comes back from the other one.
public func configSyncAction(local: String?, cloud: String?, base: String?) -> ConfigSyncAction {
  switch (local, cloud) {
  case (nil, nil):
    return .none
  case (_, nil):
    return .copyToCloud
  case (nil, _):
    return .copyToLocal
  case (let local?, let cloud?) where local == cloud:
    return .none
  case (let local?, _) where local == base:
    return .copyToLocal
  case (_, let cloud?) where cloud == base:
    return .copyToCloud
  default:
    return .ask
  }
}
