## V31 · Bố cục báo cáo dùng cho bản native

- Khi sắp xếp kết thúc, tự mở kết quả ở máy nhận. Tiêu đề phản ánh trạng thái có bằng chứng. Dưới tiêu đề là mẫu máy gửi và thời gian đo thực tế. Giữ một dòng hoàn thành nổi bật. Không hiện dấu tích nếu vẫn còn lỗi truyền hoặc ghi.
- Ba cột bằng chứng cho dung lượng mới, số mục mới và số có sẵn. Mục có sẵn chỉ tính sau khi xác minh. Tổng số kiểm tra bằng mục mới cộng mục đã có. Không cộng lại các ứng dụng cửa hàng. Trường hợp chỉ có ứng dụng dùng số ứng dụng và bỏ thanh dung lượng.
- Thanh ngang cao 10 đơn vị, khoảng cách 2, bo tròn hai đầu. Dùng tỷ lệ byte thực của ba nhóm lưu mới lớn nhất và phần Khác. Tên và màu tương ứng nằm ngay dưới. Không dùng thanh làm tỷ lệ thành công hoặc phần trăm tiến độ. Chạm vào mở phân tích, liệt kê toàn bộ nhóm và lượng byte. Trình đọc màn hình phải đọc được số theo nhóm.
- Một đường ngang #CFDEED ngăn tổng quan với danh sách. Mỗi hàng có icon, nhãn, dung lượng mới hoặc trạng thái, số mục và mũi tên. Căn các cột số về bên phải. Đưa nhóm chưa đủ lên đầu. Hàng lỗi ghi số thực nhận trên tổng. Không dựa vào màu để báo lỗi.
- Tính số dòng nguyên vẹn vừa với vùng còn lại sau khi đo font và vùng an toàn. Không dùng số hàng cố định. Nút Tất cả mở toàn bộ danh sách và chuyển tới đầu vùng danh sách, Thu gọn quay lại tổng quan. Hỗ trợ phóng chữ mà không mất nút. Dùng chỉ báo cuộn hệ thống tự ẩn. Khi chỉ có vài mục, không tạo danh sách giả.
- Cố định chân trang tách bằng nét #C8DAEB. Việc cần làm là lối phụ kèm số chưa xử lý, hướng dẫn và lỗi chi tiết chỉ mở theo yêu cầu. Nếu không có việc thì hiện Thông tin thêm. Xong là thao tác chính khi đã xử lý hết phần tự động. Lỗi có thể khắc phục thì đưa Tiếp tục xử lý lên trước. Cho xem lại báo cáo.
- Kiểm tra màn hình 320×568, 360×740, 390×844, 412×915, 430×932, 600×700 và cửa sổ kép. Áp dụng cho màn trước khi chuyển, danh sách tùy chọn, hộp chi tiết, trang tìm tệp và thông báo. Không cắt nội dung dưới vùng thao tác, không lặp tên thư mục trùng tiêu đề. Test thử trên máy thật ở cỡ chữ lớn trước phát hành.

# V31 · Báo cáo chính sau khi sắp xếp

Trang báo cáo chính hiển thị trực tiếp khi tự xử lý xong. Tên máy, thời lượng, dung lượng mới, số đã kiểm tra, số có sẵn và từng nhóm nằm ở trang chính. Dòng đã có là tập con của đã kiểm tra, không được cộng lần nữa. Nhóm ứng dụng được đếm riêng. Chạm hàng để xem thư mục, tệp, nơi đã lưu. Nút Chi tiết hiển thị các biên nhận. Việc cần làm là trang phụ, vào qua một hàng duy nhất ở chân trang. Chỉ khi mở hàng này mới xem lỗi, lý do và hướng dẫn. Nếu thiếu dữ liệu trang chính vẫn phải nói Đã nhận một phần và ghi đúng tỷ lệ. Không để hướng dẫn lấn kết quả. Xong lưu báo cáo. Không tự kết luận có thể xóa nguồn.

## Khi nào được báo đã nhận?

## Tách bốn kết quả

1. Đã truyền là số byte đã ghi bền vững và xác nhận trên kênh. Chưa đồng nghĩa tệp đã mở được trong thư viện.
2. Đã nhận là mục đích có thể sử dụng và có biên nhận kiểm tra. Trùng hợp lệ giữ nguyên và ghi riêng. Hai mục cùng tên không chứng minh cùng nội dung. Khác đường dẫn hoặc sai album không tính là giữ nguyên vị trí.
3. Đã cài là có bằng chứng ứng dụng tương ứng ở máy nhận. Mở cửa hàng, cấp phép tải, tải đủ byte hoặc yêu cầu cài đều chưa phải cài thành công. Nếu OS không cung cấp kết quả thì báo chưa thể kiểm tra.
4. Đã thiết lập là đã đọc lại trạng thái cuối với API được phép. Lưu tệp hình nền không chứng minh đã đặt. Xác nhận Google trên máy gửi không chứng minh có phiên Gmail trên máy nhận. Người dùng đánh dấu xong là ghi chú có thể hoàn tác, không sinh biên nhận hệ thống.

## Dựng trang kết quả

- Khi nhận đủ bản bền vững, máy gửi nhận thông điệp bàn giao cuối. Nếu mất gói xác nhận cuối, cho nối lại để hỏi trạng thái, không gửi lại toàn bộ. Chỉ máy nhận chạy các tác vụ còn lại. Ở tiền cảnh tự mở trang kết quả ngay sau khi các việc có thể tự chạy đã kết thúc. Nếu còn việc chờ người dùng, cho xem sớm kết quả từng phần. Ở nền, nếu được phép chỉ cập nhật một thông báo cùng mã phiên. Chạm thông báo mở đúng báo cáo.
- Đầu trang dùng tên máy và kết quả thực tế. Không dùng dấu tích lớn nếu còn lỗi. Hàng tổng chỉ hiển thị các đơn vị có mặt. Bỏ 0/0. Chạm Chi tiết để xem tổng từng nhóm, số đã có, nơi gốc và nơi nhận nếu khác, lý do, thời gian và khả năng mở tại đích. Không bắt chọn nơi lưu thông thường.
- Trong trang phụ, đưa lỗi có thể sửa lên đầu. Khi có nhiều lỗi cùng lý do, một nút xử lý nhóm. Tiếp theo mới là thao tác cần làm thủ công. Các mục đã bỏ qua do quyền nằm riêng với mục đã chủ động bỏ chọn. Nội dung không có bằng chứng xuất hiện trong nguồn chỉ nằm ở Tra cứu.
- Thông tin thêm chứa nơi lưu thay đổi và ghi chú đã làm. Hướng dẫn chuyển thủ công dẫn tới 14 nhóm trong 06-MANUAL.md. Từng hướng dẫn phải có lý do, cách làm trên đúng hệ điều hành, cách kiểm tra. Dùng nhãn Mở ứng dụng chỉ khi mở được bằng API chính thức. Không đưa người dùng đến cửa hàng giả, không coi việc quay lại là thành công.
- Cho xem lại kết quả từ lịch sử cục bộ. Đóng không hủy phiên nền, xóa báo cáo không xóa dữ liệu gốc hoặc tệp đích. Bản demo giữ phiên gần nhất trong cùng thẻ sau khi bấm Đóng, mở lại qua •••. Native lưu tối thiểu, cho điều khiển thời hạn và xóa chủ động.

## Ví dụ tính số

Kế hoạch chọn 1.000 ảnh. Có 30 ảnh đã tồn tại và kiểm chứng đúng nơi, 962 ảnh vừa lưu và đọc lại, 5 ảnh lỗi, 3 ảnh chờ. Đầu trang ghi “Đã nhận 992 / 1.000 ảnh”. Chi tiết ghi riêng 962 mới và 30 đã có. Nút “Thử lại 5 ảnh” không chạy lại 992 ảnh. Ba ảnh chờ tiếp tục theo trạng thái thực tế. Khi thử lại thành công phải chuyển trạng thái cùng mã ảnh, không thêm bản sao. Không trừ trùng hai lần. Ứng dụng, tài khoản, đề xuất, bản ghi không được chọn và mục ngoài quyền đọc nằm ngoài mẫu số ảnh.

## Trường hợp chặn phát hành

Sai đường dẫn không có cảnh báo, sai định dạng sau xuất, lịch lặp nhân đôi, dữ liệu thành công bị mất sau tải lại, lỗi một ứng dụng chặn mọi tệp, xác nhận muộn cho phiên đã hủy, mất quyền vẫn đọc, máy gửi báo được rút dây trước thời điểm an toàn, đánh dấu thủ công làm tăng số đã xác minh, thay đổi trạng thái chỉ do đồng hồ hoặc quay lại app.
