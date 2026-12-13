#!/usr/bin/env python3
"""Compile the production Settings model binding against isolated controller state."""
# Embedded Swift fixture keeps native formatting; Python E501 excludes only fixture lines.
# ruff: noqa: E501

import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[2]
scratch = root / ".build/cloud-model-draft-contract"
scratch.mkdir(parents=True, exist_ok=True)
source = (root / "native/Sources/OpenVoiceFlow/DashboardView.swift").read_text()


def member(signature):
    start = source.index(signature)
    opening = source.index("{", start)
    depth = 0
    for end in range(opening, len(source)):
        depth += (source[end] == "{") - (source[end] == "}")
        if depth == 0:
            return source[start : end + 1]
    raise AssertionError(signature)


binding = member("private var cloudModelBinding:")
# The production owner is a View value; this fixture uses a reference owner.
binding = binding.replace("Binding(get: {", "Binding(get: { [self] in").replace("set: {", "set: { [self] in")
submit = member("private func submitCloudModel(") if "private func submitCloudModel(" in source else ""
fixture = r'''
import Foundation
struct Binding<Value> {
    let get:()->Value
    let set:(Value)->Void
    var wrappedValue:Value { get { get() } nonmutating set { set(newValue) } }
    init(get:@escaping ()->Value,set:@escaping (Value)->Void) { self.get=get; self.set=set }
}
enum Backend { case none, openai; var needsAPIKey:Bool { self == .openai } }
struct Settings {
    var backend:Backend = .openai
    var pausedCloudBackend:Backend? = nil
    var cleanupModelOverride="working-model"
    func save() {}
}
final class Controller {
    var settings=Settings()
    var isRecording=false; var isWorking=false; var cloudChecking=false
    var checked:[String]=[]
    func chooseBackend(_ backend:Backend) { settings.backend=backend }
    func beginCloudKeyEdit(for backend:Backend) { settings.backend = .none }
    func provideCloudModel(_ model:String, for backend:Backend) { checked.append(model) }
}
final class Probe {
    let controller=Controller()
    var cloudModelDraft="working-model"
    var loadedCloudModel="working-model"
    var configuredRewriteBackend:Backend { controller.settings.pausedCloudBackend ?? controller.settings.backend }
    __BINDING__
    __SUBMIT__
    func submitCloudKey() {}
    func submit() { __SUBMIT_ACTION__ }
    func edit(_ model:String) { cloudModelBinding.wrappedValue=model }
}
@main struct Main {
    static func main() {
        let p=Probe()
        p.edit("candidate")
        guard p.controller.settings.backend == .openai && p.controller.settings.cleanupModelOverride == "working-model" else {
            print("FAIL: editing a model draft disabled or replaced committed cleanup"); exit(1)
        }
        p.edit("working-model")
        guard p.controller.settings.backend == .openai && p.controller.settings.cleanupModelOverride == "working-model" && p.controller.checked.isEmpty else {
            print("FAIL: reverting a model draft changed the working configuration"); exit(1)
        }
        p.edit("candidate")
        p.submit()
        guard p.controller.checked == ["candidate"] && p.controller.settings.backend == .openai else {
            print("FAIL: explicit model submission did not validate candidate while keeping old backend on"); exit(1)
        }
        print("PASS: model draft edit/revert is inert; explicit submit checks a candidate without disabling active backend")
    }
}
'''
fixture = (
    fixture.replace("__BINDING__", binding)
    .replace("__SUBMIT__", submit)
    .replace("__SUBMIT_ACTION__", "submitCloudModel()" if submit else "")
)
(scratch / "Probe.swift").write_text(fixture)
subprocess.run(["swiftc", "-parse-as-library", str(scratch / "Probe.swift"), "-o", str(scratch / "probe")], check=True)
raise SystemExit(subprocess.run([str(scratch / "probe")]).returncode)
