import Foundation
import Testing
@testable import KurodeckCore

// The schema is hand-written, so a new command, HUD item or key fails here until it's added.
struct SchemaTests {
    private let schema: [String: Any] = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/config.schema.json")
        return try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }()

    private func at(_ path: String) -> Any? {
        path.split(separator: ".").reduce(schema as Any?) { node, step in
            if let i = Int(step), let list = node as? [Any] { return list.indices.contains(i) ? list[i] : nil }
            return (node as? [String: Any])?[String(step)]
        }
    }

    private func properties(_ path: String) -> Set<String> {
        Set((at(path + ".properties") as? [String: Any] ?? [:]).keys)
    }

    private func strings(_ path: String) -> [String] { at(path) as? [String] ?? [] }

    private func matcher(_ pattern: String) throws -> (String) -> Bool {
        let re = try NSRegularExpression(pattern: pattern)
        return { re.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
    }

    private func fields(of value: Any) -> Set<String> {
        Set(Mirror(reflecting: value).children.compactMap(\.label))
    }

    private var commandBranches: [[String: Any]] { at("definitions.command.anyOf") as? [[String: Any]] ?? [] }

    private func schemaAccepts(command text: String) -> Bool {
        commandBranches.contains { branch in
            if let names = branch["enum"] as? [String] { return names.contains(text) }
            guard let pattern = branch["pattern"] as? String, let matches = try? matcher(pattern) else { return false }
            return matches(text)
        }
    }

    @Test func topLevelKeysMatchTheDecoder() {
        #expect(properties("") == Set(Config.CodingKeys.allCases.map(\.rawValue)).union(["$schema"]))
    }

    @Test func blockFieldsMatchTheirTypes() {
        #expect(properties("definitions.profile") == ProfileSpec.keys)
        #expect(properties("definitions.features") == Set(FeaturesSpec.names))
        #expect(properties("definitions.theme.anyOf.1") == ThemeSpec.keys)
        #expect(properties("definitions.hudItem.anyOf.1") == HudItem.keys)
        #expect(properties("definitions.hud") == fields(of: HudBlock()))
        #expect(properties("definitions.music") == MusicBlock.keys)
        #expect(properties("definitions.app") == fields(of: AppEntry(app: "")))
        #expect(properties("definitions.slot") == fields(of: Slot(screen: "")))
        #expect(properties("properties.rules.items") == fields(of: Rule(app: "", slot: "")))
        #expect(properties("properties.screenInsets.additionalProperties") == fields(of: Insets()))
    }

    @Test func listsMatchTheCode() throws {
        #expect(strings("definitions.hudItemName.enum") == HudItem.builtIns)
        #expect(strings("definitions.themeName.enum") == Palette.presetNames)
        #expect(Set(Palette.presetNames) == Set(Palette.presets.keys))
        #expect(strings("definitions.hud.properties.position.enum") == HudBlock.positions)
        #expect(strings("definitions.hudItem.anyOf.1.properties.tone.enum") == HudRow.Tone.allCases.map(\.rawValue))
        #expect(strings("definitions.layout.anyOf.0.enum") == LayoutSpec.presets)
        #expect(strings("definitions.layout.anyOf.1.properties.split.enum") == LayoutSpec.splits)
        #expect(properties("definitions.keyGroup") == Set(KeyNames.codes.keys))
    }

    @Test func regionsMatchTheLayouts() throws {
        var made: Set<String> = ["full"]
        for preset in LayoutSpec.presets { made.formUnion(try LayoutSpec.preset(preset).regions("").map(\.name)) }
        made.formUnion(try LayoutSpec.split("columns", ratio: nil, bottom: 0.25).regions("").map(\.name))
        made.formUnion(try LayoutSpec.split("rows", ratio: nil, bottom: nil).regions("").map(\.name))
        let regions = (at("definitions.region.anyOf") as? [[String: Any]])?.first?["enum"] as? [String] ?? []
        #expect(Set(regions) == made)
    }

    @Test func modifierGroupsMatchTheAliases() throws {
        let matches = try matcher(try #require(at("properties.keys.propertyNames.pattern") as? String))
        // The loader lowercases modifiers, so the schema takes any case too.
        for alias in KeyNames.aliases.keys {
            #expect(matches(alias) && matches("shift+\(alias)") && matches(alias.uppercased()), "\(alias)")
        }
        #expect(matches("Ctrl + Alt"))
        #expect(!matches("ctrl+hyper") && !matches(""))
    }

    @Test func keyNamesTakeAnyCase() throws {
        let patterns = try #require(at("definitions.keyGroup.patternProperties") as? [String: [String: String]])
        let single = try #require(patterns.first { $0.value["$ref"] == "#/definitions/command" }?.key)
        let matches = try matcher(single)
        for key in KeyNames.codes.keys {
            #expect(matches(key) && matches(key.uppercased()) && matches(key.capitalized), "\(key)")
        }
        #expect(!matches("hyper") && !matches("ü"))
    }

    @Test func rangesRunLowToHighAndBindWhatTheLoaderTakes() throws {
        let patterns = try #require(at("definitions.keyGroup.patternProperties") as? [String: [String: String]])
        let range = try #require(patterns.first { $0.value["$ref"] == "#/definitions/rangeCommand" }?.key)
        let matches = try matcher(range)
        for lo in 0...9 {
            for hi in 0...9 { #expect(matches("\(lo)-\(hi)") == (lo <= hi), "\(lo)-\(hi)") }
        }
        #expect(strings("definitions.rangeCommand.enum") == Config.rangeVerbs)
    }

    // A verb added to Command fails until it has a sample here.
    @Test func commandsMatchTheParser() throws {
        let samples = [
            "switch": "switch 2", "find": "find slack general", "apply": "apply netrunner", "move": "move left",
            "maximize": "maximize", "previous": "previous", "undo": "undo", "split": "split down", "save": "save research",
            "dive": "dive", "ice": "ice", "hud": "hud", "keys": "keys", "cycle": "cycle -1", "prompt": "prompt", "launcher": "launcher", "windows": "windows", "mic": "mic", "music": "music next",
            "status": "status", "send": "send heliumWork",
        ]
        #expect(Set(samples.keys) == Set(Command.verbs))
        for (verb, text) in samples {
            #expect(throws: Never.self) { try Command(text.split(separator: " ").map(String.init)) }
            // A key can't run status: it prints its answer.
            #expect(schemaAccepts(command: text) == (verb != "status"), "\(text)")
        }
        // Arguments the parser takes loosely: signs, case, any letter.
        for text in ["cycle +2", "split Left", "save café", "move 3"] {
            #expect(throws: Never.self) { try Command(text.split(separator: " ").map(String.init)) }
            #expect(schemaAccepts(command: text), "\(text)")
        }
        for case let names as [String] in commandBranches.map({ $0["enum"] }) {
            for text in names {
                #expect(throws: Never.self) { try Command(text.split(separator: " ").map(String.init)) }
            }
        }
    }

    @Test func aConfigNamingTheSchemaLoads() throws {
        let json = """
        {
          "$schema": "./config.schema.json",
          "screens": { "main": "Built-in" },
          "profiles": { "desk": { "screen": "main", "layout": "full", "anchor": "Zed" } },
          "defaultProfile": "desk",
        }
        """
        #expect(throws: Never.self) { try Config.decode(Data(json.utf8)) }
    }
}
