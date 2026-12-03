/**
 * AltIntegrityGate.swift — startup asset integrity gate.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Re-hashes every entry of Resources/integrity-manifest.json against the
 * bundled bytes at every launch; any mismatch is an honest failure (the
 * shell refuses to start). Never silent, never a mock fallback.
 */

import Foundation
import CryptoKit

enum AltIntegrityGate {
    static func verify(bundle: Bundle) -> String? {
        guard let url = bundledURL(bundle, "integrity-manifest.json"),
              let data = try? Data(contentsOf: url),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = manifest["entries"] as? [[String: Any]] else {
            return "integrity manifest missing or unreadable"
        }
        for entry in entries {
            guard let path = entry["path"] as? String,
                  let expected = entry["sha256"] as? String else { continue }
            let declaredBytes = entry["bytes"] as? Int ?? -1
            guard let fileURL = bundledURL(bundle, path),
                  let bytes = try? Data(contentsOf: fileURL) else {
                return "asset missing from this build: \(path)"
            }
            if declaredBytes >= 0 && bytes.count != declaredBytes {
                return "size mismatch for \(path): manifest says \(declaredBytes), bundle has \(bytes.count)"
            }
            let digest = SHA256.hash(data: bytes)
            let hex = digest.map { String(format: "%02x", $0) }.joined()
            if hex != expected.lowercased() {
                return "sha256 mismatch for \(path): expected \(expected), actual \(hex)"
            }
        }
        return nil
    }

    private static func bundledURL(_ bundle: Bundle, _ name: String) -> URL? {
        let direct = bundle.bundleURL.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: direct.path) { return direct }
        let leaf = (name as NSString).lastPathComponent
        return bundle.url(forResource: (leaf as NSString).deletingPathExtension,
                          withExtension: (leaf as NSString).pathExtension)
    }
}
