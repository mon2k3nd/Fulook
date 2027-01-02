# MoveLook V31 · Báo cáo trạng thái triển khai (`STATUS.md`)

## 1. Tổng quan trạng thái
- **Thiết kế khóa V31 (`MoveLook-Native-UI-V31.md`)**: **ĐÃ KHÓA & ĐỐI CHIẾU NATIVE**.
  - 100% Jetpack Compose trên Android (`apps/android`) và 100% SwiftUI trên iOS (`apps/ios`).
  - **Không dùng WebView / HTML / React Native / PWA** cho bất kỳ màn hình nào của ứng dụng.
  - Đúng phông `Manrope-400.ttf` & `Manrope-700.ttf` (`assets/fonts`), đúng 31 icon SVG hai nét hoàn toàn trong suốt (không nền tròn/vuông, không hào quang, `check.svg` vẽ nối tiếp 2 nét trong `500ms`), logo hai mảnh cắt khe âm bằng phép trừ hình học thật (`PathOperation.Difference` / `FillStyle(eoFill: true)`), đường cong chuyển động `6u^5 - 15u^4 + 10u^3` khớp toàn bộ 97 mốc trong `assets/motion/frames.json`, trường 32 đường Bezier + 3 gói dữ liệu, và màn **Báo cáo V31** tự động tính số dòng nguyên vẹn (`resize30` native — không bao giờ cắt nửa dòng).
- **Tính toàn vẹn bộ bàn giao gốc (`SHA256SUMS`)**: **116 / 116 tệp nguyên vẹn (0 tệp bị sửa đổi)**.
- **Hợp đồng dữ liệu & báo cáo (`python qa/contracts.py`)**: **PASS** (`OK • revision, report counts, verification evidence, failure reason, size, cleanup, references`).

---

## 2. Những hạng mục đã sửa theo phản hồi thực tế trên điện thoại
1. **Nút dưới màn hình Máy gửi (`H02`) & Máy nhận (`H03`)**:
   - Đã bỏ hoàn toàn nút `"Chọn ảnh hoặc tệp gửi"` bên máy gửi (vì quyền chọn dữ liệu thuộc về **Máy nhận** sau khi ghép đôi).
   - Hiển thị đúng nút chuẩn thiết kế V31 **`"Dùng cáp USB"`** (`iconName = "usb"`), dẫn vào luồng kiểm tra cáp dữ liệu thực tế `K10` (*"Nối hai máy"*) → kiểm tra `UsbManager` → `K13` (*"Chưa hỗ trợ cáp trên hai máy này · Dùng mã QR"*) nếu phần cứng/cáp không có kênh dữ liệu thực.
2. **Mã QR ghép đôi khi quét bằng điện thoại chưa cài MoveLook (`H04`)**:
   - Trước đây mã QR chứa chuỗi JSON thô nên khi quét bằng Camera mặc định của máy chưa cài app chỉ hiện văn bản/dãy số.
   - Đã nâng cấp `PairingTicket.encodeQrString()` sang định dạng liên kết chuẩn **`http://<IP-LAN>:<onboardPort>/ml#<base64url-ticket>`**:
     - Toàn bộ thông tin bí mật của phiên (`cert` SHA-256, `nonce` một lần, `sid`, cổng TLS) nằm **sau dấu `#` (URL fragment)** nên **không bao giờ** bị gửi trong dòng lệnh HTTP GET, query string, Referer hay log trình duyệt (tuân thủ chặt `docs/03-ENGINE.md` mục 05).
     - Khi **máy chưa cài MoveLook** dùng Camera hệ thống quét mã QR (trên cùng mạng Wi-Fi): trình duyệt mở ngay trang tiếng Việt **`H04 · Mở bằng MoveLook`** từ `MoveLook-H04-Onboard` trên máy gửi, cho phép tải trực tiếp gói cài **MoveLook-V31.apk** từ chính máy gửi qua mạng nội bộ (không cần Internet) hoặc bấm **"Đã cài ứng dụng · Mở MoveLook"** (`movelook://pair#<ticket>`).
     - Khi **máy đã cài MoveLook** quét mã QR trong ứng dụng (hoặc mở qua deep link `movelook://pair#...`): ứng dụng giải mã trực tiếp phần `#fragment` trong bộ nhớ và kết nối thẳng vào kênh **TLS 1.3 ghim chứng chỉ X.509 SHA-256**.

---

## 3. Hiện vật cài đặt & Kết quả Build / Test tự động

| Hạng mục | Đường dẫn / Lệnh | Kết quả |
|---|---|---|
| **Android APK cài đặt thực tế (Debug)** | `apps/android/app/build/outputs/apk/debug/app-debug.apk` | **BUILD SUCCESSFUL** (cài và chạy trực tiếp trên Android) |
| **Android Release APK (R8 Minified, Unsigned)** | `apps/android/app/build/outputs/apk/release/app-release-unsigned.apk` | **BUILD SUCCESSFUL** (`ALLOW_TEST_HARNESS = false`, không có mã demo) |
| **Android Release App Bundle (AAB)** | `apps/android/app/build/outputs/bundle/release/app-release.aab` | **BUILD SUCCESSFUL** |
| **Android Lint** | `:app:lintDebug` | **PASS** (`0 errors`) |
| **Unit + TLS 1.3 Loopback + H04 QR Tests** | `:app:testDebugUnitTest` (`TransferAndProtocolTest`) | **PASS (6/6 tests)**: `MlStreamCopy`, `protocol/send.json` & `receive.json`, 97 frame `frames.json`, đổi tên tránh ghi đè ` (1)`, truyền thật JPEG + PDF đa khối qua TLS 1.3 ghim chứng chỉ + chặn quét lại QR (replay rejection), và kiểm thử máy chưa cài app mở URL QR `H04` không rò rỉ khóa bí mật |
| **Android OS Storage & SHA-256 Read-back Test** | `V31VisualAndGeometryTest#realMediaStoreAndDownloadsCommit...` | **PASS trên Android Emulator (`Pixel_8_Pro`)**: Ghi thật JPEG vào `MediaStore.Images` (`IS_PENDING`) và PDF vào `MediaStore.Downloads`, mở lại `Uri` đích đọc kiểm chứng SHA-256 khớp 100%, phát hiện trùng nội dung không ghi lặp, trùng tên khác nội dung tự đổi hậu tố ` (1)` giữ nguyên tệp cũ |
| **Đối chiếu hình học & Chồng ảnh 50% V31** | `reports/ui/android/<viewport>/` (`390x818`, `320x568`, `430x932`, `600x700`) | Đã xuất đủ 4 tệp `actual_<viewport>.json`, ảnh chụp Compose native, ảnh chồng 50% (`*_overlay.png`) và bản đồ sai khác (`*_diff.png`). Trên `390x818`: 223/225 phần tử đạt `<= 2.0` đơn vị logic (0 sai lệch vị trí Y/chiều cao > 0.7dp; 2 nhãn đơn dòng chênh bề rộng ngang 2.47–3.12dp do khác biệt kerning HarfBuzz Android và DirectWrite Chromium) |
| **Dự án iOS Native SwiftUI** | `apps/ios/MoveLook.xcodeproj` + `apps/ios/Packages/SessionCore` | Đã hoàn thiện đầy đủ mã nguồn SwiftUI V31, C bridge `ml_copy.c`, `Network.framework` TLS, `PhotoKit`/`Contacts`/`EventKit`, `Info.plist`, `PrivacyInfo.xcprivacy`, `AppIcon.appiconset` và `Manrope` |

---

## 4. Các hạng mục `BLOCKED` (do giới hạn môi trường phần cứng hiện tại)
Tuân thủ quy tắc trung thực của `AGENTS.md` và `MoveLook-Antigravity-V31.md` (tuyệt đối không giả tạo bằng chứng phần cứng):
1. **Biên dịch Xcode & Chạy iOS Simulator / Thiết bị iOS thật**: **`BLOCKED`** — Máy phát triển hiện tại chạy Windows, không có macOS và `xcodebuild`.
2. **Nghiệm thu truyền dữ liệu trên 4 cặp điện thoại vật lý (`qa/device/*.json` & `python qa/release_gate.py`)**: **`BLOCKED · Thiếu bằng chứng từ thiết bị thật`** — Cần người kiểm thử cài `app-debug.apk` lên 2 điện thoại thật cùng mạng Wi-Fi (và bản iOS từ macOS/Xcode) để thu thập log thiết bị thật, ảnh chụp mở tệp tại đích và điền hồ sơ nghiệm thu con người theo `qa/device/README.md`.
