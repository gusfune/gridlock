import CoreGraphics
import Foundation
import GridlockCore
import Testing

@testable import GridlockConfig

@Suite("Blueprint config")
struct BlueprintConfigTests {
  let main = Display(id: "M", frame: CGRect(x: 0, y: 0, width: 100, height: 100))

  @Test("a [[blueprint]] parses, expands @groups without duplicates, and comes first")
  func parses() throws {
    let config = try parseConfig(
      """
      [[blueprint]]
      name = "dev"
      summary = "mine"
      layout = "h(cell:code, cell:web)"
      slots = [
        "code = dev.zed.Zed, @editor",
        "web = company.thebrowser.Browser",
      ]
      """)
    let blueprint = try #require(config.blueprints.first)
    #expect(blueprint.name == "dev")
    #expect(blueprint.summary == "mine")
    #expect(blueprint.slots["code"] == appGroups["editor"])
    #expect(blueprint.slots["web"] == ["company.thebrowser.Browser"])
    #expect(config.blueprints.count == builtInBlueprints.count + 1)
  }

  @Test("a custom blueprint replaces the built-in of the same name")
  func replacesBuiltIn() throws {
    let config = try parseConfig("[[blueprint]]\nname = \"Focus\"\nlayout = \"cell:one\"")
    #expect(config.blueprints.filter { $0.name == "Focus" }.map(\.layout.cellIDs) == [["one"]])
    #expect(config.blueprints.count == builtInBlueprints.count)
    #expect(Config.defaults.blueprints == builtInBlueprints)
  }

  @Test(
    "invalid blueprints name the table and the problem",
    arguments: [
      ("layout = \"cell:a\"", "needs a name"),
      ("name = \"x\"", "needs a layout"),
      ("name = \"x\"\nlayout = \"cell:a\"\nslots = [\"b = app\"]", "slot cell \"b\" does not exist"),
      ("name = \"x\"\nlayout = \"cell:a\"\nslots = [\"a = one\", \"a = two\"]", "cell \"a\" has two slots"),
      ("name = \"x\"\nlayout = \"cell:a\"\nslots = [\"a = @nope\"]", "unknown app group \"@nope\""),
      ("name = \"x\"\nlayout = \"cell:a\"\nslots = [\"a\"]", "must look like"),
      ("name = \"x\"\nlayout = \"cell:a\"\nslots = [\"a = one,\"]", "has an empty app"),
      ("name = \"x\"\nlayout = \"cell:a\"\nextra = 1", "unknown key \"extra\""),
    ])
  func invalid(body: String, message: String) {
    #expect {
      try parseConfig("[[blueprint]]\n\(body)")
    } throws: { error in
      let text = (error as? ConfigError)?.message ?? ""
      return text.hasPrefix("blueprint 1: ") && text.contains(message)
    }
  }

  @Test("a name used twice is an error")
  func duplicate() {
    #expect(throws: ConfigError.self) {
      try parseConfig(
        "[[blueprint]]\nname = \"x\"\nlayout = \"cell:a\"\n[[blueprint]]\nname = \"x\"\nlayout = \"cell:b\"")
    }
  }

  @Test("blueprint slots save with the layout and come back in the plan")
  func savedSlots() throws {
    let config = try parseConfig("")
    let focus = try #require(config.blueprints.first { $0.name == "Focus" })
    let state = reduce(
      State(
        settings: config.settings, displays: [main],
        workspaces: planWorkspaces(config, displays: [main], overrides: [:], edition: .pro).workspaces,
        rules: []),
      .applyLayout(workspace: "1", layout: focus.layout, slots: focus.slots, placements: [:])
    ).0
    let overrides = layoutOverrides(of: state, config: config)
    #expect(overrides["1"]?.slots == focus.slots)
    let data = try JSONEncoder().encode(overrides)
    let decoded = try JSONDecoder().decode([String: StoredLayout].self, from: data)
    let plan = planWorkspaces(config, displays: [main], overrides: decoded, edition: .pro)
    #expect(plan.workspaces[0].layout == focus.layout)
    #expect(plan.workspaces[0].slots == focus.slots)
  }

  @Test("a stored layout from before blueprints decodes with no slots")
  func oldFile() throws {
    let json = Data(#"{"base": "cell:a", "layout": "cell:a", "tabs": ["a"]}"#.utf8)
    let stored = try JSONDecoder().decode(StoredLayout.self, from: json)
    #expect(stored.slots == nil)
  }
}
