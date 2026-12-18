import Foundation

@main struct CrashReports {
    static func ips(_ date: Date, name: String = "OpenVoiceFlow", wrongBundle: Bool = false,
                    nonfatal: Bool = false, simulated: Bool = false, kind: String = "309") throws -> Data {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSS Z"
        let bundle = name == "OpenVoiceFlow" ? "app.openvoiceflow" : "app.openvoiceflow.LocalSpeech"
        let id = UUID().uuidString
        let header = ["app_name":name, "bundleID":bundle, "bug_type":kind,
                      "incident_id":id, "slice_uuid":UUID().uuidString]
        let body: [String:Any] = [
            "procName": name, "incident":id, "captureTime":format.string(from: date),
            "bundleInfo":["CFBundleIdentifier":wrongBundle ? "unrelated" : bundle,
                          "CFBundleShortVersionString":"1.2.3", "CFBundleVersion":"123"],
            "osVersion":["train":"macOS 26.1"], "isSimulated":simulated,"isNonFatal":nonfatal,
            "procPath":"/Users/PRIVATE", "asi":["abort":"PRIVATE"], "modelCode":"PRIVATE",
            "exception":["type":"EXC_CRASH","signal":"SIGABRT","reason":"PRIVATE"],
            "usedImages":[["name":"AVFAudio"],["name":name],["name":"PRIVATE"]],
            "lastExceptionBacktrace":[["imageIndex":0,"symbol":"AVAudioEngineGraph::InstallTapOnNode PRIVATE"],
                                      ["imageIndex":1,"imageOffset":450],["imageIndex":-1]],
            "faultingThread":0, "threads":[["frames":[["imageIndex":2,"imageOffset":666],
                                                     ["imageIndex":1,"imageOffset":777,"symbol":"PRIVATE"]]]]
        ]
        return try JSONSerialization.data(withJSONObject: header) + Data([10]) + JSONSerialization.data(withJSONObject:body)
    }

    @MainActor static func main() async throws {
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName:name); try? FileManager.default.removeItem(at:folder) }
        let now = Date()
        let parse = { (data: Data) in CrashSummary.parse(data, since:now.addingTimeInterval(-3600), now:now) }
        for data in try [ips(now.addingTimeInterval(-4000)), ips(now,wrongBundle:true),
                         ips(now,nonfatal:true), ips(now,simulated:true), ips(now,kind:"288"),
                         ips(now,name:"Unrelated"), Data("not a crash".utf8)] {
            precondition(parse(data) == nil)
        }
        let report = try ips(now.addingTimeInterval(-30))
        let summary = parse(report)!
        precondition(summary.offsets == [450,777] && summary.subsystem == "microphoneTap")
        let encoded = try JSONEncoder().encode(summary)
        precondition(!String(decoding:encoded, as:UTF8.self).contains("PRIVATE") && summary.event.count == 64)
        let keys = (try JSONSerialization.jsonObject(with:encoded) as! [String:Any]).keys
        precondition(Set(keys) == ["event","process","binary","build","os","version","exception","signal","subsystem","offsets"])

        var attempts = [CrashSummary]()
        var accept = false
        let reporter = CrashReporter(defaults:defaults, directory:folder) { attempts.append($0); return accept }
        precondition(reporter.enabled)
        reporter.start()
        let file = folder.appendingPathComponent("OpenVoiceFlow-test.ips")
        try report.write(to:file)
        await reporter.scan()
        precondition(attempts.isEmpty, "no uploads from before first launch")

        let next = Date().addingTimeInterval(10)
        let eligible = try ips(next,name:"LocalSpeech")
        try eligible.write(to:folder.appendingPathComponent("LocalSpeech-test.ips"))
        try eligible.write(to:folder.appendingPathComponent("LocalSpeech-copy.ips"))
        try ips(next).write(to:folder.appendingPathComponent("Other-test.ips"))
        try FileManager.default.createSymbolicLink(at:folder.appendingPathComponent("OpenVoiceFlow-link.ips"),
                                                  withDestinationURL:folder.appendingPathComponent("Other-test.ips"))
        for _ in 0..<3 {
            await reporter.scan(now:next.addingTimeInterval(1))
            accept = true
        }
        precondition(attempts.count == 2 && attempts.first == attempts.last && attempts.first?.process == "LocalSpeech")
        reporter.setEnabled(false)
        let restart = CrashReporter(defaults:defaults, directory:folder) { _ in fatalError("opt-out ignored") }
        restart.start()
        precondition(!restart.enabled)
        await restart.scan(now:next.addingTimeInterval(1))
        try ips(Date().addingTimeInterval(-1)).write(to:file)
        try FileManager.default.removeItem(at:folder.appendingPathComponent("LocalSpeech-test.ips"))
        try FileManager.default.removeItem(at:folder.appendingPathComponent("LocalSpeech-copy.ips"))
        restart.setEnabled(true)
        await restart.scan()
        print("PASS crash summary minimization, filtering, helper, retry, deduplication, opt-out, restart and no backfill")
    }
}
