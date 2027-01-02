Mở thư mục này trong Antigravity và dùng MoveLook-Native-UI-V31.md làm lệnh chính. Bản này bổ sung 76 phép đo màn hình trong reference, script tools/measure.py và qa/compare_layout.py.

# MoveLook V31

Bộ khởi động để tạo hai ứng dụng di động từ thư mục trống. Giải nén toàn bộ, mở thư mục có README.md bằng Antigravity. Dán nội dung MoveLook-Antigravity-V31.md vào cuộc trò chuyện của dự án. Không cần tải lại phiên bản cũ.

## Bắt đầu triển khai ứng dụng

Mở thư mục này trong Antigravity, dán nội dung MoveLook-Antigravity-V31.md. Đọc AGENTS.md. Mục tiêu đầu là truyền JPEG và PDF trên hai máy thật. Mã C ở native/core có thể biên dịch độc lập, kiểm thử bằng python qa/transfer.py trên POSIX với Python 3.11+, OpenSSL và cc. Chạy python qa/release_gate.py để kiểm tra hồ sơ. Trạng thái ban đầu BLOCKED là đúng khi chưa có máy. Xem qa/device/README.md. Không có tích hợp Antigravity tự chạy lệnh khi chỉ giải nén thư mục.

## Xem thiết kế tham khảo

1. Mở prototype/index.html bằng trình duyệt. Cửa sổ rộng hiện hai máy, thu hẹp để xem từng máy. Chọn Gửi hoặc Nhận. Hộp quyền là minh họa. Dùng thanh trên đổi vai khi cần. Nhấn QR để mô phỏng quét.
2. Từ trang đầu chọn ••• → Xem báo cáo mẫu. Mở từng nhóm trong báo cáo chính, chọn thư mục và tìm tên. Chọn Việc cần làm ở chân trang để xem hướng dẫn phụ. Bấm Xong rồi chọn ••• → Kết quả lần trước trong cùng thẻ. Hướng dẫn chuyển thủ công nằm bên dưới.
3. ••• → Sắp xếp · Android sang iPhone để thử khác hệ. Dùng tùy chọn máy có quyền sắp xếp để thử khả năng giả lập. Đổi tốc độ ×8 và ×1. Chạm Thu gọn để thử mẫu thông báo. Đây là mô phỏng, ẩn thẻ dừng đồng hồ.
4. Mở assets/motion/index.html để xem intro, vòng chờ, outro. Có thể kéo thanh thời gian. Nếu trình duyệt chặn file cục bộ, mở terminal ở thư mục này, chạy python -m http.server 8080 --bind 127.0.0.1 rồi mở http://127.0.0.1:8080/prototype/ hoặc http://127.0.0.1:8080/assets/motion/.
5. Công cụ tùy chọn tools/local-file-lab.html thao tác tệp thật do bạn chọn trên cùng máy tính. Thử với tệp tự tạo trong thư mục trống. Đây là công cụ kiểm tra riêng, không phải truyền giữa điện thoại.

## Mã và tài liệu

- prototype/shell.html, ui.css, app.js là mã nguồn bản xem trước. Dùng python tools/build.py để gộp thành index.html và tạo lại trang phát chuyển động. Các hậu tố số trong tên hàm là mã nội bộ kế thừa từ bản thử.
- docs/01 đến 09 lần lượt là hành trình và câu chữ, quyền, xử lý, thiết kế, 190 màn hình và 17 tuyến, 14 hướng dẫn, kết quả, QA và triển khai nền tảng.
- assets gồm SVG chuẩn, hai lớp, PNG, icon Android và iOS, biểu tượng giao diện, Manrope và OFL, chuyển động và khung mẫu.
- contracts chứa bảng màn hình CSV, JSON cho trạng thái và tài nguyên, tokens, SQL mẫu. protocol chứa khung thông điệp, hai mẫu và mã lỗi. Chưa phải giao thức phát hành.
- qa/results.json là kết quả lần kiểm tra trình duyệt. Chạy python qa/contracts.py bằng Python 3.10+. Cài công cụ kiểm thử qua python -m pip install playwright rồi python -m playwright install chromium. Chạy python qa/run.py. Có thể đặt CHROME thành đường dẫn tới Chromium hiện có. tools/assets.py dùng thêm lệnh convert của ImageMagick để kết xuất lại bộ icon, không cần chạy để xem thử.
- SHA256SUMS liệt kê tệp nguyên bản trước khi sửa. Các màn trong danh mục có nút chuyển cảnh dành cho kiểm thử, không phải từng bước cần bấm trong sản phẩm.

Bộ này không có APK, IPA, chứng chỉ ký hoặc ứng dụng native đã biên dịch. Không dùng dữ liệu thật trong bản mô phỏng. Số liệu, tên máy, QR, tài khoản, phản hồi quyền, cửa hàng và nền đều là mẫu. Tài sản logo được dựng từ mã của MoveLook V27. Cần xác minh quyền sử dụng thương hiệu và yêu cầu cửa hàng trước khi phát hành.

V31 có 31 SVG không nền trong assets/icons. Đọc docs/10-ICONS.md và docs/11-QA.md. Xuất lại bằng python tools/icons.py sau khi dựng HTML.
