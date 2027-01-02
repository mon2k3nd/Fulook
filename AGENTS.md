Ưu tiên đọc MoveLook-Native-UI-V31.md trước khi triển khai. Đây là đặc tả khóa thiết kế V31, ưu tiên về giao diện nếu có mâu thuẫn với tài liệu cũ.

# MoveLook · Hợp đồng triển khai

Đọc MoveLook-Antigravity-V31.md trước khi làm. Đích bàn giao là hai app native cho người dùng thật. Thư mục prototype chỉ là tham chiếu hình ảnh. Không sửa prototype thay cho làm app. Không dựng màn chính bằng WebView, không đưa dữ liệu giả, QR mẫu, callback giả, timer tiến độ hay Python test server vào app. Không đóng task ở mức thiết kế, test đơn vị hoặc build. Làm từng lát cắt thật có thể cài và đo được. Không tự tạo chứng cứ cho máy không có. Bị thiếu thiết bị thì làm mọi phần không phụ thuộc, ghi BLOCKED cho các bài thử cần phần cứng. Không tự phát hành hoặc sử dụng khóa ký khi chưa được phép.
