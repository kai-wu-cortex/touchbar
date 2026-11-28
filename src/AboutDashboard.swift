import AppKit
import SwiftUI

// Public author information only. Images live beside links.json in Resources/About.
// Missing destinations remain unavailable instead of opening invented accounts.
private struct AboutLinks: Decodable {
    var author = "Kyle"
    var xURL: String?
    var xiaohongshuURL: String?
    var xiaohongshuImage: String?
    var xiaohongshuName: String?
    var xiaohongshuID: String?
    var qrBounds: [String: [Double]]?
    var wechatImage: String?
    var donationURL: String?
    var donationImage: String?

    static let current: Self = {
        guard let url = Bundle.main.url(forResource: "links", withExtension: "json", subdirectory: "About"),
              let data = try? Data(contentsOf: url),
              let links = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return links
    }()

    func webURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    func image(_ name: String?) -> NSImage? {
        guard let name, !name.contains("/"), !name.contains(".."),
              let url = Bundle.main.resourceURL?.appendingPathComponent("About").appendingPathComponent(name)
        else { return nil }
        guard let original = NSImage(contentsOf: url) else { return nil }
        guard let bounds = qrBounds?[name], bounds.count == 4,
              let pixels = original.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return original }
        let width = Double(pixels.width), height = Double(pixels.height)
        // Present original QR pixels with a quiet zone. No re-encoding or artwork edits.
        let region = CGRect(x: bounds[0] * width, y: (1 - bounds[1] - bounds[3]) * height,
                            width: bounds[2] * width, height: bounds[3] * height)
        let margin = min(region.width, region.height) * 0.055
        let crop = region.insetBy(dx: -margin, dy: -margin).integral
            .intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard let qr = pixels.cropping(to: crop) else { return original }
        return NSImage(cgImage: qr, size: NSSize(width: qr.width, height: qr.height))
    }
}

private enum AboutImages {
    static let airSIM = AboutLinks.current.image("AirSIM.png")
    static let remotePilot = AboutLinks.current.image("RemotePilot.png")
    static let xiaohongshu = AboutLinks.current.image(AboutLinks.current.xiaohongshuImage)
    static let wechat = AboutLinks.current.image(AboutLinks.current.wechatImage)
    static let donation = AboutLinks.current.image(AboutLinks.current.donationImage)
}

private struct AboutQRCode: Identifiable {
    let title: String
    let detail: String
    let image: NSImage
    var url: URL? = nil
    var id: String { title }
}

struct AboutDashboard: View {
    @State private var qrCode: AboutQRCode?
    @State private var linkError = false
    private let links = AboutLinks.current
    // Cache decoded images across view recreation and dashboard refreshes.
    private let xiaohongshu = AboutImages.xiaohongshu
    private let wechat = AboutImages.wechat
    private let donation = AboutImages.donation

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            introduction
            SoftwareUpdateCard()
            contacts
            recommendations
            support
            Text("为日常的小事，做顺手的工具。")
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).padding(.top, 4)
        }
        .sheet(item: $qrCode) { code in AboutQRSheet(code: code) }
        .alert("暂时无法打开链接", isPresented: $linkError) {
            Button("好", role: .cancel) {}
        } message: { Text("请检查默认浏览器设置后再试。") }
    }

    private var introduction: some View {
        HStack(alignment: .center, spacing: 22) {
            Image(nsImage: LabBrand.icon).resizable().interpolation(.high)
                .scaledToFit().frame(width: 104, height: 104).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 9) {
                Text("Touch Bar Lab").font(.system(size: 30, weight: .bold))
                Text("让每一台 Mac，都有 Touch Bar。")
                    .font(.system(size: 16)).foregroundStyle(.secondary)
                Text(version).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 5)
    }

    private var version: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "版本 \(version) · 构建 \(build)"
    }

    private var contacts: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("你好，我是 \(links.author)。").font(.headline)
                Spacer()
                Text("独立开发者").font(.caption).foregroundStyle(.secondary)
            }
            Text("分享新作品、开发日常，也听听你的想法。")
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                contact("小红书", symbol: "book.closed", detail: links.xiaohongshuName ?? "作品与日常",
                        enabled: xiaohongshu != nil || links.webURL(links.xiaohongshuURL) != nil) {
                    if let xiaohongshu {
                        qrCode = AboutQRCode(title: links.xiaohongshuName ?? "小红书",
                                             detail: "小红书号：\(links.xiaohongshuID ?? "")\n使用小红书扫一扫，关注我的作品与日常。",
                                             image: xiaohongshu, url: links.webURL(links.xiaohongshuURL))
                    } else { open(links.xiaohongshuURL) }
                }
                contact("X", symbol: "bubble.left.and.bubble.right", detail: "@kylewuai",
                        enabled: links.webURL(links.xURL) != nil) { open(links.xURL) }
                contact("微信", symbol: "qrcode", detail: wechat == nil ? "二维码待添加" : "扫码联系",
                        enabled: wechat != nil) {
                    if let wechat { qrCode = AboutQRCode(title: "微信联系", detail: "使用微信扫一扫，与我交流。", image: wechat) }
                }
            }
        }
    }

    private func contact(_ title: String, symbol: String, detail: String, enabled: Bool,
                         action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: action) {
                Label(title, systemImage: symbol)
                    .frame(maxWidth: .infinity).frame(minHeight: 28)
            }
            .modifier(DashboardGlassButton())
            .disabled(!enabled)
            Text(detail).font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }.frame(maxWidth: .infinity)
    }

    private var recommendations: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("我的其他作品").font(.headline)
            VStack(spacing: 0) {
                product("AirSIM", icon: AboutImages.airSIM, iconSize: 48,
                        subtitle: "连接 Android SIM 与 iPhone，让通话、短信跨设备流转。",
                        destination: "https://github.com/kai-wu-cortex/AirSIM")
                Divider().padding(.leading, 80).padding(.trailing, 20)
                product("RemotePilot", icon: AboutImages.remotePilot, iconSize: 64,
                        subtitle: "把 Siri Remote 变成 Mac 的随手遥控器。",
                        destination: "https://remotepilot.site")
            }.dashboardSurface()
        }
    }

    private func product(_ name: String, icon: NSImage?, iconSize: CGFloat, subtitle: String,
                         destination: String) -> some View {
        HStack(spacing: 16) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
                        .frame(width: iconSize, height: iconSize)
                }
            }
            // RemotePilot's macOS asset contains its standard transparent safe area.
            .frame(width: 48, height: 48)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(name).font(.system(size: 16, weight: .semibold))
                Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { open(destination) } label: {
                Image(systemName: "arrow.up.right").frame(width: 28, height: 28)
            }
            .modifier(DashboardGlassButton())
            .accessibilityLabel("了解 \(name)")
            .help("打开 \(name) 的项目主页")
        }.padding(20)
    }

    private var support: some View {
        HStack(spacing: 16) {
            Image(systemName: "cup.and.saucer").font(.system(size: 27))
                .foregroundStyle(.secondary).frame(width: 44).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("请我喝杯咖啡").font(.headline)
                Text("如果它帮到了你，欢迎支持下一次更新。")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if donation == nil && links.webURL(links.donationURL) == nil {
                    Text("打赏方式待添加").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 6)
            Button("支持开发") {
                if let donation {
                    qrCode = AboutQRCode(title: "谢谢你的支持", detail: "使用微信扫码打赏，小吴（**锴）。\n自愿支持，金额随心。", image: donation)
                } else { open(links.donationURL) }
            }
            .controlSize(.large).modifier(DashboardGlassButton())
            .disabled(donation == nil && links.webURL(links.donationURL) == nil)
        }.padding(20).dashboardSurface()
    }

    private func open(_ value: String?) {
        guard let url = links.webURL(value) else { return }
        if !NSWorkspace.shared.open(url) { linkError = true }
    }
}

private struct AboutQRSheet: View {
    let code: AboutQRCode
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 18) {
            Text(code.title).font(.title2.bold())
            Text(code.detail).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Image(nsImage: code.image).resizable().interpolation(.none).scaledToFit()
                .frame(width: 280, height: 280).padding(20)
                .background(.white, in: RoundedRectangle(cornerRadius: 16))
                .accessibilityLabel(code.title + "二维码")
            if let url = code.url {
                Link("打开小红书主页", destination: url)
            }
            Button("完成") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .controlSize(.large).modifier(DashboardGlassButton())
        }.padding(28).frame(width: 360)
    }
}
