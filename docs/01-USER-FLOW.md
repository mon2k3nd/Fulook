# MoveLook · Kịch bản sử dụng và cách viết giao diện

## Nguyên tắc

Thước đo chính là mất bao lâu để người nhận mở được nội dung đầu tiên và biết phần nào còn thiếu. Tối đa một quyết định chính mỗi màn. Luôn gọi theo vai Gửi và Nhận. Tên máy lấy từ API được phép hoặc mẫu thiết bị khi không có tên riêng. Nếu hai tên giống nhau dùng mã phiên ngắn đã xác thực. Không điền một tên mẫu thay cho tên thật. Bộ chọn cặp máy trên thanh công cụ chỉ dành cho người thiết kế.

| Sự kiện | Máy gửi | Máy nhận | Hành động kế tiếp |
|---|---|---|---|
| Mở lần đầu | Hai mảnh ghép thành logo rồi tách xuống | Tương tự | Gửi hoặc Nhận. Không onboarding bắt buộc |
| Chọn vai | Hệ thống hỏi quyền đọc còn thiếu | Hệ thống hỏi quyền để ghép và lưu | Tự đi tiếp sau callback hợp lệ |
| Không dây | Một QR có hạn dùng, bên dưới là Dùng cáp USB nếu hỗ trợ | Khung quét, đèn pin khi có, cách nhập mã dự phòng khi có giao thức an toàn | Quét một lần |
| Chưa cài | Không đổi QR khi vé còn hợp lệ | Camera mở liên kết đã xác minh, hướng dẫn vào cửa hàng | Sau cài, quay lại liên kết hoặc quét lại nếu mất phiên. Không hứa tự khôi phục liên kết sau cài |
| Cáp | Làm theo hộp thoại USB hoặc tin cậy nếu có | Đo khả năng truyền dữ liệu hai đầu | Cáp chỉ sạc hoặc không hỗ trợ thì đề nghị quay lại QR |
| Đang ghép | Đang kết nối với {tên} | Đang kết nối với {tên} | QR sai, đã dùng, hết hạn hoặc người khác quét thì không gửi danh sách |
| Rà soát | Đã kết nối với {tên}. Chỉ có chờ và Hủy | Đang tìm dữ liệu. Ảnh · 625 / 1.480 | Nếu chưa biết tổng thì chỉ hiện Đã tìm thấy 625 ảnh |
| Chọn | Giữ màn chờ | Chuyển hết, Cơ bản, Tùy chọn | Xem dung lượng cần truyền, thời gian khoảng, ngoại lệ trước khi bắt đầu |
| Tài khoản | Chỉ xuất hiện nếu có quy trình được nhà cung cấp hỗ trợ | Chờ xác nhận trên {tên} | Hết hạn, từ chối, bỏ chọn hoặc yêu cầu lại đúng mục |
| Đang chuyển | Đang gửi. Tạm dừng, Hủy | Đang nhận. Tạm dừng, Hủy | Cập nhật bằng ACK. Phân biệt số byte, số mục, số đã kiểm tra |
| Kiểm tra | Giữ kết nối | Đọc lại phần đã lưu bền vững | Thiếu thì yêu cầu đúng phần thiếu |
| Đã bàn giao | Đã gửi xong. Có thể ngắt kết nối | Đang sắp xếp | Tự chạy những hàng đợi độc lập |
| Kết quả | Có thể đóng | Đã nhận dữ liệu hoặc Đã nhận một phần | Tự mở chi tiết khi đang xem. Ở nền chạm thông báo để mở |

## Cắt số lần chạm

- Tuyến thông thường trên máy gửi đã có quyền chỉ còn chọn Gửi và đưa mã cho máy nhận. Không tự động cho phép người lạ đọc dữ liệu. QR phải là lời mời một lần sau hành động chủ động của chủ máy. Nếu kênh không chứng minh được đúng cặp, yêu cầu kiểm tra mã hoặc hủy.
- Trên máy nhận, sau khi nhận diện đúng cặp, tự rà soát. Nút gói chỉ thay đổi lựa chọn. Tùy chọn mở trực tiếp danh mục. Bấm tên để chọn mục con, ô chọn để bật nhóm, dấu trừ khi chọn một phần. Mục cần lưu ý dùng nút ! riêng, hỗ trợ trình đọc màn hình. Nhấn Quay lại không làm mất bản nháp. Mọi thay đổi tính lại dung lượng và hủy phê duyệt không còn hợp lệ.
- Cơ bản gồm ảnh, danh bạ và tài liệu có thể truy cập. Chuyển hết gồm phần tương thích trong phạm vi được cấp. Loại khỏi phép tính phần không hỗ trợ. Không lấy mốc 100% khi máy gửi còn trang chưa quét, dữ liệu trên đám mây chưa về hoặc quyền bị thu hồi.
- Thiết bị khó chạm có thể dùng quyền đã cấp, tăng kích thước QR và điều khiển từ máy nhận sau ghép. Không có cách hợp lệ để tự bấm hộp thoại trên máy khóa. Giữ mã trong vùng an toàn, nút cáp ở dưới. Hỗ trợ VoiceOver, TalkBack, điều khiển bàn phím và phóng chữ.
- Tích hợp hệ thống có thể chuyển nhiều hơn khi máy đang trong bước thiết lập. Nếu người dùng ưu tiên toàn bộ bố cục hoặc dữ liệu ứng dụng, nêu lựa chọn này trước khi bắt đầu. Không tự xóa, đặt lại hay đăng xuất thiết bị.

## Quy tắc câu chữ

| Tránh | Dùng trong ngữ cảnh tương ứng |
|---|---|
| Xin lại quyền, bấm cấp quyền lần lượt | Thử lại khi còn được hỏi, Mở Cài đặt khi bị chặn |
| Không tương thích | Không có phiên bản cho iPhone. Xem cách khác |
| Lỗi ghi | Không lưu được 2 ảnh. Cần thêm 84 MB nếu đã đo được |
| Chưa khôi phục đủ | Đã nhận 998 / 1.000 mục. Thử lại 2 mục |
| Ứng dụng đã chuyển | Đã cài 3 / 4 ứng dụng hoặc Đã tìm thấy 4 ứng dụng |
| Khôi phục thành công | Đã nhận dữ liệu. Việc cần làm · 2 |
| Cài đặt | Cài ứng dụng khi là động từ, Mở Cài đặt khi là ứng dụng hệ thống |
| Mục không được áp dụng | Đã lưu ảnh. Bạn cần đặt lại hình nền |
| Xử lý ngầm | Có thể rời MoveLook nếu thực sự được chạy nền |
| Thất bại | Nêu tác động, lý do đã biết và cách tiếp tục |

Viết tiếng Việt có dấu, không chèn tiếng Anh kỹ thuật vào lời nhắc. Giữ nguyên tên dịch vụ. Dùng định dạng vi-VN, 1.480 ảnh, 3,6 GB. Dung lượng truyền theo byte thực. Không hiện 0 giây khi chưa đo được. Khi thời gian thay đổi đáng kể nêu lý do thay vì nhảy số liên tục. Phân biệt Hủy phiên với Đóng báo cáo. Không hiển thị tên liên hệ, ảnh riêng, email hay đường dẫn chi tiết trên màn hình khóa.
