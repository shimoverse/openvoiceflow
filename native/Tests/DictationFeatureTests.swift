import Foundation

struct Settings { enum Style: String { case `default`, code, email, casual } }
enum Keychain {
    static var routerSpeechKey: String? { fatalError("Unexpected Keychain read") }
    static func setRouterSpeechKey(_ key: String?) -> Bool { fatalError("Unexpected Keychain write") }
}

@main @MainActor struct DictationFeatureTests {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let suite = "test.dictation.\(UUID().uuidString)"
        let prefs = UserDefaults(suiteName:suite)!
        defer { prefs.removePersistentDomain(forName:suite) }
        let tools = DictationTools(directory:directory,prefs:prefs)
        precondition(!tools.mixed && !tools.formatting && tools.metrics.isEmpty)
        let fix = Correction.suggestion(from:"Install open voice flow.",to:"Install OpenVoiceFlow.")!
        precondition(tools.learn(fix))
        precondition(tools.transform("open voice flow and open voice flows") == "OpenVoiceFlow and open voice flows")
        precondition(tools.learn(Correction(heard:"चाय",replacement:"कॉफी")))
        precondition(tools.transform("चाय चायवाला") == "कॉफी चायवाला")
        let saved = DictationTools(directory:directory,prefs:prefs)
        precondition(saved.rules.count == 2)
        saved.remove(fix)
        precondition(saved.transform("open voice flow") == "open voice flow")
        let email = "Contact jane dot smith at example dot com on May fifth with code one two three."
        precondition(tools.transform(email) == email)
        tools.formatting = true
        precondition(tools.transform(email) == "Contact jane.smith@example.com on May 5 with code 123.")
        precondition(tools.transform("First, open the app. Second, press the key.") == "1. open the app.\n2. press the key.")
        precondition(tools.transform("I came first, then he arrived.") == "I came first, then he arrived.")
        precondition(tools.transform(String(repeating:"This is a long sentence with plenty of words for the paragraph test. ",count:6)).contains("\n\n"))
        tools.start(seconds:60)
        tools.recognized()
        tools.finish(text:"exactly three words", provider:"Meta", cloud:true)
        precondition(tools.metrics.first?.wpm == 3 && abs(tools.metrics[0].cost-0.003) < 0.000001)
        tools.clearMetrics()
        precondition(tools.metrics.isEmpty)
        let store = HistoryStore(directory:directory)
        store.record(app:"Editor",text:"A first draft",words:3)
        let original = store.entries[0]
        precondition(store.revise(original,text:"A corrected note",favorite:true))
        precondition(store.matching("EDITOR",favoritesOnly:true).count == 1)
        precondition(!store.revise(original,delete:true))
        precondition(store.firstEntry?.text == "A corrected note")
        let reopened = HistoryStore(directory:directory)
        precondition(reopened.matching("corrected",favoritesOnly:true).count == 1)
        precondition(reopened.revise(reopened.entries[0],delete:true))
        let empty = HistoryStore(directory:directory)
        precondition(empty.entries.isEmpty && empty.firstEntry == nil)
        print("PASS: edited History, favorites, local corrections, formatting and performance estimates")

        let wavBody = try RouterSpeechAPI.body(for:[1,-1,0])
        let object = try JSONSerialization.jsonObject(with:wavBody) as! [String:Any]
        let audio = object["input_audio"] as! [String:String]
        let bytes = Data(base64Encoded:audio["data"]!)!
        precondition(object["model"] as? String == "meta/muse-voice-transcribe-1.0" && audio["format"] == "wav")
        precondition(bytes.count == 50 && bytes.starts(with:"RIFF".utf8) && bytes.suffix(6) == Data([255,127,0,128,0,0]))
        var token:String?
        var calls = 0
        let router = RouterDictation(prefs:prefs,read:{ token },write:{ token=$0; return true }, request:{ key, samples in
            precondition(key=="synthetic")
            calls += 1
            return Data((samples == nil ? #"{"data":{}}"# : #"{"text":"Final result"}"#).utf8)
        })
        let disabled = await router.transcribe([1], captured:nil)
        precondition(disabled == nil && calls == 0)
        await router.enable("synthetic")
        let consent = router.consent
        precondition(consent != nil && calls == 1)
        let result = await router.transcribe([1],captured:consent)
        precondition(result == "Final result" && calls == 2)
        router.disable()
        await router.enable("")
        let stale = await router.transcribe([1],captured:consent)
        precondition(stale == nil && calls == 3)
        router.disable(removeKey:true)
        precondition(token == nil)
        print("PASS: OpenRouter WAV, no audio during key validation, invalidated consent and removal")

        var rolling = LocalSpeechProgress()
        let window = [Float](repeating:0.2,count:96_000)
        rolling.observe("The old bridge over the river is green", samples:window,end:96_000,language:"en+hi")
        var sizes=[Int]()
        let sentence = try await rolling.finish(window + window) { slice in
            sizes.append(slice.count)
            return "over the river is green and the train is blue."
        }
        precondition(sentence == "The old bridge over the river is green and the train is blue." && sizes == [152000])
        let uncertain = try await rolling.finish(window + window) { slice in
            slice.count == 192000 ? "Full" : "Not remotely the same"
        }
        precondition(uncertain == "Full")
        print("PASS: continuous speech overlap and ambiguous boundary fallback")
    }
}