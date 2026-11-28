import AppKit
import Combine
import Sparkle
import SwiftUI

@MainActor
final class SoftwareUpdate: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = SoftwareUpdate()
    @Published private(set) var busy = false
    @Published private(set) var status = "从 GitHub Release 获取经过签名的更新。"
    @Published var automatic = UserDefaults.standard.bool(forKey: "otaAutomaticChecks") {
        didSet {
            UserDefaults.standard.set(automatic, forKey: "otaAutomaticChecks")
            if automatic { checkIfDue() }
        }
    }
    @Published var previews = UserDefaults.standard.object(forKey: "otaIncludePreviews") as? Bool ?? true {
        didSet { UserDefaults.standard.set(previews, forKey: "otaIncludePreviews") }
    }
    @Published private(set) var lastChecked = UserDefaults.standard.object(forKey: "otaLastChecked") as? Date
    private var selectedFeed: URL?
    private var task: Task<Void, Never>?
    private var timer: Timer?
    private var started = false
    private lazy var controller = SPUStandardUpdaterController(startingUpdater: false,
        updaterDelegate: self, userDriverDelegate: nil)

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkIfDue() }
        }
        checkIfDue()
    }

    func stop() { timer?.invalidate(); timer = nil; task?.cancel() }

    private func checkIfDue() {
        guard automatic, Date().timeIntervalSince(lastChecked ?? .distantPast) >= 86400 else { return }
        check(userInitiated: false)
    }

    func check(userInitiated: Bool = true) {
        guard !busy else { return }
        busy = true
        status = "正在检查更新…"
        let includePreviews = previews
        task = Task { [weak self] in
            guard let self else { return }
            do {
                var request = URLRequest(url: URL(string: "https://api.github.com/repos/kai-wu-cortex/touchbar/releases?per_page=100")!)
                request.timeoutInterval = 25
                request.cachePolicy = .reloadIgnoringLocalCacheData
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.setValue("TouchBarLab-OTA", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await URLSession.shared.data(for: request)
                try Task.checkCancellation()
                guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                guard response.statusCode == 200 else {
                    status = response.statusCode == 403 || response.statusCode == 429
                        ? "GitHub 请求频率受限，请稍后重试。" : "更新服务暂不可用（\(response.statusCode)）。"
                    busy = false
                    return
                }
                guard data.count <= 8_388_608 else { throw URLError(.dataLengthExceedsMaximum) }
                let releases = try await Task.detached(priority: .utility) {
                    let decoder = JSONDecoder()
                    decoder.dateDecodingStrategy = .iso8601
                    return try decoder.decode([UpdateRelease].self, from: data)
                }.value
                try Task.checkCancellation()
                #if arch(arm64)
                let architecture = "arm64"
                #else
                let architecture = "x86_64"
                #endif
                lastChecked = Date()
                UserDefaults.standard.set(lastChecked, forKey: "otaLastChecked")
                guard let feed = UpdateRelease.feed(in: releases, previews: includePreviews, architecture: architecture) else {
                    status = "此通道暂未提供适用于本机的 OTA 更新包。可查看 GitHub 发布页。"
                    busy = false
                    return
                }
                selectedFeed = feed
                if !started {
                    try controller.updater.start()
                    started = true
                }
                guard controller.updater.canCheckForUpdates else {
                    status = "更新器正在处理，请稍后重试。"; busy = false; return
                }
                if userInitiated { controller.checkForUpdates(nil) }
                else { controller.updater.checkForUpdatesInBackground() }
            } catch is CancellationError {
                busy = false
            } catch {
                status = "检查失败：\(error.localizedDescription)"
                busy = false
            }
        }
    }

    func feedURLString(for updater: SPUUpdater) -> String? { selectedFeed?.absoluteString }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        status = "发现新版本 \(item.displayVersionString)，请在更新窗口确认安装。"
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        status = "已是当前通道的最新版本。"
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        let failure = error as NSError
        if failure.domain == SUSparkleErrorDomain && failure.code == 1001 {
            status = "已是当前通道的最新版本。"
        } else {
            status = "更新未完成：\(error.localizedDescription)"
        }
        busy = false
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        busy = false
    }
}

struct SoftwareUpdateCard: View {
    @ObservedObject private var updater = SoftwareUpdate.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("软件更新", systemImage: "arrow.triangle.2.circlepath").font(.headline)
                Spacer()
                if updater.busy { ProgressView().controlSize(.small) }
                Button(updater.busy ? "更新处理中…" : "检查更新") { updater.check() }
                    .disabled(updater.busy)
                    .modifier(DashboardGlassButton(prominent: true))
            }
            Text(updater.status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            Toggle("自动检查更新（每天）", isOn: $updater.automatic)
            Toggle("接收预览版更新", isOn: $updater.previews).disabled(updater.busy)
            if let date = updater.lastChecked {
                Text("上次检查：\(date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Text("下载与签名校验后，经你确认安装并重启。")
                Spacer()
                Link("发布记录 ↗", destination: URL(string: "https://github.com/kai-wu-cortex/touchbar/releases")!)
            }.font(.caption).foregroundStyle(.secondary)
        }.padding(22).dashboardSurface()
    }
}
