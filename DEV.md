# MoveLook V31 · Hướng dẫn phát triển & Build (`DEV.md`)

## 1. Kiến trúc & Ràng buộc khóa thiết kế V31
- **Android Native**: `apps/android` — Kotlin `2.3.21`, Jetpack Compose (`compose-bom:2026.06.01`), Android Gradle Plugin `8.13.2`, Gradle `8.14.4`, `compileSdk = 35`, `targetSdk = 35`, `minSdk = 26`.
- **iOS Native**: `apps/ios` — Swift `5.10`, SwiftUI (`iOS 16.4+`), `MoveLook.xcodeproj` + Swift Package `Packages/SessionCore` (nhúng trực tiếp lõi C `CMoveLookCore` từ `native/core/ml_copy.c`).
- **Tuyệt đối không dùng WebView / HTML**: Toàn bộ màn hình, logo hai mảnh có khe âm (`PathOperation.Difference` / `FillStyle(eoFill: true)`), chuyển động `6u^5 - 15u^4 + 10u^3`, 32 đường Bezier dòng chảy + 3 gói dữ liệu, 31 icon SVG hai nét trong suốt (không nền, không halo, `check.svg` vẽ 2 nét nối tiếp 500ms) và màn Báo cáo V31 (`resize30` chỉ hiển thị số dòng nguyên vẹn, không cắt nửa hàng) đều được vẽ 100% bằng primitive đồ họa native.
- **Tách biệt hoàn toàn mã kiểm thử và phát hành**:
  - `BuildConfig.ALLOW_TEST_HARNESS = false` trên cấu hình `release` (bật R8 `isMinifyEnabled = true`, `isShrinkResources = true`).
  - Mọi dữ liệu đối chiếu giao diện V31 chỉ nằm trong `app/src/androidTest` và `MoveLookTests`, không tồn tại đường gọi dữ liệu mẫu trong binary sản phẩm.

## 2. Môi trường đã xác minh trên máy phát triển
- **Hệ điều hành**: Windows (PowerShell 5.1)
- **JDK**: Eclipse Adoptium JDK `17.0.20.8-hotspot` (`C:\Program Files\Eclipse Adoptium\jdk-17.0.20.8-hotspot`)
- **Android SDK**: `C:\Users\Asus\AppData\Local\Android\Sdk` (Platforms 33–37, Build-Tools `35.0.0` & `36.0.0`, Emulator `37.2.12.0`, AVD `Pixel_8_Pro`)
- **Python**: `3.12.16` (kèm `Pillow`, `numpy` phục vụ `qa/contracts.py`, `qa/compare_layout.py`, `qa/release_gate.py`)

## 3. Lệnh Build & Kiểm thử Android Native (từ thư mục sạch)

```powershell
$env:JAVA_HOME = "C:\Program Files\Eclipse Adoptium\jdk-17.0.20.8-hotspot"
Set-Location "MoveLook-Native-V31\apps\android"

# 1. Build APK cài đặt thử (Debug) + bản ứng viên phát hành (Release APK & AAB, chưa ký khóa phát hành)
.\gradlew.bat :app:assembleDebug :app:assembleRelease :app:bundleRelease :app:lintDebug --console=plain

# 2. Chạy kiểm thử đơn vị + truyền tệp JPEG/PDF thật qua TLS 1.3 ghim chứng chỉ X.509 SHA-256 + 97 mẫu chuyển động frames.json
.\gradlew.bat :app:testDebugUnitTest --console=plain
```

- **Đầu ra APK cài đặt được ngay trên điện thoại Android thật**:
  - `apps/android/app/build/outputs/apk/debug/app-debug.apk`
- **Đầu ra Release (đã qua R8/Shrinker, không chứa khóa ký trong repo)**:
  - `apps/android/app/build/outputs/apk/release/app-release-unsigned.apk`
  - `apps/android/app/build/outputs/bundle/release/app-release.aab`

## 4. Vòng đối chiếu hình học & hình ảnh V31 trên Android Emulator

```powershell
$adb = "C:\Users\Asus\AppData\Local\Android\Sdk\platform-tools\adb.exe"
& $adb install -r "apps\android\app\build\outputs\apk\debug\app-debug.apk"
& $adb install -r "apps\android\app\build\outputs\apk\androidTest\debug\app-debug-androidTest.apk"
& $adb shell am instrument -w com.movelook.app.test/androidx.test.runner.AndroidJUnitRunner
& $adb pull "/sdcard/Android/data/com.movelook.app/files/v31_qa/." "reports\ui\android"

# Đối chiếu tọa độ đơn vị logic với chuẩn khóa V31
python qa/compare_layout.py 390x818 reports/ui/android/actual_390x818.json
python qa/compare_layout.py 320x568 reports/ui/android/actual_320x568.json
python qa/compare_layout.py 430x932 reports/ui/android/actual_430x932.json
python qa/compare_layout.py 600x700 reports/ui/android/actual_600x700.json
```

## 5. Lệnh Build & Kiểm thử iOS Native (trên máy macOS có Xcode 15.4+)

```bash
cd MoveLook-Native-V31/apps/ios/Packages/SessionCore
swift test

cd ../..
xcodebuild -project MoveLook.xcodeproj -scheme MoveLook -destination "platform=iOS Simulator,name=iPhone 15" build
```

## 6. Kiểm tra hợp đồng & cổng phát hành

```powershell
Set-Location "MoveLook-Native-V31"
python qa/contracts.py
python qa/release_gate.py
```
