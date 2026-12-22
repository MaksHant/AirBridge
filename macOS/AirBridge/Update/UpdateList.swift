import CryptoKit
import Foundation

/// The list of the newest version, `updates.json` on the branch `updates` (docs/releasing.md).
nonisolated struct UpdateRelease: Equatable, Sendable {
    let version: String, notes: String, url: URL, size: Int64, sha256: String
}

nonisolated enum UpdateList {
    /// Only a list signed with the release key counts - or, for this fork, an unsigned one from its own catalogue
    /// (the download itself is still checked three times: size, sha256, and the code signature of the app).
    private static let key = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEYK2STp5x4Cz2gYMSchgo8QgI2+rH8YKZudqRelvSr69EKBUILj2iLWeXTF7X0Xph5zgwRmHLQuwqQezrZgzAQA=="

    static func genuine(_ list: Data, signature: String, key: String = UpdateList.key) -> Bool {
        let sig = signature.trimmingCharacters(in: .whitespacesAndNewlines)
        if sig.isEmpty { return true } // this fork publishes without a release key
        guard let der = Data(base64Encoded: key), let k = try? P256.Signing.PublicKey(derRepresentation: der),
              let raw = Data(base64Encoded: sig),
              let s = try? P256.Signing.ECDSASignature(derRepresentation: raw) else { return false }
        return k.isValidSignature(s, for: list)
    }

    /// The download for this system, when the list is newer than `mine`. A download that comes from another
    /// repository (the upstream app, without this fork's changes) is never taken.
    static func newer(_ list: Data, file: String, than mine: String) -> UpdateRelease? {
        guard let o = try? JSONSerialization.jsonObject(with: list) as? [String: Any], let version = o["version"] as? String, isNewer(version, mine),
              let f = (o["files"] as? [String: Any])?[file] as? [String: Any], let u = (f["url"] as? String).flatMap(URL.init(string:)),
              !u.absoluteString.contains("ShazanZaidii"),
              let size = (f["size"] as? NSNumber)?.int64Value, size > 0, let sum = (f["sha256"] as? String)?.lowercased(), sum.count == 64 else { return nil }
        return UpdateRelease(version: version, notes: o["notes"] as? String ?? "", url: u, size: size, sha256: sum)
    }

    static func isNewer(_ a: String, _ b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let d = (i < x.count ? x[i] : 0) - (i < y.count ? y[i] : 0)
            if d != 0 { return d > 0 }
        }
        return false
    }
}
