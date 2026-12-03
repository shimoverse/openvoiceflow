#!/usr/bin/env python3
"""Execute the production Keychain wrapper with an in-memory Security boundary."""
import importlib.util
import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location(
    "completion", Path(__file__).with_name("dictation_completion_contract.py")
)
assert spec and spec.loader
h = importlib.util.module_from_spec(spec)
spec.loader.exec_module(h)
source = (root / "native/Sources/OpenVoiceFlow/Settings.swift").read_text()
method = h.member("enum Keychain {", source=source)
scratch = root / ".build/provider-recovery/keychain"
scratch.mkdir(parents=True, exist_ok=True)
fixture = r"""
import Foundation
import CoreFoundation
let kSecClass = "class" as NSString
let kSecClassGenericPassword = "password" as NSString
let kSecAttrService = "service" as NSString
let kSecAttrAccount = "account" as NSString
let kSecValueData = "value" as NSString
let kSecAttrAccessible = "accessible" as NSString
let kSecAttrAccessibleAfterFirstUnlock = "afterUnlock" as NSString
let kSecReturnData = "returnData" as NSString
let kSecMatchLimit = "matchLimit" as NSString
let kSecMatchLimitOne = "one" as NSString
let errSecSuccess: Int32 = 0
let errSecItemNotFound: Int32 = -25300
var stored: Data? = Data("synthetic-old".utf8)
var actions: [String] = []
var rejectUpdate = false
var rejectAdd = false
func SecItemUpdate(_ query: CFDictionary, _ attributes: CFDictionary) -> Int32 {
    actions.append("update")
    if rejectUpdate { return -50 }
    guard stored != nil else { return errSecItemNotFound }
    stored = (attributes as NSDictionary)[kSecValueData] as? Data
    return errSecSuccess
}
func SecItemAdd(_ attributes: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> Int32 {
    actions.append("add")
    if rejectAdd { return -50 }
    guard stored == nil else { return -25299 }
    stored = (attributes as NSDictionary)[kSecValueData] as? Data
    return errSecSuccess
}
func SecItemDelete(_ query: CFDictionary) -> Int32 {
    actions.append("delete")
    stored = nil
    return errSecSuccess
}
func SecItemCopyMatching(_ query: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> Int32 {
    guard let stored else { return errSecItemNotFound }
    result?.pointee = stored as CFData
    return errSecSuccess
}
enum Backend: String { case openai }
__KEYCHAIN__
@main struct Probe {
    static func main() {
        rejectUpdate = true; rejectAdd = true
        let failed = Keychain.setKey("synthetic-new", for: .openai)
        precondition(!failed && stored == Data("synthetic-old".utf8) && actions == ["update"],
                     "failed replacement must retain old key; never delete before adding")
        actions = []; rejectUpdate = false; rejectAdd = false
        let updated = Keychain.setKey("synthetic-new", for: .openai)
        precondition(updated && stored == Data("synthetic-new".utf8) && actions == ["update"],
                     "successful replacement should update in place")
        actions = []
        let removed = Keychain.setKey(nil, for: .openai)
        precondition(removed && stored == nil && actions == ["delete"], "explicit removal must still delete")
        print("PASS: production Keychain replacement keeps the old item on failure and deletes only on request")
    }
}
""".replace("__KEYCHAIN__", method)
(scratch / "Probe.swift").write_text(fixture)
subprocess.run(["swiftc", "-parse-as-library", str(scratch / "Probe.swift"), "-o", str(scratch / "probe")], check=True)
raise SystemExit(subprocess.run([str(scratch / "probe")]).returncode)
