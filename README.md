# TikTok Repost Cleaner (iOS IPA)

Ứng dụng iOS (`SwiftUI` + `WKWebView`) hỗ trợ:
1. Đăng nhập trực tiếp tài khoản TikTok qua `WKWebView` (lưu cookie phiên an toàn trên thiết bị, hỗ trợ 2FA / Captcha thủ công).
2. Tự động quét tất cả bài đăng lại (`Reposts` / `Đăng lại`) thông qua hook API `/api/repost/item_list` kết hợp quét DOM khi cuộn trang.
3. Chọn lọc hoặc xóa hàng loạt các bài đăng lại đã quét với độ trễ tùy chỉnh (`1.5s - 8.0s`), hỗ trợ Tạm dừng / Tiếp tục / Hủy.

## Build ra file `.ipa`

> Yêu cầu macOS + Xcode (hoặc GitHub Actions `macos-15`), vì Windows không có Xcode / iOS SDK để biên dịch binary ARM64 Mach-O.

### Cách 1: Build tự động trên GitHub Actions (không cần máy Mac)
1. Push thư mục `TikTokRepostCleaner` lên một repo GitHub.
2. Vào tab **Actions** -> chạy workflow **Build Unsigned IPA** (hoặc tự động chạy khi push lên `main`/`master`).
3. Tải artifact `TikTokRepostCleaner-ipa` để lấy file `TikTokRepostCleaner.ipa`.

### Cách 2: Build trực tiếp trên macOS
```bash
chmod +x build_ipa.sh
./build_ipa.sh
```
File đầu ra: `TikTokRepostCleaner.ipa` (unsigned IPA, cài qua TrollStore, AltStore, SideStore, Sideloadly hoặc ESign).
