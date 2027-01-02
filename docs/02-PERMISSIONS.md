# Bộ điều phối quyền

## Một nguồn trạng thái cho từng quyền trên từng máy

Mỗi bản ghi có vai máy, loại tài nguyên, thao tác đọc hoặc ghi, phiên bản OS, tình trạng, có thể hỏi lại hay không, thời điểm kiểm tra và phạm vi được cấp. Không lưu cờ “đã cấp vĩnh viễn”. Đọc trạng thái hiện tại khi bấm Gửi hoặc Nhận, khi quay lại từ Cài đặt, trước khi đọc nguồn, trước ghi đích và sau khi phục hồi phiên. Một yêu cầu hệ thống tại một thời điểm trên một máy. Hai máy được chạy độc lập. Tránh tái tạo hộp thoại khi xoay màn hình, dựng lại view, nhận hai lần callback hoặc chạm nhanh.

1. Lập hàng đợi theo vai và chức năng khả dụng. Cùng nhóm hệ điều hành thì gộp nếu API hỗ trợ. Không xin camera phía gửi. Nếu chọn cáp từ đầu, không xin camera hoặc quyền khám phá Wi-Fi chỉ để dùng cáp. Nếu quyền ghi không cần thiết vì hệ điều hành có bộ chọn hoặc API thêm tệp riêng thì dùng đúng API.
2. Khi hệ thống cho phép, gọi API native trực tiếp từ hành động chọn vai trong lúc app ở tiền cảnh. Không tạo màn hình giải thích bắt bấm trước mỗi hộp. Câu thông báo hệ thống do OS quyết định. Không tái tạo hộp thoại OS hoặc thương hiệu Google bằng giao diện app thật.
3. Tạo requestId tăng dần gắn sessionId và vai. Kết quả có mã cũ phải bỏ. Nếu granted, ghi lại phạm vi, chuyển sang yêu cầu kế tiếp chưa giải quyết. Nếu từ chối, tạm dừng chuỗi tại đúng quyền này. Không tự gọi lại sau từ chối. Không xin lại toàn bộ.
4. Thử lại chỉ hoạt động sau thao tác người dùng. Đọc trạng thái mới nhất, nếu đã cấp thì đi tiếp, nếu còn hỏi được thì gọi API ngay. Nếu không thể hỏi thì Mở Cài đặt. Android phải phân biệt lần đầu với từ chối trước đây, không suy luận chỉ từ một cờ rationale. Trường hợp thiết bị quản lý không thể bật, giải thích và cho bỏ nhóm hoặc đổi phương thức.
5. Trở về từ Cài đặt, đọc lại thực tế. Không dùng nút “Tôi đã bật” để cấp quyền nội bộ. Không tự mở Cài đặt lần hai. Nếu vẫn bị chặn, giữ lựa chọn thay thế. Hủy trình chọn thư mục là hủy lựa chọn, không phải từ chối vĩnh viễn.
6. Nếu quyền giới hạn, hiển thị số được phép nếu biết, không suy đoán số còn lại. Hỗ trợ mở bộ chọn hệ thống để thay đổi phạm vi khi có API. Không biến quyền hạn chế thành quyền đầy đủ. Nếu không có quyền thông báo, tiếp tục trong app nếu nền tảng cho phép, cập nhật tiến độ khi mở lại.
7. Nếu quyền mất giữa phiên, ngừng đúng hàng đợi phụ thuộc, đánh dấu mục đang ghi chưa xác nhận, kiểm tra lại đích sau khi cấp, tạo lại chỉ mục phần thay đổi. Không bỏ dữ liệu đã xác minh. Phạm vi mới rộng hơn phải được đưa vào bước duyệt nếu làm thay đổi kế hoạch.
8. Không gọi hộp thoại khi chạy nền. Ghi pendingUserAction và nhắc mở app bằng thông báo nếu được phép. Chỉ dẫn tới đúng bước, không về trang đầu.

## Trường hợp đặc biệt

| Tài nguyên | Máy gửi | Máy nhận | Khi bị từ chối |
|---|---|---|---|
| Camera | Không cần | Quét mã | Đường kết nối khác nếu có |
| Mạng cục bộ và thiết bị gần | Chấp nhận kênh theo nền tảng | Tìm và xác minh đúng cặp | Hướng dẫn cài đặt hoặc cáp hỗ trợ |
| Ảnh | Đọc phần được cấp | Thêm ảnh khi có thể | Chọn lại phạm vi, bỏ nhóm. Quyền chỉ thêm chưa chứng minh đọc lại được |
| Liên hệ, lịch | Đọc danh sách cho phép | Ghi hoặc trình nhập hệ thống | Bỏ nhóm, không giả đã chuyển |
| Tài liệu | Bộ chọn tệp, thư mục | Lưu ở vùng được ghi | Chọn lại khi cần. Không xin toàn bộ ổ đĩa |
| Thông báo | Tiến độ và gián đoạn | Hành động, kết quả | Không biến thành điều kiện bắt buộc ghép |
| Cài ứng dụng | Chỉ đọc thông tin được phép | Nhà cung cấp hoặc cửa hàng xử lý | Chờ, thử lại hoặc hướng dẫn thủ công |

Bản HTML mô phỏng chuỗi quyền phổ biến để kiểm thử. Một số thao tác chọn tệp, quyền hạn chế, thu hồi và chính sách quản trị chỉ có trong danh mục tình huống. Trong app native, Android dùng callback Activity Result API phù hợp. iOS dùng API ủy quyền riêng cho từng framework. Hộp mạng cục bộ có thể do thao tác kết nối đầu tiên kích hoạt. Không giả định có API đồng nhất hay luôn hiện đủ hộp như HTML. Tài liệu nền tảng trong 08-RELEASE.md.
