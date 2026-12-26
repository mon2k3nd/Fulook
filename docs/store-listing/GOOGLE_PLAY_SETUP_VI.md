# Hướng dẫn thiết lập Google Play Console cho Fulook

> **Lưu ý quan trọng:** Cấu hình trong source code chỉ quyết định **tên hiển thị sau khi cài đặt** (`Fulook`). Tên hiển thị trên cửa hàng Google Play (`Fulook: Chụp ảnh GPS` tại Việt Nam và `Fulook: GPS Camera` quốc tế) **bắt buộc thiết lập trực tiếp trong Google Play Console**.

## 1. Kiến trúc phân phối tên theo quốc gia

- **Main Store Listing (Trang thông tin cửa hàng chính — Quốc tế):**
  - **Default language:** `English (United States)` (`en-US`)
  - **App name:** `Fulook: GPS Camera`
  - **Short description & Full description:** Sao chép từ [STORE_METADATA_EN.md](STORE_METADATA_EN.md).
- **Custom Store Listing (Trang thông tin cửa hàng tùy chỉnh — Việt Nam):**
  - **Target country/region:** `Vietnam` (chỉ chọn Việt Nam)
  - **Default language:** `Vietnamese` (`vi`)
  - **App name:** `Fulook: Chụp ảnh GPS`
  - **Short description & Full description:** Sao chép từ [STORE_METADATA_VI.md](STORE_METADATA_VI.md).

Cách thiết lập này ưu tiên phân phối tên theo **quốc gia** tại Google Play: người dùng ở Việt Nam thấy `Fulook: Chụp ảnh GPS`, còn người dùng ở mọi quốc gia khác thấy `Fulook: GPS Camera` và không bị lẫn tên tiếng Việt ở thị trường quốc tế.

## 2. Các bước thao tác trên Google Play Console

### Bước 1: Thiết lập Main Store Listing (Quốc tế)
1. Mở **Google Play Console** → chọn ứng dụng **Fulook** (`com.fulook.fulook`).
2. Vào **Grow users (Phát triển người dùng) → Store presence (Hiện diện trên cửa hàng) → Main store listing (Trang thông tin chính trên cửa hàng)**.
3. Kiểm tra **Default language** là **English (United States)**.
4. Nhập:
   - **App name:** `Fulook: GPS Camera`
   - **Short description:** lấy từ mục `Short Description` trong [STORE_METADATA_EN.md](STORE_METADATA_EN.md) (tối đa 80 ký tự).
   - **Full description:** lấy từ mục `Full Description` trong [STORE_METADATA_EN.md](STORE_METADATA_EN.md) (tối đa 4.000 ký tự).
5. Nhấn **Save (Lưu)**.
6. Nếu muốn thêm bản dịch tiếng Việt ngay trong Main Store Listing: **không** dùng cho quốc tế nếu bạn chỉ muốn tên tiếng Việt xuất hiện tại Việt Nam — hãy dùng **Custom Store Listing** ở Bước 2. (Trường hợp bạn có thêm bản dịch `en-GB`, `fr-FR`, `ja-JP`, `ko-KR`, `es-ES`, `zh-CN` trong Main Store Listing, tất cả đều giữ App name là `Fulook: GPS Camera`.)

### Bước 2: Tạo Custom Store Listing cho thị trường Việt Nam
1. Vào **Store presence → Custom store listings (Trang thông tin tùy chỉnh trên cửa hàng)**.
2. Nhấn **Create custom store listing (Tạo trang thông tin tùy chỉnh)**.
3. Ở phần **Listing details (Chi tiết trang thông tin)**:
   - **Listing name (tên nội bộ):** `Vietnam - Fulook: Chụp ảnh GPS`
   - **Audience / Targeting:** chọn **By country/region** → tích chọn duy nhất **Vietnam**.
   - **Default language:** chọn **Vietnamese (vi)**.
4. Nhập nội dung cửa hàng từ [STORE_METADATA_VI.md](STORE_METADATA_VI.md):
   - **App name:** `Fulook: Chụp ảnh GPS`
   - **Short description:** tối đa 80 ký tự.
   - **Full description:** tối đa 4.000 ký tự.
5. Tải bộ ảnh chụp màn hình / đồ họa tính năng phù hợp (có thể dùng bản tiếng Việt riêng cho Việt Nam).
6. Nhấn **Save (Lưu)** và kiểm tra lại trong **Publishing overview (Tổng quan phát hành)** trước khi gửi duyệt.

### Bước 3: Kiểm tra thông tin liên hệ & pháp lý
1. Vào **Store settings (Cài đặt cửa hàng)**:
   - **Website:** `https://fulook.phd.ap.vn/`
   - **Developer name:** `PHD Developer`
2. Vào **App content → Privacy Policy**:
   - **Privacy Policy URL:** `https://fulook.phd.ap.vn/privacy-policy`
3. Vào **Data safety (An toàn dữ liệu)**:
   - Khai báo trung thực theo hành vi thực tế của app (vị trí GPS xử lý cục bộ để gắn tem & tra địa chỉ khi có mạng; ảnh/video lưu cục bộ trên máy; quảng cáo AdMob trên bản miễn phí; mua hàng trong ứng dụng qua Google Play Billing).
4. Kiểm tra gói `.aab` phát hành giữ nguyên `applicationId = com.fulook.fulook`, khóa ký phát hành hiện tại và `versionCode`/`versionName` đúng kế hoạch.
