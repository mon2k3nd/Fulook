Ưu tiên docs/10-ICONS.md cho toàn bộ biểu tượng, màu và dấu xác nhận.

# Đặc tả thiết kế và chuyển động

### 03.1 • Hệ thống thị giác

- Màu chữ #112545, phụ #506684, nút chính #155FE8, nền trắng ngả xanh #F4F9FF. Nền chuyển nhẹ, tăng tương phản khi người dùng bật chế độ cần thiết. Không thêm bóng dày, trang trí neon, thẻ lồng nhau hoặc huy hiệu không có chức năng.
- Dùng Manrope Regular và Bold có hỗ trợ tiếng Việt. File HTML có nhúng font cùng giấy phép OFL. Phương án dự phòng là phông hệ thống. Cỡ tham chiếu trên bề rộng 390 điểm. Tiêu đề trang đầu 51/56, tiêu đề bước 31/37, số tiến độ 86/99, dấu phần trăm 43, nút 17, mô tả 15, phụ 13. Canh số đều, giữ dấu tiếng Việt, không bóp chữ. Khi phóng chữ, cho xuống dòng hoặc cuộn thay vì cắt.
- Lề trang chủ 7,6% và bước sau 6,4% chiều rộng. Tôn trọng vùng an toàn. Nút điều hướng 44 pt hoặc 48 dp, vùng bấm lớn hơn nét vẽ. CTA cách cạnh đáy an toàn 12–24 điểm. Vùng cuộn không chui dưới thanh hành động. Đảm bảo tương phản tối thiểu 4,5:1 cho chữ thường, 3:1 cho thành phần tương tác quan trọng.
- H01 có tên app nhỏ góc trái, trợ giúp bên phải, tiêu đề căn trái hai dòng "Chuyển" và "dữ liệu." với chấm xanh. Dải ảnh ở giữa. Hai mảnh logo ở dưới là nút thật. Gửi cao hơn Nhận, biểu tượng mũi tên ra và vào khay. Khi chữ lớn hoặc xoay ngang không đủ chiều cao thì ưu tiên hai hành động, thu gọn dải trang trí trước khi thay đổi cỡ chữ. Màn gập tránh bản lề.

### 03.2 • Hình và chuyển động

- Đọc logo(), field(), paint(), choose(), render() và CSS trong HTML. Tạo tài nguyên vector theo path tấm nền và hai mặt nạ đã hiệu chỉnh. Kiểm tra khoảng âm hình mũi tên trắng khi hai mảnh ghép. Không lấy ảnh raster làm logo. Hệ tọa độ tham chiếu 390×810. Hình gốc bo 32 đơn vị, skewX −8,53 độ. Hai tâm ghép (154,339) và (236,403). Tâm hai nút (103,579) và (287,635). Dùng đồng nhất tỷ lệ từng tấm ở kích thước máy khác, thay đổi khoảng trống thay vì kéo dãn logo.
- Chuẩn hóa u = clamp((t−delay)/duration, 0, 1). Dùng hàm 6u⁵−15u⁴+10u³ cho chuyển động đóng mở, vận tốc tại hai đầu bằng 0. Hai mảnh nhập trong 510 ms, mảnh sau trễ 48 ms. Từ 558 đến 705 ms giữ hình. Tách trong 785 ms, trễ 35 ms giữa hai mảnh, lệch ngang 14 sin(πu), nâng 24 sin(πu). Mặt nạ trượt ra cùng lúc, không thay hình đột ngột. Thanh trên, tiêu đề và dải minh họa xuất hiện từ 870, 940, 1010 ms. Nhãn xuất hiện từ 1210 và 1255 ms, kết thúc khoảng 1570 ms. Chạm sớm hiện nút ngay, không kích hoạt nhầm. Không tự chiếu lại khi đổi hướng hay quay về từ nền.
- Minh họa sử dụng các đường Bézier mảnh tỏa theo dòng. Dùng một path hoặc vector cache cho nền. Ba vật thể là liên hệ, ảnh và tài liệu, không đại diện nội dung thực. H01 giữ tĩnh phần lớn chu kỳ 6,8 giây, trôi theo cung trong 2,5 giây. T01/T02 dùng cùng pha 5,1 giây, một vật thể rời màn hình gửi và tới màn hình nhận. Chỉ chạy khi thật sự truyền. Không dùng chuyển động này để biểu thị tốc độ. Không hiển thị ảnh riêng của người dùng trên màn hình khóa.
- Chờ kết nối dùng hai mảnh mở và đóng trong 1,65 giây, khe mũi tên mở theo khoảng cách. Khi chờ nguồn không có số phần trăm. Ở máy nhận, góc trên hiển thị tên máy gửi đã xác minh. Thanh tiến độ ngang thuộc nhóm đang truyền, phần trăm lớn thuộc toàn phiên của bước hiện tại. Không để hai giá trị bị hiểu là cùng một phép đo. Không có tổng đáng tin thì hiển thị số đã xử lý, không tạo phần trăm giả.
- Khi người dùng đổi gói, chỉ trượt dấu chọn từ vị trí cũ tới vị trí mới trong 310 ms. Cập nhật dung lượng và ETA ngay. Không phát lại chuyển động vào trang. Các hàng mới cách nhau 45 ms, di chuyển tối đa 14 điểm trong 360 ms. Sheet trượt 28 điểm trong 295 ms. Khi Back giữa chuyển động, lấy vị trí hiện thời làm điểm xuất phát.
- Dấu tích nét xanh được vẽ trong 620 ms sau khi có kết quả thành công. Số mục đã lưu và các tình trạng cài ứng dụng nằm riêng. Không dùng dấu tích thành công toàn bộ cho mục lỗi. Đưa người dùng quay lại báo cáo nếu phiên hoàn tất trong nền.
- Với Reduce Motion, tắt trượt, lặp, xoay, hiện ngay trạng thái cuối. Gán role và nhãn cho nút, không đọc đồ họa nền. Trình đọc màn hình đọc đổi bước và các mốc tiến độ, không đọc liên tục. Theo dõi animation bằng đồng hồ hiển thị, dừng khi bị che hoặc app mất focus. Tách render khỏi luồng I/O. Không tính tổng danh sách mỗi khung hình. Đo bằng công cụ native, ngân sách tham chiếu 16,67 ms ở 60 Hz và 8,33 ms ở 120 Hz. Báo kết quả đo thay vì tự khẳng định đạt.
- Kiểm tra trên 320×568, 390×844, 430×932, 600×700, cửa sổ gập và xoay ngang. Ghi hình cold start, cấp quyền, lọc mục, thao tác nhanh, dừng, phục hồi, khóa máy, hết dung lượng. Thử chữ 200%, bàn phím, TalkBack và VoiceOver. Mọi màn phải có lối thoát an toàn.

## Bản dựng có thể đối chiếu

Dùng assets/brand/MoveLook.svg làm chuẩn. Mỗi tấm rộng 166, cao 190, bo góc bằng đoạn Bézier bậc hai với khoảng lùi 32. Hệ tọa độ từ −145 đến 145 trên mỗi trục. Nghiêng ngang −8,53° quanh tâm riêng trước khi dời tâm. Tấm nhận đặt sau tại (41,32), tấm gửi đặt trước tại (−41,−32). Không lấy hình chữ M hoặc hai mũi tên từ phiên bản cũ. Màu, thứ tự và hai đường cắt nằm trong geometry.json. Mặt nạ đen loại bỏ phần chồng của tấm sáng và khoét khe mũi tên trên tấm đậm. Khoảng ấy phải trong suốt để màu nền xuyên qua. Không vẽ tam giác trắng đè lên.

Hai tệp send.svg và receive.svg là lớp đã cắt trong cùng hệ tọa độ, chồng đúng tâm để có hình tĩnh. Khi động dùng shape nguyên và dịch mặt nạ riêng. Khung tham chiếu intro 390 × 810. Tâm lắp ráp (195,371). Khi chuyển thành hai nút, tâm tiến về (103,579) và (287,635). Không kéo giãn biểu tượng trên màn hình gập. Dùng tỷ lệ nhỏ hơn của hai trục cho hình, neo vị trí theo vùng an toàn. Ở màn hình thấp chọn bố cục ngang hoặc cuộn. Giữ nhãn Gửi và Nhận đọc rõ dưới cỡ chữ lớn.

Mở assets/motion/index.html để kéo thời gian, so sánh tốc độ. frames.json ghi 97 mẫu biến đổi từ 0 đến 1.600 ms. Đọc trường đầu từng bộ để phân biệt mask và tile. Với vòng chờ dùng a = sin⁴(πt/1650), d = −1 cho Gửi và +1 cho Nhận. Tấm dịch (44da,15da), đường cắt dịch (−160da,0). Outro tham chiếu đảo trục thời gian intro trong 900 ms và mờ 180 ms cuối. Chỉ chạy khi rời trải nghiệm chủ động. Không ép người dùng chờ outro trước báo cáo hoặc khi hệ điều hành đóng app. Bỏ chuyển động lặp khi vào nền.

## Bàn giao tài nguyên

- assets/brand/png cung cấp ảnh trong suốt. Khi dùng trên nền tối hãy thử độ tương phản và màu khe âm ở 16, 24, 48 px.
- assets/android/res chứa mipmap 5 mật độ và adaptive icon. Kiểm tra mặt nạ tròn, squircle và vuông trên launcher thực. Tên tài nguyên ic_launcher. Ảnh cửa hàng là tệp riêng.
- assets/ios/AppIcon.appiconset là nguồn nhập vào Assets.xcassets. Kiểm tra lại bằng Xcode, bắt buộc xác thực alpha và chế độ hiển thị trước phát hành.
- assets/icons dùng currentColor, khung 24, nét 1,9 và đầu tròn. Không đặt thao tác chỉ bằng màu. assets/fonts có font Manrope kèm giấy phép OFL.
- Màu và số đo dùng contracts/tokens.json. Khi font thiết bị phóng lớn, ưu tiên nút chính và vùng cuộn. Kiểm tra VoiceOver và TalkBack, đổi hướng, bàn phím, thao tác một tay. Không phát rung liên tục khi có từng khối mới.
