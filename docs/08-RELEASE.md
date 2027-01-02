# Quy trình nghiệm thu trên thiết bị

## 08 • Trình tự thi công và nghiệm thu

Mỗi đợt phải chạy build/test khả dụng, ghi file thay đổi, video hoặc screenshot từ app, lỗi còn tồn tại và điều kiện để bật feature. Không dùng WebView bọc prototype. Không lấy kết quả test web làm bằng chứng truyền native. Lưu docs/coverage.csv gồm ID, OS, vai trò, entry guard, adapter, trạng thái thực hiện, test, bằng chứng, giới hạn. Gắn ID vào testTag/accessibilityIdentifier, không đọc mã nội bộ cho người dùng.

1. Khởi tạo cấu trúc, design tokens, trích SVG, làm H01, H02, H03, bộ điều khiển phiên, định tuyến khi mở lại và môi trường test cố định. Build launcher thật. Chụp bố cục và so sánh ở các cỡ màn hình.
2. Làm LAN thật hai thiết bị với dữ liệu thử vô hại. Quét QR, ghép, truyền 1 ảnh rồi 1 tệp, đối chiếu digest cả hai đầu, đọc lại tệp đích, chứng minh bản gốc không đổi. Không thêm đường truyền mới trước khi đường chuẩn tin cậy.
3. Thêm P, S, D và từng adapter có kiểm tra quyền. Rà soát nhiều trang, tìm lọc, review, xử lý mục không khả dụng. Test thay đổi lựa chọn và từ chối quyền, không lộ dữ liệu khi chưa duyệt.
4. Làm T và R, journal, resume, retry, hủy, cleanup, kiểm tra thiếu dung lượng, mất kết nối và sai hash. Áp dụng mô hình nền và N. Thực hiện F, lịch sử, dọn tệp, xóa báo cáo, trợ năng và bản địa hóa.
5. Thử Wi-Fi Direct và cáp trên cặp phần cứng hỗ trợ. Tắt cờ nếu chưa có bằng chứng. Kiểm tra tính năng chuyển ứng dụng, lịch và danh bạ độc lập. Kiểm tra khóa bảo mật, quyền từng API, các gói phát hành và test hồi quy. Không phát hành lên cửa hàng.

### Bộ test tối thiểu cần chạy hoặc ghi rõ chưa chạy

|Mã|Thao tác|Kết quả bắt buộc|
|---|---|---|
|QA01|Mở lần đầu, chạm giữa intro, xoay, quay lại từ nền|Không gửi nhầm, không chiếu intro trên phiên đang chạy|
|QA02|Gửi trên máy trái và phải, nhận bằng camera ngoài có hoặc chưa cài app|Đúng vai trò, không ghép khi link thiếu hoặc hết hạn|
|QA03|Quét lại mã đã dùng, hai máy nhận cùng quét, sai mã đối chiếu|Chỉ peer được phép nhận manifest, không rò metadata|
|QA04|Lần lượt từ chối, chặn, chọn một phần, thu hồi giữa chừng, mở Cài đặt quay về|Không lặp popup, app cập nhật đúng phạm vi và bỏ approval cũ|
|QA05|Chọn album, bỏ một ảnh, đổi preset và trở lại, tìm không dấu, bỏ lọc|Không mất lựa chọn, đếm đúng, giữ scroll và focus|
|QA06|Dung lượng thiếu từ đầu, đầy giữa ghi, đích read-only|Không mất bản gốc, đề xuất có xác nhận, không tính tệp lỗi là thành công|
|QA07|Từ chối, hết hạn hoặc callback xác minh trễ|Không truyền nội dung trước phê duyệt hợp lệ|
|QA08|Mất mạng 10%, 50%, 99%, rút cáp, đổi mạng trong lúc pause|Không reset tệp đã xác minh, không tự chạy khi người dùng đang dừng|
|QA09|Kill từng máy, mở lại sau reboot, mất ACK sau commit|Khôi phục đúng phiên nếu còn hạn, không tạo hai bản|
|QA10|Tệp 0 byte, 4 GiB+, Unicode tổ hợp, ảnh trùng, cùng tên khác nội dung|Đúng bytes, không ghi đè, không treo hoặc tràn bộ nhớ|
|QA11|2 tệp kiểm tra không khớp, 1 lỗi commit sau xác minh|T12, R04, R07 chỉ retry mục lỗi, báo cáo đúng tập|
|QA12|Tắt thông báo, khóa máy, bấm thông báo phiên trước, bấm hủy hai lần|Không lộ chi tiết, không tác động phiên khác, dọn đúng một lần|
|QA13|Máy gửi rời sau RELEASE_SOURCE, máy nhận tắt khi sắp xếp|Mở lại tiếp tục R02 từ staging, chỉ xong khi commit đủ|
|QA14|Android và iOS hai chiều, máy cũ không đủ quyền, không LAN, chỉ cáp sạc|Đường lui rõ, không quảng cáo tuyến chưa hỗ trợ|
|QA15|Chữ 200%, giảm chuyển động, TalkBack, VoiceOver, bàn phím và màn gập|Đọc đúng thứ tự, không chồng, tất cả hành động tới được|
|QA16|1.000 và 10.000 tệp nhỏ, video lớn, bộ 10 GB hỗn hợp, chạy 3 lần mỗi tuyến đủ điều kiện|Ghi thời gian ghép, rà, first byte, MB/s hữu ích, ETA so thực tế, RAM, nhiệt, dropped frames, lỗi và thời gian đến khi dùng được|
|QA17|Tắt quyền ảnh sau khi chọn, tệp cloud ngoại tuyến, file biến mất ngay trước gửi|Chặn revision cũ, giữ nhóm còn lại, giải thích trước khi chuyển|
|QA18|Đóng lịch sử, xóa lịch sử, dọn tạm khi còn phiên, kiểm tra log|Không xóa ảnh gốc, tệp đích hoặc staging đang hoạt động, không còn bí mật trong log|

Bàn giao mã nguồn, README chạy từ máy sạch, lệnh build/test đúng stack, cấu hình mẫu không có khóa, schema, bản đồ ID → file → test, báo cáo các cặp đã thử, bảng tính năng thật / chưa hỗ trợ / chưa kiểm chứng, mô tả giới hạn và ảnh app thật. Nếu không có hai máy, ghi “chưa thử trên hai máy”. Chưa có phép đo so sánh cùng dữ liệu và điều kiện thì không được tuyên bố nhanh hơn Smart Switch.

## 09 • Nguồn kỹ thuật cần kiểm tra lại khi triển khai

- https://developer.android.com/training/permissions/requesting
- https://developer.android.com/develop/ui/views/notifications/notification-permission
- https://developer.android.com/develop/background-work/background-tasks/data-transfer-options
- https://developer.android.com/training/data-storage/shared/photopicker
- https://developer.android.com/guide/topics/connectivity/wifip2p
- https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy
- https://developer.apple.com/documentation/usernotifications/asking-permission-to-use-notifications
- https://developer.apple.com/documentation/photokit/selecting-photos-and-videos-in-ios
- https://developer.apple.com/documentation/backgroundtasks
- https://developer.android.com/identity/data/autobackup
- https://developer.apple.com/documentation/contacts/accessing-the-contact-store

## Phân định chứng cứ

qa/results.json chỉ ghi kết quả Chromium. Không gắn trạng thái đã đạt cho bất kỳ ca điện thoại nào trước khi ghi mẫu máy, bản hệ điều hành, vai trò, quyền, đường truyền, tập dữ liệu tổng hợp, bản build, người chạy, thời lượng, ảnh đã che dữ liệu và kết quả đọc lại. Không suy diễn từ lượt mở màn hình mẫu sang kiểm thử tất cả tương tác.

Trước khi ký, kiểm tra quyền riêng tư, nội dung khai báo truy cập, dữ liệu thu thập, tài nguyên có giấy phép, lỗi trợ năng và khả năng dùng ngoại tuyến. Không đưa nhật ký chứa tên tệp riêng tư, số điện thoại, đường dẫn, mã QR hoặc tài khoản vào CI. Bật cờ phát hành riêng theo khả năng đã chứng minh. Có thể tắt kênh lỗi mà không làm mất phiên đang xử lý.
