import Foundation

// FeatureStores.swift references Settings.Style in StyleStore.
struct Settings {
    enum Style: String { case `default`, code, email, casual, formal }
}

@main @MainActor struct FeatureStoreContracts {
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "ovf-feature-stores-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let malformed = Data("synthetic-malformed".utf8)
        for name in ["profile.json", "dictionary.json", "snippets.json", "styles.json"] {
            try malformed.write(to: directory.appending(path: name))
        }
        let profile = ProfileStore(directory: directory)
        let dictionary = DictionaryStore(directory: directory)
        let snippets = SnippetStore(directory: directory)
        let styles = StyleStore(directory: directory)
        precondition(profile.storageFailed && dictionary.storageFailed && snippets.storageFailed && styles.storageFailed)
        profile.profile.name = "Synthetic Name"
        dictionary.add(word: "SyntheticWord")
        snippets.add(trigger: "synthetic", expansion: "synthetic expansion")
        styles.map["Synthetic Editor"] = "code"
        for name in ["profile.json", "dictionary.json", "snippets.json", "styles.json"] {
            let bytes = try Data(contentsOf: directory.appending(path: name))
            precondition(bytes == malformed, "\(name) must retain original bytes after a mutation")
        }
        precondition(ProfileStore(directory: directory).storageFailed)
        precondition(DictionaryStore(directory: directory).storageFailed)
        precondition(SnippetStore(directory: directory).storageFailed)
        precondition(StyleStore(directory: directory).storageFailed)

        let fresh = directory.appending(path: "fresh")
        try FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: true)
        let newProfile = ProfileStore(directory: fresh)
        precondition(!newProfile.storageFailed)
        newProfile.profile.name = "Stored Synthetic"
        precondition(ProfileStore(directory: fresh).profile.name == "Stored Synthetic")
        let newDictionary = DictionaryStore(directory: fresh)
        newDictionary.add(word: "StoredWord")
        precondition(DictionaryStore(directory: fresh).entries.first?.word == "StoredWord")
        let newSnippets = SnippetStore(directory: fresh)
        newSnippets.add(trigger: "stored", expansion: "Stored expansion")
        precondition(SnippetStore(directory: fresh).snippets.first?.expansion == "Stored expansion")
        let newStyles = StyleStore(directory: fresh)
        newStyles.map["Synthetic Editor"] = "email"
        precondition(StyleStore(directory: fresh).map["Synthetic Editor"] == "email")

        let external = Data(#"{"name":"External Synthetic"}"#.utf8)
        try external.write(to: fresh.appending(path: "profile.json"))
        newProfile.profile.name = "Unsaved Synthetic"
        precondition(newProfile.storageFailed)
        let current = try Data(contentsOf: fresh.appending(path: "profile.json"))
        precondition(current == external)
        let unreadable = directory.appending(path: "unreadable")
        try FileManager.default.createDirectory(at: unreadable, withIntermediateDirectories: true)
        let blockedProfile = unreadable.appending(path: "profile.json")
        try FileManager.default.createDirectory(at: blockedProfile, withIntermediateDirectories: false)
        let blockedStore = ProfileStore(directory: unreadable)
        blockedStore.profile.name = "Unsaved Synthetic"
        precondition(blockedStore.storageFailed)
        let blockedType = try FileManager.default.attributesOfItem(atPath: blockedProfile.path)[.type] as? FileAttributeType
        precondition(blockedType == .typeDirectory)
        let link = unreadable.appending(path: "snippets.json")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "missing-synthetic.json")
        let linkedStore = SnippetStore(directory: unreadable)
        linkedStore.add(trigger: "synthetic", expansion: "synthetic")
        precondition(linkedStore.storageFailed)
        let destination = try FileManager.default.destinationOfSymbolicLink(atPath: link.path)
        precondition(destination == "missing-synthetic.json")
        print("Feature stores preserve malformed/externally changed files; missing files round-trip across restart")
    }
}
