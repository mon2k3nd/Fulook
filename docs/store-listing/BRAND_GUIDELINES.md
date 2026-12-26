# Quy chuẩn thương hiệu & đặt tên ứng dụng Fulook

Tài liệu này quy định thống nhất hệ thống tên thương hiệu, tên hiển thị sau khi cài đặt và tên phát hành trên cửa hàng ứng dụng cho dự án **Fulook**.

## 1. Bảng tên chuẩn bắt buộc

| Hạng mục | Giá trị chuẩn | Ghi chú |
| --- | --- | --- |
| **Brand Name (Tên thương hiệu)** | `Fulook` | Không viết hoa toàn bộ (`FULOOK`) trên văn bản UI/truyền thông, không dịch tên thương hiệu. |
| **Application Display Name / Launcher Name** | `Fulook` | Bắt buộc giống nhau trên mọi thiết bị Android, iOS, iPadOS và mọi ngôn ngữ. |
| **Tên cửa hàng Việt Nam** | `Fulook: Chụp ảnh GPS` | Dùng cho Google Play Việt Nam (Custom Store Listing) và App Store bản Tiếng Việt (`vi`). |
| **Tên cửa hàng Quốc tế** | `Fulook: GPS Camera` | Dùng làm tên mặc định trên Google Play (English US) và App Store (English US cùng các ngôn ngữ ngoài tiếng Việt). |
| **Developer Name (Nhà phát triển)** | `PHD Developer` | Giữ nhất quán trên cửa hàng, website và phần Giới thiệu. |
| **Website chính thức** | `https://fulook.phd.ap.vn` | Trang hỗ trợ: `https://fulook.phd.ap.vn/#ho-tro` |
| **Chính sách Quyền riêng tư** | `https://fulook.phd.ap.vn/privacy-policy` | Khai báo giống nhau trên Google Play và App Store Connect. |
| **Điều khoản Sử dụng** | `https://fulook.phd.ap.vn/terms` | Áp dụng cho cả ứng dụng và gói mua trong ứng dụng. |

## 2. Quy tắc nghiêm cấm

- **Không** sáng tạo thêm tên biến thể ngoài đúng 2 tên phát hành: `Fulook: Chụp ảnh GPS` và `Fulook: GPS Camera`.
- **Không** dịch hoặc phiên âm từ `Fulook` sang bất kỳ ngôn ngữ nào.
- **Không** gắn thêm các từ khóa như `Pro`, `Premium`, `AI`, `HD`, `4K` hoặc năm phát hành (`2025`, `2026`...) vào tên ứng dụng trên cửa hàng hay tên biểu tượng ngoài màn hình chính.
- **Không** sử dụng tên dài của cửa hàng làm Launcher Name trên Android hoặc `CFBundleDisplayName` trên iOS/iPadOS.
- **Không** dùng GPS, IP, VPN, SIM hoặc quyền vị trí để tự động thay đổi tên ứng dụng trên thiết bị hay cố tình vượt cơ chế xét duyệt cửa hàng.

## 3. Cấu hình kỹ thuật bảo toàn trong mã nguồn

| Thành phần | Giá trị cố định (không tự ý đổi) |
| --- | --- |
| Android `applicationId` / Package Name | `com.fulook.fulook` |
| iOS `PRODUCT_BUNDLE_IDENTIFIER` | `com.fulook.fulook` |
| Android `android:label` (`<application>` & 5 `<activity-alias>`) | `@string/app_name` → `<string name="app_name" translatable="false">Fulook</string>` |
| iOS `CFBundleDisplayName` & `CFBundleName` | `Fulook` (không ghi đè trong bất kỳ `*.lproj/InfoPlist.strings` nào) |
| Flutter `MaterialApp.title` | `Fulook` (hiển thị chuẩn trên màn hình đa nhiệm) |
| Ngôn ngữ bundle iOS (`CFBundleLocalizations`) | `en`, `vi`, `zh-Hans`, `ja`, `ko`, `fr`, `es` |

## 4. Phạm vi áp dụng trong ứng dụng

- Mọi vị trí hiển thị thương hiệu trong giao diện (màn hình đa nhiệm, chia sẻ tệp, báo cáo, Cài đặt, Trợ giúp/Phản hồi, thông báo, lời giải thích quyền) sử dụng thống nhất **`Fulook`**.
- Thiết kế logo, biểu tượng ứng dụng, tem watermark, màu sắc, bố cục, kiểu chữ và trải nghiệm người dùng được giữ nguyên theo thiết kế hiện hành.
