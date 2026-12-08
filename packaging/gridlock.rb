# Cask template for the personal tap. `scripts/release.sh` writes a copy with the version and the
# SHA-256 filled in to .build/release/gridlock.rb. Copy that file to Casks/gridlock.rb in the tap.
cask "gridlock" do
  version "0.0.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/gusfune/gridlock/releases/download/v#{version}/Gridlock-#{version}.zip"
  name "Gridlock"
  desc "Tiling window manager with fixed grids, home cells, and tabbed cells"
  homepage "https://github.com/gusfune/gridlock"

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: ">= :sonoma"

  app "Gridlock.app"

  uninstall quit: "com.duckrubberduck.gridlock"

  zap trash: [
    "~/.config/gridlock",
    "~/Library/Application Support/Gridlock",
    "~/Library/Caches/com.duckrubberduck.gridlock",
    "~/Library/Logs/Gridlock",
    "~/Library/Preferences/com.duckrubberduck.gridlock.plist",
  ]
end
