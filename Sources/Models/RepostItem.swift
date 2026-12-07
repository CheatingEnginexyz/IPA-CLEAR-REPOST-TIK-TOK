import Foundation

enum RepostDeleteStatus: String, Codable, Equatable {
    case pending = "Chờ xóa"
    case deleting = "Đang xóa"
    case deleted = "Đã xóa"
    case alreadyRemoved = "Đã gỡ trước đó"
    case failed = "Lỗi"
    case skipped = "Bỏ qua"
}

struct RepostItem: Identifiable, Codable, Equatable {
    let id: String
    var videoUrl: String
    var authorUniqueId: String
    var authorNickname: String
    var caption: String
    var coverUrl: String?
    var isSelected: Bool = true
    var status: RepostDeleteStatus = .pending
    var statusDetail: String = ""

    var displayAuthor: String {
        if !authorUniqueId.isEmpty {
            return "@\(authorUniqueId)"
        }
        return authorNickname.isEmpty ? "Không rõ tác giả" : authorNickname
    }

    var displayCaption: String {
        let trimmed = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Video #\(id)" : trimmed
    }
}

enum AppWorkflowState: Equatable {
    case idle
    case loggingIn
    case loggedIn
    case scanning
    case readyToDelete
    case deleting
    case paused(reason: String)
    case completed
    case error(message: String)

    var title: String {
        switch self {
        case .idle: return "Chưa đăng nhập"
        case .loggingIn: return "Đang đăng nhập TikTok..."
        case .loggedIn: return "Đã đăng nhập"
        case .scanning: return "Đang quét bài đăng lại..."
        case .readyToDelete: return "Sẵn sàng xóa"
        case .deleting: return "Đang xóa bài đăng lại..."
        case .paused(let reason): return "Tạm dừng: \(reason)"
        case .completed: return "Hoàn tất"
        case .error(let message): return "Lỗi: \(message)"
        }
    }
}
