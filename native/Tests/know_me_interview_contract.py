#!/usr/bin/env python3
"""Exercise the production interview actions against disposable profile persistence."""
# Embedded Swift fixtures retain native formatting; Python E501 excludes only fixture lines.
# ruff: noqa: E501

import re
import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[2]
source = (root / "native/Sources/OpenVoiceFlow/KnowMeInterview.swift").read_text()
scratch = root / ".build/know-me-contract"
scratch.mkdir(parents=True, exist_ok=True)


def member(signature):
    start = source.index(signature)
    opening = source.index("{", start)
    depth = 0
    for end in range(opening, len(source)):
        depth += (source[end] == "{") - (source[end] == "}")
        if depth == 0:
            return source[start : end + 1]
    raise AssertionError(signature)


question_start = source.index("    private let questions: [Question] = [")
questions = source[question_start : source.index("\n    ]", question_start) + len("\n    ]")]
action = re.search(r'Button\("Skip"\) \{ ([^{}]+) \}', source)
assert action, "Interview Skip control missing"
initializer = (
    member("    init(controller: AppController)")
    if "    init(controller: AppController)" in source
    else "init(controller: AppController) { self.controller = controller }"
)
draft_decl = re.search(r"@State private var draft[^\n]+", source)
assert draft_decl
methods = "\n".join(member("    private func " + name + "(") for name in ("value", "commit", "next", "back", "finish"))
if "    private func skip(" in source:
    methods += "\n" + member("    private func skip(")
fixture = r'''
import Foundation
@propertyWrapper struct State<Value> {
    var wrappedValue: Value
    init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
    init(initialValue: Value) { wrappedValue = initialValue }
}
struct Profile: Codable, Equatable {
    var name=""; var occupation=""; var industry=""
    var workNames:[String]=[]; var homeNames:[String]=[]; var technicalTerms:[String]=[]
    var communicationStyle=""; var additionalContext=""
}
final class ProfileStore {
    let url: URL
    var profile: Profile { didSet { try! JSONEncoder().encode(profile).write(to: url) } }
    init(_ url: URL) {
        self.url=url
        profile=(try? JSONDecoder().decode(Profile.self, from: Data(contentsOf: url))) ?? Profile()
    }
    var dictionaryWords: [String] { profile.workNames + profile.technicalTerms }
}
final class DictionaryStore {
    var words:[String]=[]
    func seed(with words:[String]) { self.words=words }
}
final class Counters {
    enum Event { case knowMeInterviewFinished }
    var count=0
    func record(_ event:Event) { count+=1 }
}
final class AppController {
    let profileStore:ProfileStore
    let dictionaryStore=DictionaryStore()
    let usageCounters=Counters()
    init(_ url:URL) { profileStore=ProfileStore(url) }
}
final class Interview {
    let controller: AppController
    var step=0
    __DRAFT_DECL__
    var textField=""
    var dismissals=0
    func dismiss() { dismissals+=1 }
    private struct Question {
        let eyebrow:String; let prompt:String; let placeholder:String; let hint:String; let multi:Bool
        let apply:(inout Profile,String)->Void
    }
    __QUESTIONS__
    __INITIALIZER__
    __METHODS__
    func pressSkip() { __SKIP_ACTION__ }
    func setAnswer(_ value:String) { textField=value }
    func pressNext() { next() }
    var currentName:String { value(for:0) }
}
private func splitList(_ s:String)->[String] {
    s.split(separator:",").map { $0.trimmingCharacters(in:.whitespaces) }.filter { !$0.isEmpty }
}
@main struct Probe {
    static func main() {
        let dir=URL(fileURLWithPath: CommandLine.arguments[1],isDirectory:true)
        let file=dir.appendingPathComponent("profile.json")
        let saved=AppController(file)
        saved.profileStore.profile=Profile(name:"Saved Person", occupation:"Engineer", industry:"Health", workNames:["Saved Friend"], homeNames:["Family"], technicalTerms:["SavedTerm"], communicationStyle:"Brief", additionalContext:"Private note")
        let original=saved.profileStore.profile
        let immediate=Interview(controller:saved)
        immediate.pressSkip()
        guard ProfileStore(file).profile == original && saved.usageCounters.count == 0 && saved.dictionaryStore.words.isEmpty && immediate.dismissals == 1 else {
            print("FAIL: immediate Skip overwrote the saved profile or recorded completion"); exit(1)
        }
        let edited=Interview(controller:saved)
        edited.setAnswer("Changed Person")
        edited.pressNext()
        edited.setAnswer("Changed job")
        edited.pressSkip()
        guard ProfileStore(file).profile == original && saved.usageCounters.count == 0 && saved.dictionaryStore.words.isEmpty && edited.dismissals == 1 else {
            print("FAIL: Skip after editing overwrote the saved profile or seeded dictionary"); exit(1)
        }
        let finished=Interview(controller:saved)
        guard finished.currentName == "Saved Person" else { print("FAIL: rerun did not load saved profile into draft"); exit(1) }
        finished.setAnswer("Updated Person")
        finished.pressNext()
        finished.setAnswer("Updated job")
        finished.pressNext()
        finished.step=4
        finished.setAnswer("Concise")
        finished.pressNext()
        let updated=ProfileStore(file).profile
        guard updated.name == "Updated Person" && updated.occupation == "Updated job" &&
              updated.industry == "Health" && updated.homeNames == ["Family"] &&
              updated.communicationStyle == "Concise" && saved.usageCounters.count == 1 &&
              saved.dictionaryStore.words == ["Saved Friend", "SavedTerm"] && finished.dismissals == 1 else {
            print("FAIL: explicit Finish did not save edited fields while preserving untouched profile fields"); exit(1)
        }
        print("PASS: immediate/edited Skip preserves persisted profile; Finish saves draft and only Finish seeds dictionary")
    }
}
'''
fixture = (
    fixture.replace("__DRAFT_DECL__", draft_decl.group())
    .replace("__QUESTIONS__", questions)
    .replace("__INITIALIZER__", initializer)
    .replace("__METHODS__", methods)
    .replace("__SKIP_ACTION__", action.group(1))
)
(scratch / "Probe.swift").write_text(fixture)
subprocess.run(["swiftc", "-parse-as-library", str(scratch / "Probe.swift"), "-o", str(scratch / "probe")], check=True)
raise SystemExit(subprocess.run([str(scratch / "probe"), str(scratch)]).returncode)
