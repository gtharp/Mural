import Foundation

/// The parts of GitHub's "latest release" answer that Mural needs.
public struct Release: Decodable, Sendable {
    private struct Asset: Decodable { let name: String, browser_download_url: URL }

    public let version: String
    /// Nil while a new release is still being built and notarized: its page has no app to download yet.
    public let download: URL?

    private enum CodingKeys: String, CodingKey { case tag = "tag_name", assets }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let tag = try values.decode(String.self, forKey: .tag)
        version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        download = try values.decode([Asset].self, forKey: .assets).first { $0.name == "Mural.zip" }?.browser_download_url
    }

    /// Compares versions such as "1.10" and "1.9.2" by number. Anything else is never newer.
    public static func isNewer(_ version: String, than current: String) -> Bool {
        guard var a = numbers(version), var b = numbers(current) else { return false }
        while a.count < b.count { a.append(0) }
        while b.count < a.count { b.append(0) }
        return b.lexicographicallyPrecedes(a)
    }

    private static func numbers(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        return parts.contains(nil) ? nil : parts.compactMap { $0 }
    }
}
