import SwiftUI

struct ContentView: View {
    @ObservedObject var manager: TikTokWebManager
    @State private var selectedTab: Int = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            dashboardTab
                .tabItem {
                    Label("Điều khiển", systemImage: "sparkles.rectangle.stack")
                }
                .tag(0)

            browserTab
                .tabItem {
                    Label("Trình duyệt", systemImage: "safari")
                }
                .tag(1)

            logsTab
                .tabItem {
                    Label("Nhật ký", systemImage: "terminal")
                }
                .tag(2)
        }
        .tint(Color(red: 1.0, green: 0.18, blue: 0.36))
    }

    // MARK: - Dashboard Tab

    private var dashboardTab: some View {
        NavigationStack {
            VStack(spacing: 12) {
                statusHeaderCard
                actionControlsBar
                deletionProgressSection
                repostListSection
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .navigationTitle("TikTok Repost Cleaner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if manager.isLoggedIn {
                        Button("Đăng xuất", role: .destructive) {
                            manager.logout()
                            selectedTab = 1
                        }
                        .font(.caption)
                    } else {
                        Button("Đăng nhập") {
                            manager.startLogin()
                            selectedTab = 1
                        }
                        .font(.caption.bold())
                    }
                }
            }
        }
    }

    private var statusHeaderCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle()
                    .fill(manager.isLoggedIn ? Color.green : Color.orange)
                    .frame(width: 10, height: 10)
                Text(manager.isLoggedIn
                     ? (manager.username.isEmpty ? "Đã đăng nhập TikTok" : "@\(manager.username)")
                     : "Chưa đăng nhập TikTok")
                    .font(.headline)
                Spacer()
                Text("\(manager.reposts.count) bài")
                    .font(.subheadline.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Capsule())
            }

            Text(manager.state.title)
                .font(.caption)
                .foregroundStyle(.secondary)

            if !manager.isLoggedIn {
                Button {
                    manager.startLogin()
                    selectedTab = 1
                } label: {
                    Label("Mở trang đăng nhập TikTok", systemImage: "person.crop.circle.badge.checkmark")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 1.0, green: 0.18, blue: 0.36))
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var actionControlsBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                if manager.state == .scanning {
                    Button {
                        manager.stopScanning()
                    } label: {
                        Label("Dừng quét", systemImage: "stop.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                } else {
                    Button {
                        manager.startScanReposts()
                    } label: {
                        Label("Quét bài đăng lại", systemImage: "magnifyingglass.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                    .disabled(!manager.isLoggedIn || manager.state == .deleting)
                }

                if manager.state == .deleting {
                    Button {
                        manager.pauseDeletion()
                    } label: {
                        Label("Tạm dừng", systemImage: "pause.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                } else if case .paused = manager.state {
                    Button {
                        manager.resumeDeletion()
                    } label: {
                        Label("Tiếp tục", systemImage: "play.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                } else {
                    Button(role: .destructive) {
                        manager.startDeleteSelected()
                    } label: {
                        Label("Xóa (\(manager.selectedCount))", systemImage: "trash.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.9, green: 0.15, blue: 0.3))
                    .disabled(manager.selectedCount == 0 || manager.state == .scanning)
                }
            }

            HStack {
                Text("Độ trễ xóa: \(String(format: "%.1fs", manager.delaySeconds))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Slider(value: $manager.delaySeconds, in: 1.5...8.0, step: 0.5)
                if isDeletingOrPaused {
                    Button("Hủy") {
                        manager.stopAll()
                    }
                    .font(.caption.bold())
                    .foregroundStyle(.red)
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var isDeletingOrPaused: Bool {
        if manager.state == .deleting { return true }
        if case .paused = manager.state { return true }
        return false
    }

    @ViewBuilder
    private var deletionProgressSection: some View {
        let totalSelected = manager.reposts.filter { $0.isSelected }.count
        if totalSelected > 0 && (manager.deletedCount > 0 || manager.failedCount > 0 || manager.state == .deleting) {
            let completed = manager.deletedCount + manager.failedCount
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: Double(completed), total: Double(max(1, totalSelected)))
                    .tint(Color(red: 1.0, green: 0.18, blue: 0.36))
                HStack {
                    Text("Đã xử lý: \(completed)/\(totalSelected)")
                    Spacer()
                    Text("Thành công: \(manager.deletedCount) · Lỗi: \(manager.failedCount)")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
        }
    }

    private var repostListSection: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Danh sách bài đăng lại")
                    .font(.subheadline.bold())
                Spacer()
                if !manager.reposts.isEmpty {
                    Button("Chọn tất cả") { manager.toggleSelectAll(true) }
                        .font(.caption)
                    Text("·").foregroundStyle(.secondary)
                    Button("Bỏ chọn") { manager.toggleSelectAll(false) }
                        .font(.caption)
                }
            }

            if manager.reposts.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "arrow.2.squarepath")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text("Chưa có dữ liệu bài đăng lại")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("Đăng nhập TikTok ở tab Trình duyệt rồi nhấn \"Quét bài đăng lại\".")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .padding()
                Spacer()
            } else {
                List {
                    ForEach($manager.reposts) { $item in
                        repostRow(item: $item)
                    }
                }
                .listStyle(.plain)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private func repostRow(item: Binding<RepostItem>) -> some View {
        HStack(spacing: 10) {
            Button {
                item.wrappedValue.isSelected.toggle()
            } label: {
                Image(systemName: item.wrappedValue.isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(item.wrappedValue.isSelected ? Color(red: 1.0, green: 0.18, blue: 0.36) : .secondary)
                    .font(.title3)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.wrappedValue.displayAuthor)
                    .font(.subheadline.bold())
                    .lineLimit(1)
                Text(item.wrappedValue.displayCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if !item.wrappedValue.statusDetail.isEmpty {
                    Text(item.wrappedValue.statusDetail)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer()

            statusBadge(item.wrappedValue.status)
        }
        .padding(.vertical, 4)
    }

    private func statusBadge(_ status: RepostDeleteStatus) -> some View {
        let color: Color = {
            switch status {
            case .pending: return .gray
            case .deleting: return .blue
            case .deleted, .alreadyRemoved: return .green
            case .failed: return .red
            case .skipped: return .orange
            }
        }()

        return Text(status.rawValue)
            .font(.caption2.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.2))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }

    // MARK: - Browser Tab

    private var browserTab: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button {
                        manager.webView.goBack()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    Button {
                        manager.webView.reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    Text(manager.currentUrlString)
                        .font(.caption2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Kiểm tra đăng nhập") {
                        Task {
                            let ok = await manager.refreshAuthStatus()
                            if ok {
                                selectedTab = 0
                            }
                        }
                    }
                    .font(.caption.bold())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(.secondarySystemBackground))

                WebViewContainer(webView: manager.webView)
            }
            .navigationTitle("TikTok WebView")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Logs Tab

    private var logsTab: some View {
        NavigationStack {
            List(manager.logs, id: \.self) { line in
                Text(line)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
            .listStyle(.plain)
            .navigationTitle("Nhật ký hoạt động")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Xóa log") {
                        manager.clearLogs()
                    }
                    .font(.caption)
                }
            }
        }
    }
}
