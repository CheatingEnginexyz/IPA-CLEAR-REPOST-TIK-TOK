import Foundation
import WebKit
import SwiftUI

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?

    init(delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

@MainActor
final class TikTokWebManager: NSObject, ObservableObject {
    @Published var state: AppWorkflowState = .idle
    @Published var username: String = ""
    @Published var secUid: String = ""
    @Published var isLoggedIn: Bool = false
    @Published var reposts: [RepostItem] = []
    @Published var logs: [String] = []
    @Published var delaySeconds: Double = 2.5
    @Published var currentUrlString: String = "https://www.tiktok.com/login"
    @Published var deletedCount: Int = 0
    @Published var failedCount: Int = 0
    @Published var currentProcessingId: String?

    let webView: WKWebView

    private var scanTask: Task<Void, Never>?
    private var deleteTask: Task<Void, Never>?
    private var navigationContinuation: CheckedContinuation<Void, Never>?
    private var lastNetworkRepostTimestamp: Date?
    private var isPausedFlag: Bool = false
    private var lastRepostActionStatusCode: Int?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.preferredContentMode = .desktop

        let userContentController = WKUserContentController()
        let hookScript = WKUserScript(
            source: TikTokScripts.networkHookJS,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        userContentController.addUserScript(hookScript)
        config.userContentController = userContentController

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.customUserAgent = TikTokScripts.desktopUserAgent
        wv.allowsBackForwardNavigationGestures = true
        self.webView = wv

        super.init()

        let weakHandler = WeakScriptMessageHandler(delegate: self)
        userContentController.add(weakHandler, name: "tiktokBridge")
        wv.navigationDelegate = self
        wv.uiDelegate = self

        appendLog("Khởi tạo WebKit Engine (Desktop Mode).")
        startLogin()
    }

    deinit {
        scanTask?.cancel()
        deleteTask?.cancel()
    }

    // MARK: - Logging & Helpers

    func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let line = "[\(formatter.string(from: Date()))] \(message)"
        logs.insert(line, at: 0)
        if logs.count > 200 {
            logs.removeLast(logs.count - 200)
        }
    }

    var selectedCount: Int {
        reposts.filter { $0.isSelected && ($0.status == .pending || $0.status == .failed) }.count
    }

    func toggleSelectAll(_ selectAll: Bool) {
        for index in reposts.indices {
            reposts[index].isSelected = selectAll
        }
    }

    func clearLogs() {
        logs.removeAll()
    }

    // MARK: - Auth

    func startLogin() {
        stopTasks()
        state = .loggingIn
        appendLog("Mở trang đăng nhập TikTok...")
        loadURL("https://www.tiktok.com/login")
    }

    func logout() {
        stopTasks()
        let dataStore = webView.configuration.websiteDataStore
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        dataStore.fetchDataRecords(ofTypes: types) { [weak self] records in
            let tiktokRecords = records.filter { $0.displayName.lowercased().contains("tiktok") }
            dataStore.removeData(ofTypes: types, for: tiktokRecords) { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.isLoggedIn = false
                    self.username = ""
                    self.secUid = ""
                    self.reposts.removeAll()
                    self.deletedCount = 0
                    self.failedCount = 0
                    self.state = .idle
                    self.appendLog("Đã đăng xuất và xóa phiên TikTok.")
                    self.startLogin()
                }
            }
        }
    }

    func refreshAuthStatus() async -> Bool {
        guard let jsonStr = await evaluateStringJS(TikTokScripts.checkAuthJS),
              let data = jsonStr.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return isLoggedIn
        }

        let logged = obj["loggedIn"] as? Bool ?? false
        let user = obj["username"] as? String ?? ""
        let sec = obj["secUid"] as? String ?? ""
        let hasCaptcha = obj["hasCaptcha"] as? Bool ?? false

        if hasCaptcha {
            state = .paused(reason: "Cần xác minh Captcha trên WebView")
            appendLog("Phát hiện Captcha — hãy hoàn thành xác minh trong tab Trình duyệt.")
            return false
        }

        if !user.isEmpty {
            username = user
        }
        if !sec.isEmpty {
            secUid = sec
        }

        if logged {
            let wasLoggedIn = isLoggedIn
            isLoggedIn = true
            if state == .idle || state == .loggingIn {
                state = reposts.isEmpty ? .loggedIn : .readyToDelete
            }
            if !wasLoggedIn {
                appendLog("Đăng nhập thành công: \(username.isEmpty ? "(tài khoản đã xác thực)" : "@\(username)")")
            }
        }
        return logged
    }

    // MARK: - Scan Reposts

    func startScanReposts() {
        stopTasks()
        reposts.removeAll()
        deletedCount = 0
        failedCount = 0
        isPausedFlag = false
        state = .scanning
        appendLog("Bắt đầu quét tất cả bài đăng lại...")

        scanTask = Task { [weak self] in
            guard let self else { return }

            let authed = await self.refreshAuthStatus()
            if !authed {
                // Try navigating to tiktok.com once to inspect session
                await self.navigateAndWait("https://www.tiktok.com")
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                let recheck = await self.refreshAuthStatus()
                if !recheck {
                    self.state = .error(message: "Chưa đăng nhập TikTok. Hãy đăng nhập trong tab Trình duyệt.")
                    self.appendLog("Chưa phát hiện phiên đăng nhập hợp lệ.")
                    return
                }
            }

            let targetProfileURL: String
            if !self.username.isEmpty {
                targetProfileURL = "https://www.tiktok.com/@\(self.username)"
            } else {
                targetProfileURL = "https://www.tiktok.com/profile"
            }

            self.appendLog("Đang mở trang cá nhân: \(targetProfileURL)")
            await self.navigateAndWait(targetProfileURL)
            try? await Task.sleep(nanoseconds: 2_000_000_000)

            var idleScrollRounds = 0
            let maxIdleRounds = 5
            let maxTotalRounds = 120

            for round in 1...maxTotalRounds {
                if Task.isCancelled { break }

                guard let raw = await self.evaluateStringJS(TikTokScripts.scanRepostsStepJS),
                      let data = raw.data(using: .utf8),
                      let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    continue
                }

                if (result["hasCaptcha"] as? Bool) == true {
                    self.state = .paused(reason: "Cần xác minh Captcha khi quét")
                    self.appendLog("Phát hiện Captcha khi quét. Mở tab Trình duyệt để xác minh.")
                    return
                }

                let tabFound = result["tabFound"] as? Bool ?? false
                let tabClicked = result["tabClicked"] as? Bool ?? false
                let atBottom = result["atBottom"] as? Bool ?? false

                if round == 1 && !tabFound {
                    self.appendLog("Chưa thấy tab Đăng lại, đợi trang tải thêm...")
                } else if tabClicked {
                    self.appendLog("Đã chuyển sang tab Bài đăng lại (Reposts). Đang tải danh sách...")
                    try? await Task.sleep(nanoseconds: 1_800_000_000)
                }

                let beforeCount = self.reposts.count
                if let domItems = result["items"] as? [[String: Any]] {
                    self.mergeScannedItems(domItems)
                }
                let addedNow = self.reposts.count - beforeCount
                let recentNetworkBatch = self.lastNetworkRepostTimestamp.map { Date().timeIntervalSince($0) < 2.2 } ?? false

                if addedNow > 0 || recentNetworkBatch || tabClicked {
                    idleScrollRounds = 0
                    if addedNow > 0 {
                        self.appendLog("Đã quét được \(self.reposts.count) bài đăng lại...")
                    }
                } else if atBottom {
                    idleScrollRounds += 1
                } else {
                    idleScrollRounds += 1
                }

                if idleScrollRounds >= maxIdleRounds && atBottom {
                    break
                }

                try? await Task.sleep(nanoseconds: 1_400_000_000)
            }

            if Task.isCancelled { return }

            if self.reposts.isEmpty {
                self.state = .loggedIn
                self.appendLog("Quét xong: Không tìm thấy bài đăng lại nào (hoặc tab Reposts trống).")
            } else {
                self.state = .readyToDelete
                self.appendLog("Hoàn tất quét: Tìm thấy tổng cộng \(self.reposts.count) bài đăng lại.")
            }
        }
    }

    func stopScanning() {
        scanTask?.cancel()
        scanTask = nil
        if reposts.isEmpty {
            state = isLoggedIn ? .loggedIn : .idle
        } else {
            state = .readyToDelete
        }
        appendLog("Đã dừng quét. Hiện có \(reposts.count) bài đăng lại.")
    }

    // MARK: - Delete Reposts

    func startDeleteSelected() {
        let targets = reposts.filter { $0.isSelected && ($0.status == .pending || $0.status == .failed) }
        guard !targets.isEmpty else {
            appendLog("Không có bài đăng lại nào được chọn để xóa.")
            return
        }

        stopTasks()
        isPausedFlag = false
        state = .deleting
        appendLog("Bắt đầu xóa \(targets.count) bài đăng lại (độ trễ \(String(format: "%.1fs", delaySeconds)))...")

        deleteTask = Task { [weak self] in
            guard let self else { return }

            for target in targets {
                if Task.isCancelled { break }

                while self.isPausedFlag && !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                }
                if Task.isCancelled { break }

                guard let idx = self.reposts.firstIndex(where: { $0.id == target.id }) else { continue }
                self.currentProcessingId = target.id
                self.reposts[idx].status = .deleting
                self.reposts[idx].statusDetail = "Đang mở video..."
                self.lastRepostActionStatusCode = nil

                await self.navigateAndWait(target.videoUrl)
                try? await Task.sleep(nanoseconds: 1_200_000_000)

                if Task.isCancelled { break }

                let outcome = await self.executeRemoveOnCurrentPage()
                guard let currentIdx = self.reposts.firstIndex(where: { $0.id == target.id }) else { continue }

                switch outcome.status {
                case "removed":
                    if let code = self.lastRepostActionStatusCode, code != 0 {
                        self.reposts[currentIdx].status = .failed
                        self.reposts[currentIdx].statusDetail = "Server trả về mã lỗi \(code)"
                        self.failedCount += 1
                        self.appendLog("Lỗi xóa #\(target.id): mã lỗi \(code)")
                    } else {
                        self.reposts[currentIdx].status = .deleted
                        self.reposts[currentIdx].statusDetail = outcome.detail
                        self.deletedCount += 1
                        self.appendLog("Đã xóa đăng lại: \(target.displayAuthor) (#\(target.id))")
                    }
                case "already_removed":
                    self.reposts[currentIdx].status = .alreadyRemoved
                    self.reposts[currentIdx].statusDetail = outcome.detail
                    self.deletedCount += 1
                    self.appendLog("Đã gỡ trước đó: #\(target.id)")
                case "captcha":
                    self.reposts[currentIdx].status = .pending
                    self.reposts[currentIdx].statusDetail = outcome.detail
                    self.isPausedFlag = true
                    self.state = .paused(reason: "Captcha — hãy giải trong tab Trình duyệt rồi nhấn Tiếp tục")
                    self.appendLog("Tạm dừng do Captcha tại #\(target.id).")
                    while self.isPausedFlag && !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 500_000_000)
                    }
                default:
                    self.reposts[currentIdx].status = .failed
                    self.reposts[currentIdx].statusDetail = outcome.detail
                    self.failedCount += 1
                    self.appendLog("Thất bại #\(target.id): \(outcome.detail)")
                }

                self.currentProcessingId = nil

                if !Task.isCancelled {
                    let jitter = Double.random(in: 0.15...0.75)
                    let totalDelayNs = UInt64((self.delaySeconds + jitter) * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: totalDelayNs)
                }
            }

            self.currentProcessingId = nil
            if !Task.isCancelled {
                self.state = .completed
                self.appendLog("Hoàn tất quá trình xóa: \(self.deletedCount) thành công, \(self.failedCount) lỗi.")
            }
        }
    }

    func pauseDeletion() {
        isPausedFlag = true
        state = .paused(reason: "Người dùng tạm dừng")
        appendLog("Đã tạm dừng quá trình xóa.")
    }

    func resumeDeletion() {
        isPausedFlag = false
        state = .deleting
        appendLog("Tiếp tục xóa bài đăng lại...")
    }

    func stopAll() {
        stopTasks()
        currentProcessingId = nil
        state = reposts.isEmpty ? (isLoggedIn ? .loggedIn : .idle) : .readyToDelete
        appendLog("Đã dừng tác vụ hiện tại.")
    }

    private func stopTasks() {
        scanTask?.cancel()
        scanTask = nil
        deleteTask?.cancel()
        deleteTask = nil
        isPausedFlag = false
    }

    // MARK: - WebKit Evaluation & Navigation

    private func loadURL(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        webView.load(request)
    }

    private func navigateAndWait(_ urlString: String) async {
        guard let url = URL(string: urlString) else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            navigationContinuation?.resume()
            navigationContinuation = continuation

            var request = URLRequest(url: url)
            request.timeoutInterval = 25
            webView.load(request)

            // Fallback timeout in case didFinish never fires on SPA routes
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                if let cont = self?.navigationContinuation {
                    self?.navigationContinuation = nil
                    cont.resume()
                }
            }
        }
    }

    private func evaluateStringJS(_ script: String) async -> String? {
        await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(script) { result, _ in
                continuation.resume(returning: result as? String)
            }
        }
    }

    private func executeRemoveOnCurrentPage() async -> (status: String, detail: String) {
        do {
            let result = try await webView.callAsyncJavaScript(
                TikTokScripts.removeCurrentRepostAsyncJS,
                arguments: [:],
                in: nil,
                contentWorld: .page
            )
            if let raw = result as? String,
               let data = raw.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let status = json["status"] as? String ?? "error"
                let detail = json["detail"] as? String ?? ""
                return (status, detail)
            }
            return ("error", "Phản hồi JS không hợp lệ")
        } catch {
            return ("error", error.localizedDescription)
        }
    }

    private func mergeScannedItems(_ rawItems: [[String: Any]]) {
        for dict in rawItems {
            guard let id = dict["id"] as? String, !id.isEmpty else { continue }
            let videoUrl = dict["videoUrl"] as? String ?? "https://www.tiktok.com/@/video/\(id)"
            let authorUniqueId = dict["authorUniqueId"] as? String ?? ""
            let authorNickname = dict["authorNickname"] as? String ?? ""
            let caption = dict["caption"] as? String ?? ""
            let coverUrl = dict["coverUrl"] as? String

            if let existingIdx = reposts.firstIndex(where: { $0.id == id }) {
                if reposts[existingIdx].authorUniqueId.isEmpty && !authorUniqueId.isEmpty {
                    reposts[existingIdx].authorUniqueId = authorUniqueId
                    reposts[existingIdx].videoUrl = videoUrl
                }
                if reposts[existingIdx].authorNickname.isEmpty && !authorNickname.isEmpty {
                    reposts[existingIdx].authorNickname = authorNickname
                }
                if reposts[existingIdx].caption.isEmpty && !caption.isEmpty {
                    reposts[existingIdx].caption = caption
                }
                if (reposts[existingIdx].coverUrl ?? "").isEmpty, let coverUrl, !coverUrl.isEmpty {
                    reposts[existingIdx].coverUrl = coverUrl
                }
            } else {
                reposts.append(
                    RepostItem(
                        id: id,
                        videoUrl: videoUrl,
                        authorUniqueId: authorUniqueId,
                        authorNickname: authorNickname,
                        caption: caption,
                        coverUrl: coverUrl
                    )
                )
            }
        }
    }
}

// MARK: - WKScriptMessageHandler

extension TikTokWebManager: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "tiktokBridge",
              let body = message.body as? [String: Any],
              let type = body["type"] as? String else {
            return
        }

        switch type {
        case "repostBatch":
            lastNetworkRepostTimestamp = Date()
            if let items = body["items"] as? [[String: Any]] {
                mergeScannedItems(items)
            }
        case "authInfo":
            let user = body["username"] as? String ?? ""
            let sec = body["secUid"] as? String ?? ""
            if !user.isEmpty { username = user }
            if !sec.isEmpty { secUid = sec }
            if body["loggedIn"] as? Bool == true {
                isLoggedIn = true
                if state == .loggingIn || state == .idle {
                    state = .loggedIn
                }
            }
        case "repostActionResponse":
            if let code = body["statusCode"] as? Int {
                lastRepostActionStatusCode = code
            }
        default:
            break
        }
    }
}

// MARK: - WKNavigationDelegate & WKUIDelegate

extension TikTokWebManager: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        currentUrlString = webView.url?.absoluteString ?? currentUrlString
        if let cont = navigationContinuation {
            navigationContinuation = nil
            cont.resume()
        }

        Task { @MainActor [weak self] in
            _ = await self?.refreshAuthStatus()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if let cont = navigationContinuation {
            navigationContinuation = nil
            cont.resume()
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if let cont = navigationContinuation {
            navigationContinuation = nil
            cont.resume()
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }

        let scheme = (url.scheme ?? "").lowercased()
        // Block deep links (tiktok://, snssdk1233://, itms-apps://) from bouncing out of WKWebView
        if scheme != "http" && scheme != "https" && scheme != "about" && scheme != "blob" {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // Keep OAuth/popups inside the same WebView
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }
}
