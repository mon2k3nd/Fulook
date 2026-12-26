# Hướng dẫn thiết lập App Store Connect cho Fulook (iOS & iPadOS)

> **Lưu ý quan trọng:** Tên hiển thị sau khi cài đặt trên iPhone/iPad (`Fulook`) được cấu hình trong `ios/Runner/Info.plist` (`CFBundleDisplayName = Fulook`). Tên hiển thị trên App Store (`Fulook: GPS Camera` bản Quốc tế và `Fulook: Chụp ảnh GPS` bản Tiếng Việt) **bắt buộc cấu hình trực tiếp trong App Store Connect** theo cơ chế localization chính thức của Apple.

## 1. Cấu hình ngôn ngữ trên App Store Connect

- **Primary Language (Ngôn ngữ chính):** `English (U.S.)`
  - **Name (tối đa 30 ký tự):** `Fulook: GPS Camera` (18 ký tự)
  - **Subtitle (tối đa 30 ký tự):** lấy từ [STORE_METADATA_EN.md](STORE_METADATA_EN.md)
- **Localization Tiếng Việt (`Vietnamese`):**
  - **Name (tối đa 30 ký tự):** `Fulook: Chụp ảnh GPS` (20 ký tự)
  - **Subtitle (tối đa 30 ký tự):** lấy từ [STORE_METADATA_VI.md](STORE_METADATA_VI.md)
- **Các ngôn ngữ khác (nếu thêm trên App Store Connect, ví dụ `Chinese (Simplified)`, `Japanese`, `Korean`, `French`, `Spanish`):**
  - **Name:** giữ nguyên tên quốc tế **`Fulook: GPS Camera`**.
  - Không tự ý dịch `Fulook` hoặc thêm từ khóa thừa (`Pro`, `Premium`, `AI`, `HD`, `4K`, năm phát hành).

## 2. Các bước thao tác trên App Store Connect

### Bước 1: Thiết lập thông tin chung (App Information)
1. Đăng nhập **App Store Connect** → **Apps** → chọn **Fulook** (Bundle ID: `com.fulook.fulook`).
2. Vào **App Information (Thông tin ứng dụng)**:
   - Kiểm tra **Primary Language** là **English (U.S.)**.
   - Tại ngôn ngữ **English (U.S.)**:
     - **Name:** `Fulook: GPS Camera`
     - **Subtitle:** `Timestamp, Map & PDF Scanner` (28 ký tự — xem chi tiết tại [STORE_METADATA_EN.md](STORE_METADATA_EN.md))
   - Mở menu chọn ngôn ngữ góc trên bên phải → thêm **Vietnamese**:
     - **Name:** `Fulook: Chụp ảnh GPS`
     - **Subtitle:** `Tem thời gian, Bản đồ & Scan` (28 ký tự — xem chi tiết tại [STORE_METADATA_VI.md](STORE_METADATA_VI.md))
   - Nhấn **Save (Lưu)**.

### Bước 2: Thiết lập mô tả, từ khóa & liên kết cho bản phát hành (iOS App Version)
1. Chọn phiên bản iOS sắp phát hành (ví dụ `1.0.5`).
2. Ở ngôn ngữ **English (U.S.)**, điền từ [STORE_METADATA_EN.md](STORE_METADATA_EN.md):
   - **Promotional Text / Description / Keywords** (Keywords tối đa 100 ký tự, phân tách bằng dấu phẩy, không khoảng trắng thừa, không lặp lại từ đã có trong Name/Subtitle).
   - **Support URL:** `https://fulook.phd.ap.vn/#ho-tro`
   - **Marketing URL:** `https://fulook.phd.ap.vn/`
3. Chuyển sang ngôn ngữ **Vietnamese**, điền từ [STORE_METADATA_VI.md](STORE_METADATA_VI.md):
   - **Description / Keywords**
   - **Support URL:** `https://fulook.phd.ap.vn/#ho-tro`
   - **Marketing URL:** `https://fulook.phd.ap.vn/`
4. Vào **App Privacy (Quyền riêng tư của ứng dụng)**:
   - **Privacy Policy URL:** `https://fulook.phd.ap.vn/privacy-policy`
   - Khai báo chính xác dữ liệu sử dụng (vị trí chính xác chỉ phục vụ tính năng gắn tem GPS & tra địa chỉ; ảnh/video lưu cục bộ trên máy; khớp với tệp `ios/Runner/PrivacyInfo.xcprivacy`).

### Bước 3: Lưu ý quan trọng trước khi nộp App Store Review
- Trong mã nguồn, tệp [Info.plist](../../ios/Runner/Info.plist) đã khai báo `CFBundleDisplayName = Fulook`, `CFBundleName = Fulook` và `CFBundleLocalizations` đủ 7 ngôn ngữ (`en`, `vi`, `zh-Hans`, `ja`, `ko`, `fr`, `es`); tất cả các tệp `*.lproj/InfoPlist.strings` **không** ghi đè `CFBundleDisplayName` nên màn hình chính iPhone/iPad luôn hiển thị `Fulook`.
- **Không** dùng GPS/IP/VPN/SIM để tự đổi tên ứng dụng trên thiết bị.
- Trước khi bật quảng cáo thật trên iOS release, nhớ thay `GADApplicationIdentifier` mẫu trong `ios/Runner/Info.plist` bằng App ID AdMob iOS chính thức của PHD Developer và cấu hình secret đơn vị quảng cáo iOS trong GitHub Actions (khi chưa cấu hình, bản release iOS tự tắt quảng cáo an toàn).
- Kiểm tra cấu hình In-App Purchase (`Fulook Pro`) đã được tạo và gắn vào phiên bản nộp duyệt trong App Store Connect.
