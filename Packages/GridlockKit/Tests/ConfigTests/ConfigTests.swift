import CoreGraphics
import Foundation
import GridlockCore
import GridlockEngine
import Testing

@testable import GridlockConfig

@Suite("TOML")
struct TomlTests {
  @Test("reads keys, tables, arrays of tables, and every value type")
  func values() throws {
    let root = try parseToml(
      """
      # comment
      gap = 8            # trailing comment
      ratio = 0.5
      big = 1_000
      on = true
      name = "a \\"b\\""
      path = 'C:\\raw'
      apps = [
        "one",   # inside an array
        "two",
      ]
      [keys]
      "ctrl+alt+x" = "none"
      [[rule]]
      app = "x"
      [[rule]]
      app = "y"
      """)
    #expect(root["gap"] == .integer(8))
    #expect(root["ratio"] == .float(0.5))
    #expect(root["big"] == .integer(1000))
    #expect(root["on"] == .bool(true))
    #expect(root["name"] == .string("a \"b\""))
    #expect(root["path"] == .string("C:\\raw"))
    #expect(root["apps"] == .array([.string("one"), .string("two")]))
    #expect(root["keys"] == .table(["ctrl+alt+x": .string("none")]))
    #expect(root["rule"] == .array([.table(["app": .string("x")]), .table(["app": .string("y")])]))
  }

  @Test("reports the line of an error")
  func errors() {
    #expect(throws: TomlError(line: 2, message: "key \"a\" is set twice")) { try parseToml("a = 1\na = 2") }
    #expect(throws: TomlError(line: 1, message: "unterminated string")) { try parseToml("a = \"x") }
    #expect(throws: TomlError(line: 3, message: "invalid value \"nope\"")) { try parseToml("\n\nx = nope") }
    #expect(throws: TomlError(line: 1, message: "dotted keys are not supported")) { try parseToml("a.b = 1") }
    #expect(throws: TomlError(line: 1, message: "inline tables are not supported")) {
      try parseToml("a = {}")
    }
    #expect(throws: TomlError(line: 2, message: "table \"t\" is defined twice")) { try parseToml("[t]\n[t]") }
    #expect(throws: TomlError(line: 1, message: "unexpected text after value")) { try parseToml("a = 1 2") }
  }
}

@Suite("Config")
struct ConfigTests {
  @Test("an empty file gives the defaults")
  func defaults() throws {
    let config = try parseConfig("")
    #expect(config.settings == FrameSettings(gap: 8, headerHeight: 24))
    #expect(config.layout == (try parseLayout(defaultLayoutSource)))
    #expect(config.workspacesPerDisplay == 3)
    #expect(config.workspaces.isEmpty)
    #expect(config.managedApps == nil)
    #expect(config.keymap.count == 52)
  }

  @Test("reads the PLAN.md sketch with workspaces, rules, and keys")
  func sketch() throws {
    let config = try parseConfig(
      """
      gap = 4
      header-height = 20.5
      managed-apps = ["dev.zed.Zed"]

      [keys]
      "ctrl+alt+tab" = "none"

      [[workspace]]
      name = "dev"
      layout = "h(0.6, cell:code, v(0.5, cell:web, cell:chat))"

      [[workspace]]
      name = "mail"
      display = 2

      [[rule]]
      app = "dev.zed.Zed"
      workspace = "dev"
      cell = "code"

      [[rule]]
      app = "com.tinyspeck.slackmacgap"
      cell = "chat"

      [[rule]]
      app = "com.apple.systempreferences"
      float = true

      [[rule]]
      app = "com.mitchellh.ghostty"
      scratchpad = true
      """)
    #expect(config.settings == FrameSettings(gap: 4, headerHeight: 20.5))
    #expect(config.managedApps == ["dev.zed.Zed"])
    #expect(config.keymap.count == 51)
    #expect(config.workspaces.map(\.name) == ["dev", "mail"])
    #expect(config.workspaces[0].display == .main)
    #expect(config.workspaces[1].display == .position(2))
    #expect(config.workspaces[1].layout == config.layout)
    #expect(
      config.rules.map(\.target) == [
        .cell(workspace: "dev", cell: "code"), .cell(workspace: nil, cell: "chat"), .float, .scratchpad,
      ])
  }

  @Test("rejects bad values with the table and key in the message")
  func invalid() {
    let cases: [(String, String)] = [
      ("gap = \"8\"", "gridlock.toml: \"gap\" must be a number"),
      ("gap = 500", "gridlock.toml: \"gap\" must be from 0 to 200"),
      ("mod = \"alt\"", "gridlock.toml: unknown key \"mod\""),
      ("layout = \"h(cell:a)\"", "gridlock.toml: layout: a split needs at least 2 children (at character 0)"),
      ("[[workspace]]\nname = \"a\"\n[[workspace]]\nname = \"a\"", "workspace 2: name \"a\" is used twice"),
      (
        "[[workspace]]\nname = \"a\"\ndisplay = 0",
        "workspace 1: \"display\" must be \"main\" or a display position from 1 (left to right)"
      ),
      ("[[rule]]\napp = \"x\"", "rule 1: needs a cell, float = true, or scratchpad = true"),
      ("[[rule]]\napp = \"x\"\ncell = \"nope\"", "rule 1: cell \"nope\" does not exist"),
      (
        "[[rule]]\napp = \"x\"\nfloat = true\ncell = \"main\"",
        "rule 1: a float or scratchpad rule takes no cell or workspace"
      ),
      (
        "[[rule]]\napp = \"x\"\nscratchpad = true\nworkspace = \"a\"",
        "rule 1: a float or scratchpad rule takes no cell or workspace"
      ),
      (
        "[[rule]]\napp = \"x\"\nfloat = true\nscratchpad = true",
        "rule 1: a rule takes float or scratchpad, not both"
      ),
      (
        "[[workspace]]\nname = \"a\"\n[[rule]]\napp = \"x\"\nworkspace = \"b\"\ncell = \"main\"",
        "rule 1: workspace \"b\" does not exist"
      ),
      (
        "[[rule]]\napp = \"x\"\ntitle = \"(\"\ncell = \"main\"",
        "rule 1: title \"(\" is not a valid regular expression"
      ),
      ("[[rule]]\napp = \"x\"\ncell = \"main\"\nwhen = 1", "rule 1: unknown key \"when\""),
      ("[keys]\n\"ctrl+alt+x\" = \"fly\"", "keys: invalidCommand(chord: \"ctrl+alt+x\", command: \"fly\")"),
      ("a = ", "line 1: expected a value"),
    ]
    for (text, message) in cases {
      #expect(throws: ConfigError(message: message), "\(text)") { try parseConfig(text) }
    }
  }
}

@Suite("Workspace plan")
struct WorkspacePlanTests {
  let left = Display(id: "L", frame: CGRect(x: -100, y: 0, width: 100, height: 100))
  let main = Display(id: "M", frame: CGRect(x: 0, y: 0, width: 100, height: 100))

  @Test("generated workspaces are numbered across displays")
  func generated() throws {
    let config = try parseConfig("workspaces-per-display = 2")
    let plan = planWorkspaces(config, displays: [main, left], overrides: [:], edition: .pro)
    #expect(plan.workspaces.map(\.name) == ["1", "2", "3", "4"])
    #expect(plan.workspaces.map(\.display) == ["M", "M", "L", "L"])
    #expect(
      addedWorkspaces(config, displays: [left], startingAt: 5, edition: .pro).workspaces.map(\.name) == [
        "5", "6",
      ])
  }

  @Test("configured workspaces go to their display position, else to the main display")
  func positions() throws {
    let config = try parseConfig(
      "[[workspace]]\nname = \"a\"\ndisplay = 1\n[[workspace]]\nname = \"b\"\n[[workspace]]\nname = \"c\"\ndisplay = 3"
    )
    let plan = planWorkspaces(config, displays: [main, left], overrides: [:], edition: .pro)
    #expect(plan.workspaces.map(\.display) == ["L", "M", "M"])
    #expect(addedWorkspaces(config, displays: [left], startingAt: 4, edition: .pro).workspaces.isEmpty)
  }

  @Test("a saved edit wins while its base matches, and is dropped when the TOML layout changed")
  func overrides() throws {
    let config = try parseConfig("")
    let split = "h(0.6, h(0.5, cell:main, cell:main-2), cell:side)"
    let current = StoredLayout(base: config.layout.dsl, layout: split)
    let stale = StoredLayout(base: "h(0.5, cell:main, cell:side)", layout: split)
    let plan = planWorkspaces(config, displays: [main], overrides: ["1": current, "2": stale], edition: .pro)
    #expect(plan.workspaces[0].layout == (try parseLayout(split)))
    #expect(plan.workspaces[1].layout == config.layout)
    #expect(plan.droppedOverrides == ["2"])
  }

  @Test("overrides list only edited workspaces, and the DSL reads back to the same tree")
  func savedEdits() throws {
    let config = try parseConfig("")
    var state = State(
      settings: config.settings, displays: [main],
      workspaces: planWorkspaces(config, displays: [main], overrides: [:], edition: .pro).workspaces,
      rules: [])
    #expect(layoutOverrides(of: state, config: config).isEmpty)
    state = reduce(state, .split(.vertical)).0
    let overrides = layoutOverrides(of: state, config: config)
    #expect(Array(overrides.keys) == ["1"])
    #expect(try parseLayout(overrides["1"]!.layout) == state.workspaces[0].layout)
    #expect(overrides["1"]!.base == "h(0.6, cell:main, cell:side)")
  }

  @Test("tab toggles save with the layout and come back in the plan")
  func savedTabs() throws {
    let config = try parseConfig("")
    let state = reduce(
      State(
        settings: config.settings, displays: [main],
        workspaces: planWorkspaces(config, displays: [main], overrides: [:], edition: .pro).workspaces,
        rules: []),
      .toggleTabs
    ).0
    let overrides = layoutOverrides(of: state, config: config)
    #expect(overrides["1"]?.tabs == ["main"])
    #expect(overrides["1"]?.layout == config.layout.dsl)
    let plan = planWorkspaces(config, displays: [main], overrides: overrides, edition: .pro)
    #expect(plan.workspaces[0].tabbedCells == ["main"])
    #expect(plan.workspaces[1].tabbedCells.isEmpty)
  }

  @Test("a fixed layout saves and comes back in the plan, also when the layout edit is dropped")
  func savedFixedLayout() throws {
    let config = try parseConfig("")
    let state = reduce(
      State(
        settings: config.settings, displays: [main],
        workspaces: planWorkspaces(config, displays: [main], overrides: [:], edition: .pro).workspaces,
        rules: []),
      .setFixedLayout(workspace: "1", isOn: true)
    ).0
    let overrides = layoutOverrides(of: state, config: config)
    #expect(overrides["1"]?.fixed == true && overrides["2"] == nil)
    let data = try JSONEncoder().encode(overrides)
    let decoded = try JSONDecoder().decode([String: StoredLayout].self, from: data)
    #expect(
      planWorkspaces(config, displays: [main], overrides: decoded, edition: .pro).workspaces[0].isFixedLayout)
    let other = try parseConfig(#"layout = "cell:solo""#)
    let plan = planWorkspaces(other, displays: [main], overrides: decoded, edition: .pro)
    #expect(plan.droppedOverrides == ["1"] && plan.workspaces[0].isFixedLayout)
  }
}

@Suite("Edition gating")
struct EditionPlanTests {
  let left = Display(id: "L", frame: CGRect(x: -100, y: 0, width: 100, height: 100))
  let main = Display(id: "M", frame: CGRect(x: 0, y: 0, width: 100, height: 100))

  @Test("free plans one workspace on the main display")
  func freeGenerated() throws {
    let config = try parseConfig("workspaces-per-display = 3")
    let plan = planWorkspaces(config, displays: [main, left], overrides: [:], edition: .free)
    #expect(plan.workspaces.map(\.name) == ["1"])
    #expect(plan.workspaces.map(\.display) == ["M"])
    #expect(addedWorkspaces(config, displays: [left], startingAt: 2, edition: .free).workspaces.isEmpty)
  }

  @Test("free keeps the first workspace table and puts it on the main display")
  func freeTables() throws {
    let config = try parseConfig("[[workspace]]\nname = \"a\"\ndisplay = 2\n[[workspace]]\nname = \"b\"")
    let plan = planWorkspaces(config, displays: [main, left], overrides: [:], edition: .free)
    #expect(plan.workspaces.map(\.name) == ["a"])
    #expect(plan.workspaces.map(\.display) == ["M"])
  }

  @Test("free follows a new main display")
  func freeNewMain() throws {
    let config = try parseConfig("")
    let plan = planWorkspaces(config, displays: [left, main], overrides: [:], edition: .free)
    #expect(plan.workspaces.map(\.display) == ["L"])
  }

  @Test("partition keeps the planned names live and archives the rest")
  func partition() throws {
    let edit = StoredLayout(base: "cell:a", layout: "h(cell:a, cell:b)")
    let (live, archived) = partitionOverrides(["1": edit, "2": edit, "5": edit], keeping: ["1"])
    #expect(Array(live.keys) == ["1"])
    #expect(Set(archived.keys) == ["2", "5"])
  }

  @Test("only planned workspaces consume archived edits")
  func consumed() throws {
    let config = try parseConfig("workspaces-per-display = 2")
    let edit = StoredLayout(base: config.layout.dsl, layout: "h(0.5, cell:main, cell:side)")
    let stale = StoredLayout(base: "cell:x", layout: "cell:y")
    let plan = planWorkspaces(
      config, displays: [main], overrides: ["2": edit, "1": stale, "4": edit], edition: .pro)
    #expect(plan.consumedOverrides == ["1", "2"])
    let added = addedWorkspaces(
      config, displays: [left], startingAt: 3, overrides: ["4": edit], edition: .pro)
    #expect(added.consumedOverrides == ["4"])
    #expect(added.workspaces[1].layout == (try parseLayout(edit.layout)))
  }

  @Test("a state file without the archive still decodes")
  func oldStateFile() throws {
    var file = try JSONDecoder().decode(StateFile.self, from: Data(#"{"session": 1}"#.utf8))
    #expect(file.setup("main").gatedLayoutOverrides.isEmpty)
  }

  @Test("a top-level archive from before per-setup state goes to the first setup")
  func legacyArchive() throws {
    let data = Data(#"{"session": 1, "gatedLayoutOverrides": {"2": {"base": "a", "layout": "b"}}}"#.utf8)
    var file = try JSONDecoder().decode(StateFile.self, from: data)
    #expect(file.setup("main").gatedLayoutOverrides == ["2": StoredLayout(base: "a", layout: "b")])
    #expect(file.setup("other").gatedLayoutOverrides.isEmpty)
  }
}

@Suite("Restore hints")
struct RestoreHintTests {
  func hint(_ window: WindowID, title: String, order: Int, pid: Int32 = 10, bundleID: String = "app")
    -> RestoreHint
  {
    RestoreHint(
      window: window, pid: pid, processStart: 100, bundleID: bundleID, title: title, order: order,
      cell: CellRef(workspace: "1", cell: "c\(window)"))
  }

  func live(
    _ id: WindowID, title: String, order: Int, pid: Int32 = 10, start: Double? = 100, bundleID: String = "app"
  )
    -> WindowIdentity
  {
    WindowIdentity(id: id, pid: pid, processStart: start, bundleID: bundleID, title: title, order: order)
  }

  @Test("an exact ID match needs the same session, process, bundle ID, and title")
  func exact() {
    let hints = [hint(1, title: "Doc", order: 0), hint(2, title: "Doc", order: 1)]
    #expect(matchHint(live(2, title: "Doc", order: 1), in: hints, isSameSession: true) == 1)
    // Stale records: another boot, a restarted process, a reused pid, another app.
    #expect(matchHint(live(2, title: "Doc", order: 5), in: hints, isSameSession: false) == nil)
    #expect(matchHint(live(2, title: "Doc", order: 5, start: 200), in: hints, isSameSession: true) == nil)
    #expect(matchHint(live(2, title: "Doc", order: 5, pid: 11), in: hints, isSameSession: true) == nil)
    #expect(
      matchHint(live(2, title: "Doc", order: 1, bundleID: "other"), in: hints, isSameSession: true) == nil)
  }

  @Test("a unique title matches after an app relaunch, even with another ID")
  func title() {
    let hints = [hint(1, title: "A", order: 0), hint(2, title: "B", order: 1)]
    #expect(
      matchHint(live(9, title: "B", order: 0, pid: 20, start: 300), in: hints, isSameSession: false) == 1)
  }

  @Test("duplicate titles fall back to the creation order, and a tie places nothing")
  func duplicates() {
    let hints = [hint(1, title: "Untitled", order: 0), hint(2, title: "Untitled", order: 1)]
    #expect(matchHint(live(8, title: "Untitled", order: 1, start: 300), in: hints, isSameSession: true) == 1)
    #expect(
      matchHint(live(8, title: "Untitled", order: 4, start: 300), in: hints, isSameSession: true) == nil)
  }

  @Test("a changed title matches by creation order among all hints of the app")
  func changedTitle() {
    let hints = [hint(1, title: "Old", order: 0), hint(2, title: "Other", order: 1)]
    #expect(matchHint(live(5, title: "New", order: 0, start: 300), in: hints, isSameSession: true) == 0)
    #expect(
      matchHint(live(5, title: "New", order: 0, bundleID: "none"), in: hints, isSameSession: true) == nil)
  }

  @Test("state.json from M5 decodes with empty M6 keys")
  func oldFile() throws {
    let data = Data(#"{"session": 12.5, "hidden": []}"#.utf8)
    let file = try JSONDecoder().decode(StateFile.self, from: data)
    #expect(file == StateFile(session: 12.5))
    var full = StateFile(session: 1)
    full.setups["A+B"] = SetupState(
      layoutOverrides: ["1": StoredLayout(base: "a", layout: "b")], hints: [hint(1, title: "A", order: 0)],
      activeWorkspaces: ["2", "1"],
      appUse: ["1": AppUse(workspace: ["a": 2], cells: ["code": ["a": 1]])],
      keptCells: ["a": RestoreTarget(cell: CellRef(workspace: "1", cell: "code"), center: .zero)])
    #expect(try JSONDecoder().decode(StateFile.self, from: JSONEncoder().encode(full)) == full)
  }

  @Test("Recently seen here lists the cell, then the workspace: counts first, then saved windows")
  func recentAppsOrder() {
    let code = CellRef(workspace: "dev", cell: "code")
    let use = AppUse(
      workspace: ["a": 1, "b": 5, "c": 5, "d": 9, "e": 3],
      cells: ["code": ["a": 1, "e": 3], "chat": ["d": 9]])
    let seen = { (app: String, cell: CellRef) in
      RestoreHint(window: 1, pid: 1, processStart: 0, bundleID: app, title: "", order: 0, cell: cell)
    }
    let hints = [
      seen("x", CellRef(workspace: "dev", cell: "old")), seen("e", code), seen("y", code),
      seen("z", CellRef(workspace: "mail", cell: "code")),
    ]
    #expect(
      recentlySeen(in: code, use: use, hints: hints, excluding: []) == ["e", "a", "y", "d", "b", "c", "x"])
    #expect(recentlySeen(in: code, use: use, hints: [], excluding: ["e", "d"]) == ["a", "b", "c"])
    #expect(recentlySeen(in: code, use: AppUse(), hints: hints, excluding: ["y"]) == ["e", "x"])
  }

  @Test("a pinned or hidden app leaves Recently seen here in its cell only, until unpin or reset")
  func pinAndHide() throws {
    var use = AppUse(workspace: ["a": 3, "b": 2, "c": 1])
    let recent = { (use: AppUse, cell: String) in
      recentlySeen(in: CellRef(workspace: "dev", cell: cell), use: use, hints: [], excluding: [])
    }
    use.pin("a", in: "code")
    use.hide("b", in: "code")
    #expect(recent(use, "code") == ["c"])
    #expect(recent(use, "chat") == ["a", "b", "c"])
    #expect(try JSONDecoder().decode(AppUse.self, from: JSONEncoder().encode(use)) == use)
    use.record("b", in: "code", cellIDs: ["code"])
    #expect(recent(use, "code") == ["c"])
    use.resetHidden(in: "code")
    use.unpin("a", in: "code")
    #expect(recent(use, "code") == ["b", "a", "c"])
  }

  @Test("the newest pin is first, and the oldest pin above the limit is dropped")
  func pinOrder() {
    var use = AppUse()
    for app in ["a", "b", "c", "a", "d"] {
      use.pin(app, in: "code")
    }
    #expect(use.pinned["code"] == ["d", "a", "c"])
  }

  @Test("app use from before pins decodes with no pins")
  func useWithoutPins() throws {
    let data = Data(#"{"workspace": {"a": 1}, "cells": {"code": {"a": 1}}}"#.utf8)
    #expect(
      try JSONDecoder().decode(AppUse.self, from: data)
        == AppUse(workspace: ["a": 1], cells: ["code": ["a": 1]]))
  }

  @Test("a recorded use counts for the cell and the workspace, and drops cells that are gone")
  func recordUse() {
    var use = AppUse(workspace: ["a": 1], cells: ["old": ["a": 1]])
    use.record("a", in: "code", cellIDs: ["code", "chat"])
    #expect(use == AppUse(workspace: ["a": 2], cells: ["code": ["a": 1]]))
  }

  @Test("a file from before per-setup state gives its layouts to the first setup asked for")
  func legacySetup() throws {
    let data = Data(
      #"{"session": 1, "layoutOverrides": {"1": {"base": "a", "layout": "b"}}, "activeWorkspaces": ["1"]}"#
        .utf8)
    var file = try JSONDecoder().decode(StateFile.self, from: data)
    let first = file.setup("laptop")
    #expect(first.layoutOverrides == ["1": StoredLayout(base: "a", layout: "b")])
    #expect(first.activeWorkspaces == ["1"])
    #expect(file.setup("monitor") == SetupState())
    let saved = try JSONDecoder().decode(StateFile.self, from: JSONEncoder().encode(file))
    #expect(saved.setups["laptop"] == first && saved.legacy == nil)
  }

  @Test("the setup key starts with the main display and sorts the others")
  func setupKeys() {
    let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
    let displays = [
      Display(id: "M", frame: frame), Display(id: "Z", frame: frame), Display(id: "B", frame: frame),
    ]
    #expect(setupKey(displays) == "M+B+Z")
    #expect(setupKey(Array(displays.prefix(1))) == "M")
    #expect(setupOrder(displays).map(\.id) == ["M", "B", "Z"])
  }
}

@Suite("settingTopLevelKey")
struct TomlEditTests {
  @Test("a string array round-trips through the parser, and ignored apps are not managed")
  func ignoredApps() throws {
    let value = tomlStringArray(["net.whatsapp.WhatsApp", "odd\"name"])
    let config = try parseConfig(settingTopLevelKey("", key: "ignored-apps", value: value))
    #expect(config.ignoredApps == ["net.whatsapp.WhatsApp", "odd\"name"])
    #expect(!config.manages("net.whatsapp.WhatsApp"))
    #expect(config.manages("com.apple.TextEdit"))
  }

  @Test("a ratio change of the base layout carries into saved edits")
  func rebase() throws {
    let old = try parseLayout("h(0.6, cell:main, cell:side)")
    let new = try parseLayout("h(0.75, cell:main, cell:side)")
    let edited = StoredLayout(base: old.dsl, layout: "h(0.6, cell:main, v(cell:side, cell:side-2))")
    let other = StoredLayout(base: old.dsl, layout: "v(cell:main, cell:side)")
    let result = rebasedOverrides(["1": edited, "2": other], from: old, to: new)
    #expect(
      result["1"]
        == StoredLayout(
          base: new.dsl, layout: try parseLayout("h(0.75, cell:main, v(cell:side, cell:side-2))").dsl))
    #expect(result["2"] == other)
    #expect(
      rebasedOverrides(["1": edited], from: old, to: try parseLayout("v(cell:main, cell:side)"))["1"]
        == edited)
  }

  @Test("replaces a top-level key, keeps other lines, and leaves tables alone")
  func replaces() throws {
    let text = "# top\ngap = 8   # space\ngapless = 1\n\n[keys]\ngap = 3\n"
    let edited = settingTopLevelKey(text, key: "gap", value: "4")
    #expect(edited == "# top\ngap = 4\ngapless = 1\n\n[keys]\ngap = 3\n")
  }

  @Test("adds a missing key at the start, and the result parses")
  func adds() throws {
    let text = "header-height = 24\n\n[[rule]]\napp = \"a\"\nfloat = true\n"
    let edited = settingTopLevelKey(text, key: "rounded-corners", value: "false")
    #expect(edited.hasPrefix("rounded-corners = false\nheader-height = 24\n"))
    #expect(try parseConfig(edited).roundedCorners == false)
    #expect(try parseConfig("").roundedCorners)
  }

  @Test("reads split-browser-tabs, on by default")
  func splitBrowserTabs() throws {
    #expect(try parseConfig("").splitBrowserTabs)
    #expect(try parseConfig("split-browser-tabs = false\n").splitBrowserTabs == false)
    #expect(throws: ConfigError.self) { try parseConfig("split-browser-tabs = 1\n") }
  }

  @Test("reads snap-to-cursor, off by default")
  func snapToCursor() throws {
    #expect(try parseConfig("").snapsToCursor == false)
    #expect(try parseConfig("snap-to-cursor = true\n").snapsToCursor)
    #expect(throws: ConfigError.self) { try parseConfig("snap-to-cursor = 1\n") }
  }
}

@Suite("replacingTable and editingKeys")
struct KeysEditTests {
  @Test("adds a table at the end when the file has none")
  func addsTable() throws {
    let edited = replacingTable("gap = 4\n", name: "keys", entries: ["ctrl+alt+x": "none"])
    #expect(edited == "gap = 4\n\n[keys]\n\"ctrl+alt+x\" = \"none\"\n")
    #expect(try parseConfig(edited).keyOverrides == ["ctrl+alt+x": "none"])
    #expect(replacingTable("gap = 4\n", name: "keys", entries: [:]) == "gap = 4\n")
  }

  @Test("replaces a table in the middle and keeps the tables after it")
  func middle() throws {
    let text = "gap = 4\n[keys]\n# old\n\"ctrl+alt+x\" = \"none\"\n\n[[rule]]\napp = \"a\"\nfloat = true\n"
    let edited = replacingTable(text, name: "keys", entries: ["ctrl+cmd+\\": "split:h"])
    #expect(
      edited == "gap = 4\n[keys]\n\"ctrl+cmd+\\\\\" = \"split:h\"\n\n[[rule]]\napp = \"a\"\nfloat = true\n")
    let config = try parseConfig(edited)
    #expect(config.keyOverrides == ["ctrl+cmd+\\": "split:h"])
    #expect(config.rules.count == 1)
    #expect(replacingTable(edited, name: "keys", entries: ["ctrl+cmd+\\": "split:h"]) == edited)
  }

  @Test("empty entries remove the table, also at the end of the file")
  func removes() throws {
    let text = "gap = 4\n\n[keys]\n\"ctrl+alt+x\" = \"none\"\n"
    let edited = replacingTable(text, name: "keys", entries: [:])
    #expect(edited == "gap = 4\n\n")
    #expect(try parseConfig(edited).keyOverrides.isEmpty)
  }

  @Test("editingKeys keeps the overrides on disk and rejects an invalid file")
  func editing() throws {
    let text = "[keys]\n\"ctrl+cmd+z\" = \"expand:zoom\"\n"
    let edited = try editingKeys(text) {
      $0.merging(["ctrl+alt+up": "none", "ctrl+cmd+up": "move:up"]) { _, new in new }
    }
    #expect(
      try parseConfig(edited).keyOverrides == [
        "ctrl+cmd+z": "expand:zoom", "ctrl+alt+up": "none", "ctrl+cmd+up": "move:up",
      ])
    #expect(throws: ConfigError.self) { try editingKeys("gap = \"x\"\n") { $0 } }
  }
}

@Suite("Workspaces mode")
struct WorkspacesModeTests {
  let left = Display(id: "L", frame: CGRect(x: -100, y: 0, width: 100, height: 100))
  let main = Display(id: "M", frame: CGRect(x: 0, y: 0, width: 100, height: 100))

  @Test("defaults to spaces, reads parked, and rejects other values")
  func parse() throws {
    #expect(try parseConfig("").workspacesMode == .spaces)
    #expect(try parseConfig("workspaces = \"parked\"").workspacesMode == .parked)
    #expect(throws: ConfigError.self) { try parseConfig("workspaces = \"tiled\"") }
  }

  @Test("Space counts set the generated workspaces per display, and tables keep their names")
  func counts() throws {
    let config = try parseConfig("workspaces-per-display = 2")
    let plan = planWorkspaces(
      config, displays: [main, left], overrides: [:], edition: .pro, spaceCounts: ["M": 3, "L": 1])
    #expect(plan.workspaces.map(\.name) == ["1", "2", "3", "4"])
    #expect(plan.workspaces.map(\.display) == ["M", "M", "M", "L"])
    let noSpaces = planWorkspaces(config, displays: [main], overrides: [:], edition: .pro, spaceCounts: [:])
    #expect(noSpaces.workspaces.map(\.name) == ["1"])
    let tables = try parseConfig(
      """
      [[workspace]]
      name = "dev"
      [[workspace]]
      name = "mail"
      """)
    let named = planWorkspaces(tables, displays: [main], overrides: [:], edition: .pro, spaceCounts: ["M": 1])
    #expect(named.workspaces.map(\.name) == ["dev", "mail"])
  }
}
