import Foundation

@main struct UpdateReleaseTests {
    static func main() throws {
        let root = "https://github.com/kai-wu-cortex/touchbar/releases/download/"
        func release(_ tag: String, _ date: TimeInterval, preview: Bool = false, draft: Bool = false,
                     asset: String = "appcast-arm64.xml", url: String? = nil, size: Int = 1024) -> UpdateRelease {
            .init(tagName: tag, draft: draft, prerelease: preview, publishedAt: Date(timeIntervalSince1970: date),
                  assets: [.init(name: asset, browserDownloadURL: URL(string: url ?? root + tag + "/" + asset)!, size: size)])
        }
        func feed(_ entries: [UpdateRelease], preview: Bool = true, arch: String = "arm64") -> URL? {
            UpdateRelease.feed(in: entries, previews: preview, architecture: arch)
        }
        let stable = release("v1.1.0", 100)
        let beta = release("v1.2.0-beta.1", 200, preview: true)
        assert(feed([stable, beta])?.absoluteString == root + "v1.2.0-beta.1/appcast-arm64.xml")
        assert(feed([beta, stable], preview: false)?.absoluteString == root + "v1.1.0/appcast-arm64.xml")
        assert(feed([release("draft", 999, draft: true), stable]) == feed([stable]))
        assert(feed([]) == nil)
        assert(feed([beta], preview: false) == nil)
        assert(feed([stable], arch: "x86_64") == nil)
        assert(feed([stable, release("new", 999, asset: "binary.dmg")]) == nil)
        for bad in ["http://github.com/kai-wu-cortex/touchbar/releases/download/v1.1.0/appcast-arm64.xml",
                    "https://evil.test/appcast-arm64.xml", "https://github.com/other/repo/releases/download/v1.1.0/appcast-arm64.xml",
                    root + "v1.1.0/appcast-arm64.xml?redirect=evil", root + "v1.1.0/appcast-arm64.xml#bad",
                    "https://user@github.com/kai-wu-cortex/touchbar/releases/download/v1.1.0/appcast-arm64.xml"] {
            assert(feed([release("v1.1.0", 100, url: bad)]) == nil)
        }
        assert(feed([release("../v1", 100)]) == nil)
        assert(feed([release("v1", 100, size: 0)]) == nil)
        assert(feed([release("v1", 100, size: 1_048_577)]) == nil)
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let wire = #"[{"tag_name":"v1","draft":false,"prerelease":false,"published_at":"2026-11-28T00:00:00Z","assets":[{"name":"appcast-arm64.xml","browser_download_url":"https://github.com/kai-wu-cortex/touchbar/releases/download/v1/appcast-arm64.xml","size":123}]}]"#
        let decoded = try decoder.decode([UpdateRelease].self, from: Data(wire.utf8))
        assert(feed(decoded) != nil)
        print("PASS: update channel, architecture, newest release, URL allowlist and malformed feed guards")
    }
}
