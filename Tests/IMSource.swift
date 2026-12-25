import Carbon.HIToolbox
import Foundation

// Remember the source before the fixture becomes active. Restore only after
// closing it: macOS can change input sources when the frontmost window changes.
extension Signal {
    static func identifier(_ source: TISInputSource?) -> String? {
        guard let source, let p = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
    }
}

struct IMSource {
    let previous: TISInputSource
    let previousID: String
    init() throws {
        guard Signal.enabledSource != nil,
              let original = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let id = Signal.identifier(original) else { throw CocoaError(.featureUnsupported) }
        previous = original
        previousID = id
    }

    // A background TIS switch can report the right source ID while the editor
    // receives no IMK callbacks. Select from the foreground text client instead.
    func select(in client: Client) throws {
        try client.send("ime-select")
        client.wait(0.35)
        let deadline = Date().addingTimeInterval(1.5)
        while !Signal.selected && Date() < deadline { client.wait(0.05) }
        guard Signal.selected else { throw CocoaError(.featureUnsupported) }
        try client.send("ime-active")
    }

    func prepareBrowser() throws -> Client? {
        guard !Signal.selected else { return nil }
        let client = Client("native", draft: true)
        do {
            try client.start()
            try select(in: client)
            return client  // Keep this blank fixture active until Chrome takes focus.
        } catch {
            if client.child.isRunning { client.stop() }
            throw error
        }
    }
    func restore() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.45))
        for _ in 0..<3 {
            if Signal.identifier(TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()) == previousID { break }
            _ = TISSelectInputSource(previous)
            RunLoop.main.run(until: Date().addingTimeInterval(0.65))
        }
        let restored = Signal.identifier(TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()) == previousID
        print("Original input source restored after exit:", restored)
        if !restored { exit(2) }
    }
}

// Exercise the real input source, AX reads and panel without a network call.
// Unknown payloads fail the test instead of returning a generic suggestion.
final class FixtureModel: Inference {
    static func selected() -> Inference {
        CommandLine.arguments.contains("--offline") ? FixtureModel() : Pi()
    }
    func cancel() {}
    func request(_ data: Data, instructions: String, timeout: Double, done: @escaping (Data?) -> Void) {
        guard let input = try? JSONDecoder().decode([String: String].self, from: data) else { done(nil); return }
        let json: String
        if instructions == Review.instructions {
            switch input["draft"] {
            case "She go home.":
                json = #"{"edits":[{"from":"She go","to":"She goes","why":"主语 She 是第三人称单数，要用 goes。"}]}"#
            case "Every day she go to school, he have breakfast, they is late, I listen music, we enjoy to swim, and my sister can sings well.":
                json = """
            {"edits":[
            {"from":"she go","to":"she goes","why":"主语 she 是第三人称单数，一般现在时用 goes。"},
            {"from":"he have","to":"he has","why":"主语 he 是第三人称单数，have 应改为 has。"},
            {"from":"they is","to":"they are","why":"主语 they 是复数，要用 are。"},
            {"from":"listen music","to":"listen to music","why":"listen 后接听的内容时要加 to。"},
            {"from":"enjoy to swim","to":"enjoy swimming","why":"enjoy 后接动词时用动名词 swimming。"},
            {"from":"can sings","to":"can sing","why":"情态动词 can 后接动词原形 sing。"}]}
            """
            default:
                print("Unexpected grammar range"); done(nil); return
            }
        } else {
            guard instructions == Hint.instructions else { done(nil); return }
            switch (input["mode"], input["clue"]) {
            case ("prefix", "opti"):
                json = input["left"] == "The first" ? #"{"words":["option"]}"# : #"{"words":["optimize","optimise"]}"#
            case ("pinyin", "youhua"): json = #"{"han":"优化","words":["optimize"]}"#
            case ("pinyin", "mao"): json = #"{"han":"猫","words":["cat"]}"#
            case ("pinyin", "shizi"): json = #"{"han":"狮子","words":["lion"]}"#
            default:
                print("Unexpected hint mode or clue")
                done(nil)
                return
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { done(Data(json.utf8)) }
    }
}
