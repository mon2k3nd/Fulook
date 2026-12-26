# Checklist kiểm tra trước khi phát hành Fulook

Sử dụng danh sách này trước mỗi đợt cập nhật lên **Google Play** và **App Store**.

## 1. Quy chuẩn tên thương hiệu & hiển thị
- [ ] **Android (`android/app/src/main/res/values/strings.xml`)**: có `<string name="app_name" translatable="false">Fulook</string>`, không bị ghi đè trong `values-vi` hay các thư mục `values-*` khác.
- [ ] **Android (`AndroidManifest.xml`)**: `<application>` và cả 5 `<activity-alias>` đều dùng `android:label="@string/app_name"`.
- [ ] **iOS (`ios/Runner/Info.plist`)**: `CFBundleDisplayName` = `Fulook`, `CFBundleName` = `Fulook`, `CFBundleLocalizations` đủ `en`, `vi`, `zh-Hans`, `ja`, `ko`, `fr`, `es`.
- [ ] **iOS (`ios/Runner/*.lproj/InfoPlist.strings`)**: cả 7 ngôn ngữ (`en`, `vi`, `zh-Hans`, `ja`, `ko`, `fr`, `es`) đều tồn tại, hợp lệ và **không** ghi đè `CFBundleDisplayName`.
- [ ] **Flutter (`lib/main.dart`)**: `MaterialApp.title` = `'Fulook'`, `supportedLocales` và `localizationsDelegates` (gồm `GlobalCupertinoLocalizations.delegate`) đầy đủ.
- [ ] **Không đổi thông số bảo toàn**: `applicationId` = `com.fulook.fulook`, `PRODUCT_BUNDLE_IDENTIFIER` = `com.fulook.fulook`, `versionCode`/`versionName` đúng kế hoạch, không lộ `key.properties` / `.jks` / `.p12`.

## 2. Metadata cửa hàng
- [ ] **Google Play (Main Store Listing — English US)**: App name = `Fulook: GPS Camera`, mô tả khớp [STORE_METADATA_EN.md](STORE_METADATA_EN.md).
- [ ] **Google Play (Custom Store Listing — Vietnam, Vietnamese)**: App name = `Fulook: Chụp ảnh GPS`, chỉ nhắm quốc gia `Vietnam`, mô tả khớp [STORE_METADATA_VI.md](STORE_METADATA_VI.md).
- [ ] **App Store Connect (Primary English U.S.)**: Name = `Fulook: GPS Camera`, Subtitle & Keywords khớp [STORE_METADATA_EN.md](STORE_METADATA_EN.md).
- [ ] **App Store Connect (Vietnamese)**: Name = `Fulook: Chụp ảnh GPS`, Subtitle & Keywords khớp [STORE_METADATA_VI.md](STORE_METADATA_VI.md).
- [ ] **Các ngôn ngữ khác trên App Store / Google Play** (nếu thêm): giữ nguyên tên quốc tế `Fulook: GPS Camera`, không dịch `Fulook`.
- [ ] **URL pháp lý & hỗ trợ**:
  - Website: `https://fulook.phd.ap.vn/`
  - Hỗ trợ: `https://fulook.phd.ap.vn/#ho-tro`
  - Chính sách Quyền riêng tư: `https://fulook.phd.ap.vn/privacy-policy`
  - Điều khoản Sử dụng: `https://fulook.phd.ap.vn/terms`

## 3. Kiểm thử kỹ thuật & thiết bị thực
- [ ] `flutter analyze --no-pub` trả về **0 lỗi / 0 cảnh báo**.
- [ ] Toàn bộ `flutter test --no-pub -j 4` đạt **100%**.
- [ ] Build Android Debug & Release thành công (`app-debug.apk`, `app-release.aab`), kiểm tra manifest gộp cho thấy `android:label` trỏ `@string/app_name` = `Fulook`.
- [ ] Build iOS trên macOS / GitHub Actions (`ios-build.yml`) thành công, `Runner.app/Info.plist` có `CFBundleDisplayName = Fulook` và đủ 7 thư mục `*.lproj/InfoPlist.strings`.
- [ ] Kiểm thử trên thiết bị Android thật (Tiếng Việt, Tiếng Anh, ngôn ngữ khác — cài mới & cập nhật đè): tên màn hình chính, danh sách app, màn hình đa nhiệm, Thông tin ứng dụng đều là `Fulook`.
- [ ] Kiểm thử trên iPhone thật (Tiếng Việt, Tiếng Anh, ngôn ngữ khác — cài mới & cập nhật đè): tên màn hình chính, Thư viện ứng dụng, Cài đặt iOS, hộp thoại quyền đều đúng ngôn ngữ và tên hiển thị luôn là `Fulook`.
- [ ] Kiểm tra trên iPhone thật: zoom `0.5x ↔ 1x ↔ 2x` mượt không khựng, chụp nhanh thiếu sáng nét, đổi icon mùa âm thầm không hiện thông báo, tài khoản Free bị chặn chụp màn hình và tài khoản Pro chụp màn hình bình thường.

## 4. Rà soát riêng trước khi nộp duyệt iOS Production
- [ ] Thay `GADApplicationIdentifier` mẫu trong `ios/Runner/Info.plist` bằng App ID AdMob iOS thật (nếu bật quảng cáo bản iOS).
- [ ] Cấu hình sản phẩm In-App Purchase (`Fulook Pro`) trong App Store Connect và kiểm tra khôi phục giao dịch (Restore Purchases) bằng tài khoản Sandbox.
- [ ] Kiểm tra Privacy Nutrition Labels khớp với `ios/Runner/PrivacyInfo.xcprivacy`.
