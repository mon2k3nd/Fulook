# Mã lỗi dùng chung

| Mã | Nội dung trên máy bị ảnh hưởng | Hành động |
|---|---|---|
| P_DENIED | Chưa thể đọc {nhóm} | Thử lại khi còn được hỏi |
| P_BLOCKED | Cần bật quyền {tên} trong Cài đặt | Mở Cài đặt, đọc lại khi quay về |
| P_MANAGED | Thiết bị đang giới hạn {nhóm} | Bỏ nhóm, hỏi quản trị viên |
| P_LIMITED | Chỉ có thể đọc {n} mục | Giữ phạm vi hoặc mở bộ chọn |
| PAIR_EXPIRED | Mã đã hết hạn | Tạo mã mới |
| PEER_MISMATCH | Không nhận ra thiết bị này | Hủy ghép, không gửi danh sách |
| LINK_LOST | Mất kết nối. Đã lưu tiến độ | Kết nối lại đúng máy |
| SOURCE_CHANGED | Tệp đã thay đổi trên máy gửi | Rà soát lại mục bị đổi |
| STORAGE_LOW | Cần thêm {dung lượng} | Dọn dung lượng hoặc chọn lại |
| HASH_MISMATCH | Chưa thể kiểm tra {n} tệp | Nhận lại phần lỗi trước khi bàn giao |
| WRITE_DENIED | Không thể lưu vào thư mục cũ | Chọn thư mục khác nếu người dùng đồng ý |
| PATH_MAPPED | Đã lưu ở vị trí tương ứng | Xem vị trí |
| INSTALL_WAIT | Chờ xác nhận cài {ứng dụng} | Mở cửa hàng |
| INSTALL_UNKNOWN | Chưa kiểm tra được trạng thái cài | Hướng dẫn kiểm tra thủ công |
| ACCOUNT_EXPIRED | Yêu cầu đã hết hạn | Yêu cầu lại tài khoản này |
| LAYOUT_UNAVAILABLE | Cần xếp lại biểu tượng | Xem hướng dẫn |
| BACKGROUND_STOPPED | Đã tạm dừng để giữ tiến độ | Mở app để tiếp tục |
| REPORT_ONLY | Phiên đã kết thúc | Xem kết quả |

Không dùng nội dung lỗi thô của thư viện làm câu giao diện. Mỗi mã có phiên, đối tượng, giai đoạn, loại lỗi, có thể thử lại hay không, bước tiếp theo và bản dịch. Mã lạ giữ trạng thái chưa kiểm tra và cung cấp đường quay lại an toàn.
