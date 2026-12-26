# Báo Cáo Kiểm Thử & Nghiệm Thu Fulook Fold V2 (`docs/foldable/QA.md`)

- **Ứng dụng**: Fulook (`com.fulook.fulook`, version `1.0.5+15`)
- **Phạm vi**: Triển khai hoàn chỉnh kiến trúc Fulook Fold V2 thay thế thiết kế Fold cũ (Adaptive Layout Policy, Session Review + Pin + Ghost + In-Panel Compare, Quick Settings 8 mục, Book Mode, Tabletop/Desk Mode, Cover Landscape Right/Left, Left/Right-Handed Swap, Resizable Divider, Android Jetpack WindowManager `WindowInfoTracker` + `WindowAreaController` + Dual-Surface GL Single-Session CameraX).
- **Môi trường kiểm thử tự động**: Flutter SDK 3.50.0 / Dart 3.14.0 trên Windows, không có máy gập vật lý Galaxy Z Fold8 / Fold8 Ultra kết nối ADB (`adb devices` trống).
- **Nguyên tắc trung thực**: Mọi mục chỉ xác minh được trên phần cứng gập vật lý / OEM extension thật đều được ghi rõ **`CHƯA THỬ`** kèm kịch bản test tay chi tiết.

---

## 1. Bảng Ma Trận Trạng Thái Thiết Bị & Tư Thế

| # | Mã màn | Thiết bị / Kích thước (dp) | Tư thế / Trạng thái | Kỳ vọng chuẩn Fold V2 | Kết quả thực tế | Trạng thái | Ảnh thực tế |
|---|---|---|---|---|---|---|---|
| 1 | Phone | Điện thoại thường (`396×858`) | Dọc tiêu chuẩn (`Reference.webp`) | Giữ nguyên 100% bố cục điện thoại thường, không hiện bảng bên | Khớp 100%, watermark/zoom/shutter/mode giữ nguyên | **PASS** (Widget + Render) | `actual/Phone-Reference.png` |
| 2 | `Fold8-00` | Fold8 ngoài (`416×657` / `1248×1972`) | Đóng dọc | Giống điện thoại thường, sạch sẽ, không chen bảng bên | Không tràn chữ, giữ nguyên trải nghiệm 1 tay | **PASS** (Widget + Render) | `actual/Fold8-00.png` |
| 3 | `Fold8-01` | Fold8 ngoài (`657×416`) | Đóng ngang phải | Thanh công cụ trái, khung ngắm giữa, zoom dưới, chụp phải | Không chồng lấn, chạm nút rõ ràng | **PASS** (Widget + Render) | `actual/Fold8-01.png` |
| 4 | `Fold8-02` | Fold8 trong (`816×616` / `2448×1848`) | Mở phẳng ngang — `Vừa chụp` | Bảng trái `[Vừa chụp \| Chỉnh nhanh]`, thanh kéo ≥48dp, camera phải | Cân đối, ảnh xem lớn + strip 3–5 ảnh + `Ghim`/`Căn lại` | **PASS** (Widget + Render) | `actual/Fold8-02.png` |
| 5 | `Fold8-03` | Fold8 trong (`616×816`) | Mở phẳng dọc — `Vừa chụp` | Bảng bên trái + khung ngắm dọc 3:4 bên phải | Khung ngắm tự thích nghi tỷ lệ dọc, không tràn | **PASS** (Widget + Render) | `actual/Fold8-03.png` |
| 6 | `Fold8-04` | Fold8 trong (`816×616`) | **Book Mode** (bản lề dọc `HALF_OPENED`) | Chia đúng biên bản lề thật + lề an toàn 14dp/bên, tắt kéo thanh chia | Không có widget nào nằm đè bản lề; `canDragDivider == false` | **PASS** (Widget + Render) | `actual/Fold8-04.png` |
| 7 | `Fold8-05` | Fold8 trong (`816×616`) | **Tabletop / Desk Mode** (bản lề ngang) | Nửa trên: công cụ + khung ngắm + zoom; nửa dưới: 38% `Vừa chụp` trái + nút chụp/chỉnh nhanh phải | Không vượt bản lề ngang; chế độ bottom thấp tự chuyển strip gọn | **PASS** (Widget + Render) | `actual/Fold8-05.png` |
| 8 | `Fold8-06` | Fold8 ngoài (`416×657`) | **Màn ngoài Xem trước dọc** (`OPERATION_PRESENT_ON_AREA`) | Nền tối `#111312`, khung camera sạch letterbox, `FULOOK • XEM TRƯỚC`, `Nhìn vào ống kính`, **0 GPS/địa chỉ/album/nút bấm** | UI canvas đạt 100% chuẩn bảo mật; surface GPU thật cần máy gập vật lý | **PASS** (Canvas) / **CHƯA THỬ** (OEM thật) | `actual/Fold8-06.png` |
| 9 | `Fold8-07` | Fold8 ngoài (`416×657`) | **Tự chụp Camera sau** (`OPERATION_TRANSFER_ACTIVITY_TO_AREA`) | Thanh trên (`×`, `Camera sau`, Flash), khung ngắm lật gương, zoom stops, hẹn giờ + chụp + lật gương | UI + state machine + khôi phục camera cũ PASS; transfer OEM thật cần máy thật | **PASS** (Widget + State) / **CHƯA THỬ** (OEM thật) | `actual/Fold8-07.png` |
| 10 | `Fold8-08` | Fold8 trong (`816×616`) | Tab **`Chỉnh nhanh`** | Lưới 2×4 thẻ bo tròn xanh xô thơm khi bật, không nhân đôi cùng lúc với tab `Vừa chụp` | Đủ 8 nút điều khiển thật, gọn đẹp không cuộn thừa ở 616dp | **PASS** (Widget + Render) | `actual/Fold8-08.png` |
| 11 | `Fold8-09` | Fold8 trong (`816×616`) | Màn trong khi **Màn ngoài đang bật** | Nhãn `Màn ngoài đang bật` góc trên trái khung ngắm (chạm tắt ngay) + nút màn ngoài sáng | Hoạt động mượt, tắt/bật không treo hay giật | **PASS** (Widget + Render) | `actual/Fold8-09.png` |
| 12 | `Fold8-10` | Fold8 ngoài (`657×416`) | **Màn ngoài Xem trước ngang** | Letterbox đúng tỷ lệ ngang, nền tối sạch, 0 dữ liệu riêng tư | Đạt chuẩn canvas ngang | **PASS** (Canvas) / **CHƯA THỬ** (OEM thật) | `actual/Fold8-10.png` |
| 13 | `Fold8-11` | Fold8 trong (`816×616`) | **Căn lại góc (Ghost)** đang bật | Ảnh ghim phủ mờ mặc định `32%` (chỉnh `10–60%`), xuyên chạm lấy nét, nhãn `Đã ghim` & `Căn lại • 32%` | Xuyên chạm lấy nét, không đốt vào file lưu, tự tắt khi xóa ảnh mẫu | **PASS** (Widget + Render) | `actual/Fold8-11.png` |
| 14 | `Fold8-12` | Fold8 ngoài (`657×416`) | Đóng ngang trái (xoay 180°) | Đảo cụm nút chụp sang trái, công cụ sang phải, `vfRect` căn giữa không đè rail | Khung ngắm và 2 rail cân chỉnh chuẩn, 0 overlap | **PASS** (Widget + Render) | `actual/Fold8-12.png` |
| 15 | `Fold8-13` | Fold8 trong (`816×616`) | **Đổi cạnh** (tay trái / phải) | Đảo bảng sang phải, camera sang trái, lưu theo lựa chọn người dùng | Đảo mượt, kéo thanh chia hoạt động ngược chiều chính xác | **PASS** (Widget + Render) | `actual/Fold8-13.png` |
| 16 | `Ultra-00` | Ultra ngoài (`360×840` / `1080×2520`) | Đóng dọc dài | Không cắt chữ, không biến dạng thanh mode/zoom | Đạt chuẩn | **PASS** (Widget + Render) | `actual/Ultra-00.png` |
| 17 | `Ultra-03` | Ultra trong (`752×835` / `2256×2504`) | Mở phẳng dọc (gần vuông) | Bảng bên trái + khung ngắm dọc 3:4 bên phải | Đạt chuẩn | **PASS** (Widget + Render) | `actual/Ultra-03.png` |
| 18 | `Ultra-04` | Ultra trong (`752×835`) | Book Mode bản lề dọc | Tránh bản lề 14dp/bên, khóa kéo chia | Đạt chuẩn | **PASS** (Widget + Render) | `actual/Ultra-04.png` |
| 19 | `Ultra-05` | Ultra trong (`835×752`) | Tabletop Mode bản lề ngang | Nửa trên khung ngắm + công cụ/zoom; nửa dưới `Vừa chụp` + nút chụp | Đạt chuẩn | **PASS** (Widget + Render) | `actual/Ultra-05.png` |
| 20 | `Fold8-Dark-02` | Fold8 trong (`816×616`) | Giao diện **Tối dịu (Soft Dark)** | Tôn trọng bảng màu `#0E141B` / `#131B25` của Fulook | Độ tương phản cao, chữ rõ ràng | **PASS** (Widget + Render) | `actual/Fold8-Dark-02.png` |

---

## 2. Kiểm Thử Độ Bền, Chính Sách Bố Cục, Trạng Thái & Quyền Riêng Tư

| Hạng mục kiểm thử | Phạm vi đã chạy tự động | Trạng thái |
|---|---|---|
| Ma trận kích thước dp (`320×568`, `360×840`, `412×652`, `600×800`, `720×800`, `820×620`, `840×360`, đảo W/H, split-screen hẹp) | `test/foldable_v2_core_test.dart` | **PASS** |
| Độ trễ ngưỡng 16dp (`599/600/601dp`, `584/583dp`) chống rung bố cục | `test/foldable_v2_core_test.dart` | **PASS** |
| Bản lề biến thể (`0dp`, `20dp`, lệch tâm `40/60`, ngang/dọc, `FLAT`/`HALF_OPENED`/không có) | `test/foldable_v2_core_test.dart` | **PASS** |
| Cỡ chữ `1.0` / `1.3` / `2.0` (chuyển sang danh sách 1 cột ở `2.0`), ngôn ngữ `vi` / `en` / 7 ngôn ngữ | `test/foldable_v2_core_test.dart`, `test/foldable_v2_ui_and_screenshots_test.dart` | **PASS** |
| Chụp 20 ảnh liên tiếp, ghim ảnh #2, đếm `+18 ảnh mới`, nhảy về ảnh mới nhất, giữ nguyên vị trí/giờ riêng của từng ảnh | `test/foldable_v2_core_test.dart` | **PASS** |
| Trạng thái `Pending → Saved`, lưu lỗi `Failed → Thử lại` không mất ảnh trước đó | `test/foldable_v2_core_test.dart` | **PASS** |
| Xóa ảnh tham chiếu đang ghim / bật Ghost → tự tắt lớp phủ & thông báo rõ | `test/foldable_v2_core_test.dart` | **PASS** |
| 4 tổ hợp capability `WindowAreaController` (`none`, `present-only`, `transfer-only`, `both`) qua Fake provider test-only | `test/foldable_v2_core_test.dart` | **PASS** |
| Ẩn/thay trung thực nút `Màn ngoài` & `Tự chụp` bằng `Bộ lọc` & `Mẫu dấu` khi máy không hỗ trợ | `test/foldable_v2_ui_and_screenshots_test.dart` | **PASS** |
| Loại trừ lẫn nhau: đang bật Dual Preview mà bấm `Tự chụp` → đóng Presentation trước rồi mới Transfer | `test/foldable_v2_core_test.dart`, `test/foldable_v2_ui_and_screenshots_test.dart` | **PASS** |
| Chặn double-tap, xử lý từ chối hộp thoại hệ thống, mất capability giữa phiên, khóa Transfer khi đang quay video | `test/foldable_v2_core_test.dart` | **PASS** |
| Màn che riêng tư (`enterPrivacyCurtain`) khi rời camera / mở xem toàn màn hình / Thư viện / Chia sẻ / Tạm dừng / Khóa máy | `test/foldable_v2_core_test.dart`, `test/foldable_v2_ui_and_screenshots_test.dart`, `FoldableWindowBridge.kt` | **PASS** (Logic + Widget + Native) |
| Đồng bộ tỷ lệ khung hình sang màn ngoài, mở xem toàn màn hình 1 chạm quay lại, lưu video/scan vào phiên, thử lại khi lưu lỗi, khôi phục zoom/flash khi thoát Rear Selfie | `test/foldable_v2_ui_and_screenshots_test.dart`, `camera_screen.dart`, `camera_screen_fold_v2.dart` | **PASS** |
| OpenGL ES xoay đúng `SENSOR_ORIENTATION` + center-crop UV màn ngoài, giữ Dual Preview xuyên qua đổi ống kính (`0.5×`/`1×`/trước), ProGuard `-keep` Jetpack WindowManager | `DualPreviewGlSurfaceProcessor.kt`, `FulookNativeCameraView.kt`, `proguard-rules.pro` | **PASS** (Compile + R8) / **CHƯA THỬ** (Máy gập thật) |
| Chống kẹt hộp thoại OEM `WindowAreaController` (timeout 12 giây cả Kotlin & Dart), màn che riêng tư ngay khi kéo thanh thông báo (`AppLifecycleState.inactive`), tự chuyển `VIDEO→PHOTO→VIDEO` + chạm lấy nét & zoom 2 ngón trên Tự chụp Camera sau, đếm ngược `Stopwatch` đơn điệu, bù lệch bản lề Tabletop khi có banner AdMob, thanh chọn ảnh `TRƯỚC-SAU` & bộ lọc trong chế độ chia đôi, chuẩn tỷ lệ chụp `Full` & quỹ đạo ảnh bay đúng khung ngắm Fold V2 | `test/foldable_v2_core_test.dart`, `test/foldable_v2_ui_and_screenshots_test.dart`, `FoldableWindowBridge.kt`, `camera_screen.dart`, `camera_screen_fold_v2.dart` | **PASS** |
| Khắc phục thực chiến trên máy gập: bỏ kẻ dọc video intro 9:16 trên màn trong/tablet (`FulookIntroOverlay`), nâng cấp màn ngoài sang `TextureView` + `setDefaultBufferSize` + tỷ lệ có dấu chuẩn hết kéo giãn (`RearPreviewPresentationView.kt` + `DualPreviewGlSurfaceProcessor.kt`), mặc định Preview nửa trái full chiều cao (bỏ hẳn thanh pill thừa phía trên, gom vào 1 icon Tỷ lệ/Hướng xổ xuống không xô lệch 0px), ấn trực tiếp ảnh/video để phóng to toàn màn hình, ấn `Căn lại` tự đẩy sang `TRƯỚC-SAU` đúng ảnh đó, giữ ảnh đã ghim khi gập sang màn ngoài (`fold_v2_cover_pinned_chip`), xóa chế độ Tự chụp màn ngoài gây rối (chỉ giữ Xem trước màn ngoài), và tối ưu màn ngoài Fold8 không còn viền đen 2 bên | `test/intro_overlay_test.dart`, `test/foldable_v2_core_test.dart`, `test/foldable_v2_ui_and_screenshots_test.dart` | **PASS** |
| Kiểm tra hồi quy toàn bộ ứng dụng (điện thoại thường, tỷ lệ 4:3/1:1/16:9/Full, Mini-Map, Scan, Pro, SHA-256, l10n) | Toàn bộ 281+ test (`flutter test --no-pub -j 4`) | **PASS** |

---

## 3. Hạng Mục `CHƯA THỬ` Trên Thiết Bị Vật Lý & Kịch Bản Nghiệm Thu Thủ Công

Các mục sau phụ thuộc trực tiếp vào HAL Camera2/CameraX + Jetpack WindowManager OEM Extensions trên máy gập thật (chưa có máy kết nối ADB tại môi trường build):

1. **Dual Screen Preview phần cứng thật (`OPERATION_PRESENT_ON_AREA`) — `CHƯA THỬ` trên máy thật**:
   - Kiểm tra `DualPreviewGlSurfaceProcessor` (CameraX `CameraEffect` + OpenGL ES `OES_EGL_image_external`) render 60fps đồng thời lên `PreviewView` trong và `RearPreviewPresentationView` ngoài trên Galaxy Z Fold / Pixel Fold / Honor / OnePlus Open.
   - Kiểm tra màn hình ngoài letterbox đúng tỷ lệ, không kéo dãn/cắt đầu-chân, đếm ngược đúng từng giây, và tối đen tức thì khi mở Thư viện / Chia sẻ / Cài đặt / bấm nút nguồn khóa màn hình.
2. **Rear Camera Selfie phần cứng thật (`OPERATION_TRANSFER_ACTIVITY_TO_AREA`) — `CHƯA THỬ` trên máy thật**:
   - Xác nhận hộp thoại hệ thống lần đầu, chuyển Activity mượt sang màn ngoài bằng camera sau, chụp ảnh xong đóng `×` quay lại màn trong giữ nguyên phiên camera/zoom/flash.
3. **Liên tục camera khi gập/mở/xoay vật lý đang quay Video & đếm ngược — `CHƯA THỬ` trên máy thật**:
   - Bắt đầu quay video 1080p/4K có âm thanh → gập/mở/xoay ngang máy → kiểm tra file `.mp4` xuất ra không đứt âm, không mất khung hình, không dừng quay.
4. **Đo thời gian thực tế, nhiệt độ & khung hình 60fps kéo thanh chia/chuyển tab trên máy thật — `CHƯA THỬ` trên máy thật**.
