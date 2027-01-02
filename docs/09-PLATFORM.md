# Bản đồ khả năng và kế hoạch khởi tạo

Chọn mặc định hai ứng dụng native với giao diện Kotlin + Jetpack Compose và Swift + SwiftUI. Đây là quyết định triển khai đề xuất khi thư mục chưa có mã. Dùng cùng giao thức, fixtures, trạng thái và tài nguyên. Giữ mỗi API thiết bị trong adapter. Không dùng WebView làm sản phẩm.

| Cặp máy | Kênh đầu tiên cần làm thật | Dữ liệu thử trước | Ranh giới phải hiển thị trước |
|---|---|---|---|
| Android → Android | LAN đã xác thực, thử Direct khi có thiết bị | JPEG, PDF, vCard | Quyền bộ nhớ, vùng riêng, launcher, ứng dụng chia gói |
| Android → iOS | LAN đã xác thực | JPEG vào Ảnh và PDF vào Tệp | Đường dẫn Android thành album hoặc vị trí trong Tệp. Không cài APK |
| iOS → Android | LAN đã xác thực | Ảnh đã có cục bộ, tệp do người dùng chọn | Không quét mọi app iPhone. Không hứa giữ đường dẫn ẩn. Không nhập bản sao lưu iCloud bằng Apple ID |
| iOS → iOS | LAN đã xác thực | Ảnh và tài liệu được cấp quyền | Tư vấn Quick Start khi ưu tiên khôi phục thiết bị. Không đọc container ứng dụng khác |

## Cây mã cần tạo

- apps/android gồm app, core-session, transport, storage, permissions, ui, test-fixtures. Tạo Gradle wrapper và phiên bản theo bộ Android SDK sẵn có. Chạy :app:assembleDebug, :app:testDebugUnitTest, lint và connectedDebugAndroidTest nếu có thiết bị. Quyền manifest chỉ thêm theo chức năng đã cài. Phần mềm test không được vào release.
- apps/ios gồm MoveLook.xcodeproj, MoveLook, MoveLookTests, MoveLookUITests, Packages/SessionCore. Dựng trên macOS, dùng scheme MoveLook và simulator đang có. Kiểm tra xcodebuild -list, xcodebuild -showdestinations rồi build và test theo destination khả dụng. Không giả kết quả Xcode trên Linux.
- contracts dùng chung. Mọi adapter trả một trong available, limited, denied, needsUser, unsupported, temporaryFailure kèm reasonCode và nextAction. Khả năng là giao của nguồn đọc được, dữ liệu đang có, tuyến truyền và đích ghi được. Các tên nhóm trong resources.json là dữ liệu demo, không dùng thay kiểm tra thiết bị.
- Đối với QR không có app, dùng trang HTTPS tĩnh có domain đã được chủ sở hữu xác nhận, file liên kết ứng dụng và đường dẫn cửa hàng chính thức. Chưa có domain hoặc store ID thì vô hiệu liên kết ngoài, vẫn làm được LAN với hai máy có app. Mã QR của HTML chỉ là hình minh họa. Không chứa nội dung cá nhân hay thông tin tài khoản trong URL. Không gửi vé phiên đến dịch vụ phân tích.
- Các mức phát hành gồm preview mô phỏng, bản kỹ thuật truyền tệp thật trong mạng nội bộ, beta từng nhóm đã đạt, release theo cặp máy được thử. Không bật tùy chọn cáp chỉ vì thấy USB-C. Không giả định điện thoại nào cũng dùng được OTG, Wi-Fi Direct liên nền tảng hay cài đặt im lặng.
- Mặc định không cần máy chủ lưu nội dung, không SDK phân tích, không quảng cáo, không đăng nhập MoveLook để chuyển LAN. Nếu cần mạng cho tải app hoặc dữ liệu đám mây phải tách luồng và nói rõ. Không tự tạo hosting, ký, mua domain hay xuất bản.

## Hợp đồng điều phối

SessionCoordinator sở hữu một hàng đợi sự kiện tuần tự. PermissionBroker đọc trạng thái theo vai. PeerDiscovery chỉ tìm thiết bị. Pairing xác minh vé và danh tính. ManifestReader duyệt dữ liệu theo trang. Planner tạo bản nháp rồi đóng băng revision. TransferEngine chỉ ghi theo revision được duyệt. StorageWriter phát biên nhận. RestoreCoordinator xử lý ứng dụng và việc phụ thuộc. ReportBuilder chỉ đọc nhật ký. NotificationBridge và UI nhận cùng snapshot. Clock chỉ phục vụ ETA, timeout và thử lại.

Thông điệp điều khiển dùng version, sid, revision, sequence, type, payload. Loại HELLO, CAPABILITIES, MANIFEST_PAGE, MANIFEST_END, PLAN, APPROVAL, READY, CHUNK_ACK, PAUSE, RESUME, CANCEL, VERIFY_RESULT, SOURCE_RELEASE, SOURCE_RELEASE_ACK, ERROR. Chặn sai phiên, bản cũ, độ dài không hợp lệ, mục ngoài kế hoạch. Khối dữ liệu lớn đi riêng. Duplicate ACK không tăng bộ đếm. Sau khi kết nối lại luôn xác minh đúng peer và đối chiếu phần bền vững. Chỉ phát SOURCE_RELEASE khi không còn phụ thuộc nội dung từ máy gửi. Device clock không quyết định tính đúng của byte.

contracts/journal.sql là schema SQLite khởi đầu kiểm thử hạch toán, chưa phải DB phát hành. Bổ sung migration, lưu trữ an toàn, bảng xác nhận, biên nhận, last durable offset, kết quả theo OS và TTL. Với mỗi khối cần kiểm tra offset, giới hạn, chồng lấn và digest trước ghi durable. Dùng transactions, mỗi (sid,revision,itemId) một bản ghi. Không nhận đường dẫn tùy ý do peer gửi. Đích do adapter chọn trong vùng được cấp. Không lưu mật khẩu, mã OTP, QR hoặc token nhà cung cấp trong journal.

## Điểm cần chứng minh trước khi đánh giá cạnh tranh

Đo trên cùng cặp phần cứng và tập dữ liệu, cùng trạng thái pin, cùng chế độ mạng. Ghi số lần chạm máy gửi, thời gian tới dữ liệu dùng được đầu tiên, số mục mở lại thành công và số lần cần người dùng xử lý. Tách kết quả mô phỏng, simulator và thiết bị thật. Không so tốc độ của demo ×8 với sản phẩm thương mại.
