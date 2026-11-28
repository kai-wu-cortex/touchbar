import Foundation

// Release discovery is separate from Sparkle's signed archive verification and installation.
struct UpdateRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let browserDownloadURL: URL
        let size: Int
        enum CodingKeys: String, CodingKey {
            case name, size
            case browserDownloadURL = "browser_download_url"
        }
    }
    let tagName: String
    let draft: Bool
    let prerelease: Bool
    let publishedAt: Date?
    let assets: [Asset]
    enum CodingKeys: String, CodingKey {
        case draft, prerelease, assets
        case tagName = "tag_name"
        case publishedAt = "published_at"
    }

    static func feed(in releases: [Self], previews: Bool, architecture: String) -> URL? {
        // Pick the newest eligible release, never silently fall back to a stale feed.
        guard let release = releases.filter({ !$0.draft && $0.publishedAt != nil && (previews || !$0.prerelease) })
            .max(by: { $0.publishedAt! < $1.publishedAt! }),
              let asset = release.assets.first(where: { $0.name == "appcast-\(architecture).xml" }),
              asset.size > 0, asset.size <= 1_048_576 else { return nil }
        let url = asset.browserDownloadURL
        guard url.scheme == "https", url.host == "github.com", url.user == nil, url.password == nil,
              url.port == nil, url.query == nil, url.fragment == nil,
              url.path == "/kai-wu-cortex/touchbar/releases/download/\(release.tagName)/appcast-\(architecture).xml",
              !release.tagName.contains("/"), !release.tagName.contains("..") else { return nil }
        return url
    }
}
