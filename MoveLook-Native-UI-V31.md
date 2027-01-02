# Yêu cầu thực thi cho Antigravity · MoveLook Native V31

Bạn là kỹ sư triển khai sản phẩm mobile MoveLook. Hãy mở workspace, đọc tài liệu và trực tiếp viết mã, build, chạy, so sánh và sửa. Mục tiêu là người dùng cài ứng dụng lên điện thoại thật, mở ra nhận đúng giao diện và chuyển động của bản V31 tôi đã duyệt, chuyển dữ liệu thật giữa hai máy và nhận báo cáo đúng.

**Giữ nguyên thiết kế V31. Tôi không yêu cầu sáng tạo giao diện mới.** Nếu project đã có mã, kiểm tra hiện trạng và tích hợp có chọn lọc. Giữ các tính năng hoạt động, lịch sử Git, cấu hình và thay đổi của tôi. Không xóa project, thay framework, reset repo hoặc đưa nguyên thư mục bàn giao vào gói release.

## 01. Đầu vào và thứ tự ưu tiên

1. Mở reference/MoveLook-Report-V31.html. Đây là mẫu báo cáo gốc được duyệt. Mở prototype/index.html để quan sát intro và hành trình đầy đủ. Hai file là tài liệu thiết kế dùng tại máy phát triển. Không triển khai web, WebView, PWA, React Native, HTML renderer hay chạy localhost để trình diễn sản phẩm. Không bọc file HTML thành APK.
2. Đọc AGENTS.md, MoveLook-Antigravity-V31.md và docs/01–11. Đọc prototype/ui.css từ đầu đến cuối, đặc biệt các ghi đè ở cuối V31. Đọc prototype/app.js để hiểu các lớp, đường SVG, mặt nạ, cử động, tên màn, trạng thái và sự kiện. Không dịch timer mô phỏng thành nghiệp vụ thật.
3. Dùng assets/brand/geometry.json, MoveLook.svg, send.svg, receive.svg, assets/icons/*.svg, assets/fonts, assets/motion/frames.json, assets/android và assets/ios. Có 31 glyph với hai nét. Không vẽ lại tùy ý, không đổi font, không tự chọn icon tương tự.
4. Dùng reference/390x818.json làm số đo gốc khi thư mục reference có sẵn. So với reference/320x568.json, 430x932.json và 600x700.json. Nếu chỉ có bộ V31 cũ, lấy thông số trong prompt này rồi đo trực tiếp prototype/index.html. Các file chứa vị trí và kiểu của thành phần trên 19 trạng thái. Đọc contracts/Screens.csv, screens.json, flows.json, resources.json, tokens.json. Mã màn trong atlas là ca dùng và kiểm thử, không phải 190 lần nhấn Tiếp.
5. Khi mâu thuẫn, giữ quy định OS, an toàn và sự đồng ý của người dùng. Về giao diện, ưu tiên ảnh render thực tế của V31 cùng thông số cuối, tiếp đến SVG và JSON đã đo, rồi tài liệu chữ. Các định nghĩa cũ như icon có nền tròn, vòng sáng, dấu tích trắng hoặc hộp tóm tắt tô nền đã bị thay thế. Không khôi phục chúng.
6. Khi có khác biệt bắt buộc do OS, ghi lại màn, lý do và ảnh đối chiếu. Không tự thay đổi những thành phần còn lại.

## 02. Nền tảng và cấu trúc

- apps/android dùng Kotlin, Jetpack Compose, Gradle Kotlin DSL và Android SDK. apps/ios dùng Swift, SwiftUI và Xcode. App chạy độc lập một vai trên mỗi điện thoại. Có thể dùng thư viện hệ thống, Canvas, Path và vector native.
- Tách các thành phần dùng chung như MoveLookTheme, TypeScale, Metrics, Icon, Check, LogoLayers, TransferField, RoleButton, TopBar, PrimaryAction, DataRow, SectionRule, ProgressLine, DeviceLabel, ReportSummary, StorageDistribution, FollowUpSheet. Không dựng một màn hình khổng lồ. Tách dữ liệu hiển thị, hành động, điều phối phiên và adapter OS.
- Android dùng layout constraints, BoxWithConstraints, Canvas, drawWithCache, LazyColumn và transition khi cần. iOS dùng Layout hoặc GeometryReader tại cấp container, Canvas, Path, TimelineView ở vùng động và danh sách tùy biến. Tránh padding ngầm, large title mặc định, elevation, kiểu Button và nền List của framework khi chúng làm sai mẫu.
- Không render giao diện bằng ảnh chụp. Không lấy số đo tuyệt đối của một máy rồi áp cho mọi máy. Không đưa thanh công cụ HTML, khung viền máy giả, chữ “Bản thử”, đồng hồ ×8, danh mục 190 màn, nút đổi vai hoặc bộ tạo dữ liệu giả vào app.
- Nếu bắt đầu từ thư mục trống, làm ngay app Android cài được. Tạo iOS song song nếu môi trường cho phép. Khi thiếu Mac, tiếp tục mã iOS và phần Android có thể kiểm chứng, ghi rõ chưa build iOS. Không chờ tôi nhắc từng màn.

## 03. Quy ước đo và bố cục

W và H là khung nội dung khả dụng của một máy sau khi xử lý vùng an toàn đúng một lần. Nền kéo ra cạnh màn hình. Tọa độ test tính từ góc trái trên khung nội dung. So sánh ở mật độ logic, Android dp và sp tại fontScale 1, iOS pt với cỡ chữ chuẩn. Chỉ chia pixel vật lý theo mật độ khi nhập kết quả kiểm thử. Không nhập thanh công cụ 53 px của bản preview hoặc viền cửa sổ vào kích thước thiết kế.

Bốn bộ đo dùng rect = [x, y, rộng, cao], font = [cỡ, độ đậm, chiều cao dòng, khoảng chữ]. Số thứ tự cuối khóa là thứ tự trong các phần tử hiển thị của màn đó. Dùng để kiểm tra hộp bố cục, không thay thế constraint. Hệ tọa độ động của logo là 390 × 810, khác viewport nội dung tham chiếu 390 × 818.

| Thuộc tính | Giá trị thiết kế |
|---|---|
| Chữ chính | #112545 |
| Chữ phụ | #506684 |
| Nút chính | #155FE8, nhãn trắng |
| Nút phụ | #EDF5FF, nhãn #1E54AB |
| Nền màn thường | Gradient 172°, #F4F9FF sang trắng tại 44% |
| Nền trang đầu | Gradient 165°, trắng 12%, #EAF6FF 54%, #FAFDFF 85% |
| Nền tiến độ | Trắng sang #F7FBFF 50%, kết thúc #EDF7FF |
| Font | Manrope 400 và 700 từ assets/fonts, đầy đủ dấu tiếng Việt |
| Lề ngang | Trang đầu 0,076W, màn thường 0,064W |
| Lề dọc | Màn thường 0,025H và 0,035H theo mẫu. Không cộng safe area hai lần |
| Tiêu đề thông thường | clamp(26, 0,08W, 36), cao dòng 1,19, tracking −0,048 em |
| Chữ thường | clamp(13, 0,038W, 16), giãn dòng mô tả 1,55 |
| Nút chính | Rộng bằng vùng nội dung, cao clamp(48, 0,07H, 62), bo 22, không viền |
| Vùng bấm | Mở rộng bằng hit slop khi cần đạt 48 dp Android hoặc 44 pt iOS mà không phóng nét icon |

Ở W=390, lề H01 xấp xỉ 29,64 và lề chung 24,96. Căn theo baseline chữ thật. Đo chuỗi “Chuyển”, “dữ liệu.”, “Đã nhận dữ liệu”, “Đã kiểm tra” để tránh cắt dấu bên trên. Android kiểm tra font padding và lineHeight. iOS kiểm tra cap height và leading. Không dùng màu động theo wallpaper ghi đè thương hiệu. Thiết kế chuẩn là sáng, tôn trọng setting trợ năng. Khi chữ lớn, cho phép xuống dòng hoặc cuộn thay vì ép cỡ.

## 04. Intro, logo và trang chọn vai H01

Lần mở bình thường bắt đầu tại intro rồi đứng ở Gửi/Nhận. Bản HTML báo cáo tự mở kết quả để duyệt UI. Không lấy hành vi khởi động đó cho app thật. Mở từ thông báo có phiên thì phục hồi đúng màn và không phát lại intro. Khi hệ điều hành đã hiển thị splash, nối liền vào frame đầu. Không nhân đôi logo hoặc để lộ khung trắng.

- Khối tấm gốc rộng 166, cao 190. Dùng nguyên path và hai path cắt trong geometry.json. SkewX −8,53°. Tấm Nhận đậm nằm sau, Gửi sáng nằm trên. Tâm tĩnh lần lượt (41,32) và (−41,−32). Gradient tấm Gửi #A6E3FF → #51B5FC, tấm Nhận #397DFB → #104FCE. Không tô mũi tên trắng. Khe mũi tên phải là phần rỗng thật do mask. Dùng clip difference hoặc compositing riêng cho từng lớp. Giữ các mặt nạ riêng khi hai tấm đi ra.
- Dùng một timeline chung, t tính bằng mili giây từ lúc bắt đầu. Không dùng hai animation lệch clock. Lấy mẫu từ đồng hồ khung hình. Khi rớt frame lấy trạng thái theo thời gian hiện tại. Độ mượt không phụ thuộc tần số quét.
- Hàm E(z) lấy v = clamp(z,0,1) rồi trả v³(10−15v+6v²). Với k = 0 cho Gửi, 1 cho Nhận. d = −1 cho Gửi và +1 cho Nhận. Dùng cùng phép biến đổi và thứ tự như paint trong mã tham chiếu.

```text
a = E((t - 48*k) / 510)
u = E((t - 705 - 35*k) / 785)
b = sin(π*u)
x = 195 + d * (41 + (1-a)*215 + 51*u + 14*b)
y = 371 + d * (32 - 4*u + 52*(1-a)) + 236*u - 24*b
tile = translate(x,y) rotate(d*(1-a)*16°) translate(-41*d,-32*d)
mask = translate(-d*(1-a+u)*180,0)
labelAlpha = E((t - 1210 - 45*k)/315)
labelOffsetY = 10*(1-labelAlpha)
```

Cả hai mảnh đã ghép lúc 558 ms. Giữ tới 705 ms. Sau đó hai tấm đi theo cung xuống dưới. Đích trên bản vẽ 390 × 810 là (103,579) và (287,635). Vùng bấm Gửi cao hơn Nhận. Không zoom toàn logo hoặc dùng bounce mặc định. Vào khung tĩnh khoảng 1.600 ms. Đối chiếu các mốc 0, 255, 510, 558, 705, 960, 1.210, 1.490, 1.570, 1.600 ms. assets/motion/frames.json có 97 mẫu. So sánh đường cắt lẫn vị trí, đặc biệt tại 558 và 960 ms.

- Top bar, tiêu đề và minh họa lần lượt có opacity E((t−870−70j)/520), j=0,1,2. Offset y từ 14 về 0. Thành phần đã thấy và sẵn sàng phải nhận chạm đầu tiên. Không để một lớp trong suốt chặn thao tác.
- Góc trên trái hiển thị logo 32 và tên MoveLook, khoảng cách 9. Góc phải nút trợ giúp trong suốt. Không có câu mô tả thêm. Tiêu đề hai dòng căn trái, dòng 1 “Chuyển”, dòng 2 “dữ liệu.”, riêng dấu chấm #2885F5. Cỡ min(0,131W,0,0665H), cao dòng 1,105, tracking −0,045 em.
- Trường minh họa ở y=0,28H, cao 0,31H, ngang hết W. Chép đúng các đường cong và hình liên hệ, ảnh, tài liệu trong field() và paint(). Tránh thay bằng emoji. Chu kỳ nghỉ và trôi ở home 6.800 ms, ở tiến độ 5.100 ms. Minh họa chỉ trang trí, không quyết định số liệu.
- Vùng bấm Gửi x=0,06W, y=0,60H, rộng 0,41W, cao 0,23H. Nhận x=0,53W, y=0,67H, cùng kích thước. Nét Gửi xanh, nhãn #082E60. Nhận dùng nét và chữ trắng. Chữ min(0,065W,0,036H), icon 0,10W trên màn chuẩn. Khi cửa sổ rộng, giữ hình tấm và độ nghiêng, neo nhãn theo tâm từng tấm. Không ép hai nút ngang hàng.

## 05. Bộ icon, chuyển cảnh và tương tác

Dùng chính xác assets/icons/*.svg. Nét 1,9 trong khung 24, bo đầu và góc. Nét đầu #278AD8, nét sau #1957C3. Tất cả icon trong app trong suốt. Không thêm nền vuông, vòng tròn hay halo. Giữ nền nút chức năng theo thiết kế. Ngoại lệ biểu tượng hệ điều hành do OS quyết định.

- Dùng một check.svg duy nhất. Nét dày 3,5. Đường 1 M3.4 12.2 L8.65 17.45. Đường 2 M10.75 17.05 L20.6 6.35. Animate stroke trim trong 320 ms mỗi nét, nét 2 bắt đầu tại 180 ms, kết thúc chung 500 ms. Hai màn gửi và nhận dùng đúng cùng glyph và kích thước tương ứng khi cùng viewport. Không áp dụng thời gian 620 ms của các bản cũ.
- Mục được chọn dùng dấu tích hai màu không nền, chưa chọn dùng khung mảnh bo 7, chọn một phần dùng minus.svg. Cập nhật tri-state cho trợ năng. Dấu ! chỉ dùng cho hạn chế có lý do và phải có vùng bấm riêng.
- Màn mới xuất hiện từ y=10 về 0 và opacity 0,28 về 1 trong 300 ms, cubic-bezier(.2,.77,.22,1). Các hàng đầu tiên dịch tối đa 14 trong 360 ms, trễ 55+45k ms, tối đa 8 hàng. Không phát lại mỗi khi cập nhật số liệu. Đổi gói thì trượt dấu tích 310 ms. Nhấn nút co trong giới hạn 0,965 rồi trả về, 160 ms. Không để animation chặn điều hướng.
- Vòng chờ hai mảnh logo có chu kỳ 1.650 ms. a=sin⁴(πt/1650). Mỗi tấm dịch (44da,15da), mask dịch (−160da,0). Giảm chuyển động thì hiển thị trạng thái tĩnh. Không lặp animation khi ở nền. Không đặt thời gian tối thiểu cho phục hồi chỉ để chờ hiệu ứng.

## 06. Thi công từng màn và từng trạng thái

### Quyền và ghép đôi

Chọn Gửi hoặc Nhận kích hoạt kiểm tra quyền phù hợp. Bỏ qua quyền đã cấp. Khi cần, gọi API native theo thứ tự, một yêu cầu tại một thời điểm. Để OS vẽ hộp thoại. Không tạo bản sao hộp thoại iOS hoặc Android theo ảnh mô phỏng. Nếu từ chối mà còn hỏi được, hiển thị Thử lại và gọi lại API tại lần bấm đó. Bị chặn thì Mở Cài đặt, quay lại tự kiểm tra. Cho bỏ từng nhóm phù hợp và ghi rõ trên máy nhận. Không hỏi vô hạn. Trình chọn tệp dùng UI thật của máy.

Máy gửi chỉ có một QR và nút cáp nếu cặp máy hỗ trợ. Máy nhận quét qua camera thật. Không sao chép hình QR mẫu vào sản phẩm. Tên thiết bị từ hệ thống trong phạm vi cho phép. Chưa ghép thành công không công khai chỉ mục. Khi đã xác thực đúng cặp, tự đi tiếp. Cáp chỉ sạc phải có lựa chọn chuyển phương thức. Chưa có ứng dụng thì chỉ dùng liên kết đã được xác minh khi cấu hình ở cửa hàng và tên miền thực sự sẵn sàng.

### Rà soát, chọn và duyệt

Máy gửi giữ vòng chờ và tên máy nhận, không hiển thị tiến độ rà soát song song. Máy nhận hiển thị nhóm đang tìm, số mục đã tìm. Nếu chưa có tổng chính xác, dùng trạng thái chưa xác định. Tránh phần trăm giả. Hết quyền trong khi tìm thì giải quyết đúng nhóm.

Trang “Chọn dữ liệu” giữ ba hàng Chuyển hết, Cơ bản và Tùy chọn. Lựa chọn đổi dấu tích, số và ETA, không khởi tạo lại toàn màn. Tùy chọn mở tất cả nhóm, nhóm con, phương án lọc. Bấm tên nhóm để xem từng mục. Bấm ô chọn chỉ đổi trạng thái. Từng ứng dụng có thể chọn riêng nếu thiết bị thực sự cung cấp danh sách. Giữ vị trí cuộn, bộ lọc và lựa chọn khi quay lại. Nút chọn tất cả đổi nhãn ngay sau khi bỏ chọn một mục.

Trang “Trước khi chuyển” có tổng dung lượng, thời gian ước tính, khác biệt dự kiến, tài khoản cần duyệt và nút Bắt đầu chuyển. Tài khoản chỉ xin xác nhận thật khi có API chính thức. Máy nhận chờ trên đúng phiên, máy gửi xử lý yêu cầu. Nếu tài khoản thứ hai bị từ chối chỉ thử lại mục còn thiếu khi xác nhận trước còn hợp lệ. Không dựng giao diện giả của Google và không tự nhận đã đăng nhập.

### Đang gửi, đang nhận, kiểm tra và sắp xếp

- Hai vai cùng ngôn ngữ hình ảnh. Đầu trang tên thiết bị bên kia. Tiêu đề, phần trăm lớn và ETA căn trái. Phần dưới có tên nhóm, số đã chuyển / tổng số, thanh cao 5 và lượng byte. Cỡ số chính min(0,22W,0,11H), dấu phần trăm bằng một nửa. Nút Tạm dừng, Tiếp tục, Hủy hoạt động trên cả hai thiết bị. Chỉ cập nhật phần thay đổi.
- Số byte phải từ dữ liệu được xác nhận. Số mục từ biên nhận độc lập. Tên file, kích thước, thời gian, danh bạ, ứng dụng và tên thiết bị không được dùng fixture trong release. Chỉ hiển thị tốc độ và thời gian khi có đủ dữ liệu đo.
- Khi ra nền, tiếp tục theo chính sách hệ điều hành và lưu mốc. Trở lại đọc nhật ký. Không dùng thời gian trôi qua để tăng phần trăm. Mở thông báo đi đúng phiên sau mở khóa. Không để lộ thông tin cá nhân trên màn khóa.
- Máy gửi chỉ hiển thị “Đã gửi xong” và cho rút cáp khi máy nhận xác nhận đã có đủ phần cần từ máy gửi. Máy nhận thực hiện hàng đợi đưa tệp vào nơi sử dụng, kiểm tra ứng dụng và bố cục khi có quyền. Hàng độc lập tiếp tục chạy nếu một hàng bị chặn. Chỉ hiện tác vụ thực có. Không có nút tốc độ mô phỏng hoặc phép thử mất mạng trong app.
- Tệp trùng đã kiểm tra giữ riêng. Tệp khác nội dung trùng tên không ghi đè. Sai thư mục không tính như giữ nguyên. Khi chuyển khác hệ, chỉ dùng vị trí tương đương nếu được thông báo và chấp thuận. Ứng dụng đã tìm thấy, đã tải, đã cài và đã đăng nhập là những trạng thái khác nhau.

### Báo cáo V31 là màn bắt buộc

Sau khi xử lý tự động kết thúc, chuyển thẳng đến báo cáo trên máy nhận nếu app đang mở. Không có màn trung gian cần bấm “Xem báo cáo”. Nếu đang nền, thông báo dẫn thẳng vào kết quả khi được chạm. Dùng ảnh và số đo từ reference/MoveLook-Report-V31.html cho phần này.

1. Trên cùng, “Báo cáo” bên trái và “Chi tiết” bên phải. Không huy hiệu hoặc logo thừa.
2. Chính giữa là check.svg hai màu, không nền, không vòng sáng. Tiêu đề “Đã nhận dữ liệu”, dưới là “Từ {máy gửi} · {thời lượng}”. Khi còn thiếu thì dùng alert và “Đã nhận một phần”, số lượng thực nhận. Nếu chỉ có ứng dụng, sử dụng trạng thái phù hợp.
3. Ba cột gồm dung lượng đã lưu mới, số mục mới, số đã có sẵn. Hai vạch dọc mảnh. Không nền thẻ. Số mục đã kiểm tra bằng số mới cộng số trùng đã xác nhận. Không cộng ứng dụng cửa hàng vào tổng tệp.
4. Thanh ngang chia theo dung lượng mới, cao 10, khoảng cách 2, các đầu ngoài bo tròn. Tối đa ba nhóm dung lượng lớn nhất và Khác. Chú thích màu cùng thứ tự. Chạm thanh mở phân tích. Không dùng tỷ lệ cố định. Không có dung lượng mới thì bỏ thanh. Bảng màu biểu đồ riêng của bản V31 nằm tại tint30 và pieces30 trong mã mẫu. Màu biểu đồ không thay cho màu icon.
5. Đường ngang #CFDEED. Dòng “{n} mục đã kiểm tra” và “Tất cả ({số nhóm})”. Hàng gồm icon trong suốt, tên, dung lượng hoặc trạng thái, số mục căn phải và chevron. Hàng thiếu đứng trước. Chỉ hiện số hàng trọn vẹn vừa khoảng còn lại, tự đo sau khi biết cỡ chữ thật. Không cắt nửa hàng. Khi mở rộng, cuộn đến đầu danh sách, có Thu gọn. Khi danh sách ngắn, ẩn nút thừa.
6. Chân trang cố định có đường ngang #C8DAEB. “Việc cần làm” và số tác vụ ở hàng nhỏ. Chỉ mở lý do và hướng dẫn khi chạm. Không tràn danh sách lỗi lên trang chính. Không có việc cần làm thì thay bằng Thông tin thêm. Xong là nút xanh chính. Lỗi có thể sửa thì có Tiếp tục xử lý và đóng báo cáo. Cho mở lại lịch sử. Ghi chú “Tôi đã làm xong” không thay đổi số đã xác minh.
7. Máy gửi hiển thị cùng check.svg ở giữa, tiêu đề “Đã gửi xong”, dung lượng đã gửi và tên máy nhận, “Có thể ngắt kết nối.”, nút Xong ở đáy. Dùng đúng khoảng trống của V31. Không hiển thị báo cáo đầy đủ giống máy nhận.

## 07. Bảng đối chiếu nhanh ở vùng 390 × 818

Đơn vị logic, làm tròn tới 0,1. Chỉ áp dụng khi cùng nội dung mẫu, ngôn ngữ, cỡ chữ, hướng dọc và vùng hiển thị. Các số dưới đây là hộp bố cục, không phải kích thước nét bên trong SVG.

| Màn | Thành phần | x | y | Rộng | Cao |
|---|---|---:|---:|---:|---:|
| Đầu | Thanh trên | 29,6 | 20,4 | 330,8 | 46 |
| Đầu | Tiêu đề hai dòng | 29,6 | 119,6 | 330,8 | 112,9 |
| Đầu | Minh họa | 0 | 229,0 | 390 | 253,6 |
| Đầu | Vùng bấm Gửi | 23,4 | 490,8 | 159,9 | 188,1 |
| Đầu | Vùng bấm Nhận | 206,7 | 548,1 | 159,9 | 188,1 |
| Chọn | Chuyển hết | 25 | 372,6 | 340,1 | 82,6 |
| Chọn | Cơ bản | 25 | 477,3 | 340,1 | 82,6 |
| Chọn | Tùy chọn | 25 | 582,0 | 340,1 | 82,6 |
| Chuyển | Thanh tiến độ | 25 | 563,4 | 340,1 | 5 |
| Gửi xong | Dấu tích | 164,7 | 280,5 | 60,5 | 60,5 |
| Gửi xong | Xong | 25 | 732,1 | 340,1 | 57,3 |
| Báo cáo | Dấu tích | 164,7 | 66,3 | 60,5 | 60,5 |
| Báo cáo | Tiêu đề | 25 | 142,8 | 340,1 | 31,6 |
| Báo cáo | Ba cột | 25 | 223,2 | 340,1 | 45,7 |
| Báo cáo | Thanh dung lượng | 25 | 286,9 | 340,1 | 10 |
| Báo cáo | Hàng nhóm đầu | 25 | 391,9 | 340,1 | 57,7 |
| Báo cáo | Việc cần làm | 25 | 689,3 | 340,1 | 46 |
| Báo cáo | Xong | 25 | 740,3 | 340,1 | 57,3 |

## 08. Bắt buộc đóng vòng kiểm tra hình ảnh

Không kết luận giống mẫu chỉ dựa trên việc mã compile được. Thực hiện cho từng màn chính trên cả hai nền tảng.

1. Tạo bộ UI test riêng chỉ có trong test target. Dùng cùng dữ liệu với preview để bố cục so sánh được. Không cho phép đưa fixture, nút debug hoặc thanh điều khiển preview vào release. Dùng font đã tải xong. Hình tĩnh được đo ở Reduce Motion và font mặc định. Các frame chuyển động được đo riêng.
2. Kết xuất ảnh mẫu tại máy phát triển bằng preview gốc. Chỉ lấy bounding box của #a hoặc #b đang hiện. Trên cửa sổ hẹp có thể dùng viewport trình duyệt W × (H+53) để bù thanh preview. Khi dùng hai vai, cắt từng máy. Không đưa bóng, khung, thanh desktop vào ảnh đối chiếu.
3. Chạy app native trên emulator hoặc simulator cho vòng kiểm tra hình ảnh. Export ảnh và bounds thực từ giao diện bằng Compose test tags và boundsInRoot hoặc layout anchors trên SwiftUI. Trừ gốc vùng an toàn, chuyển về đơn vị logic. Dùng cùng dữ liệu thử. Gắn ID test bền vững, ánh xạ chúng sang khóa trong reference. Không đưa rect tham chiếu vào mã sản phẩm làm kết quả giả.
4. Nếu có script qa/compare_layout.py, xuất JSON có cùng dạng với reference. Mỗi màn có viewport, phase, role, elements. Mỗi phần tử có rect. Chạy python qa/compare_layout.py 390x818 actual.json. Script kiểm tra hình học, không kiểm tra màu hay thời gian. Nếu khác quá 2 đơn vị, tìm sai constraint, padding hoặc font. Không sửa file gốc để làm test xanh.
5. Chồng ảnh ở 50% opacity và xuất bản đồ sai khác. So sánh mắt thường ở mức 100% và 200%. Kiểm tra ít nhất logo, đường cắt, tâm icon, khoảng trống, tỷ lệ chữ, điểm xuống dòng, màu nền, đường phân cách, bán kính, vị trí thanh cuối. Che duy nhất nội dung biến động, camera, QR thật và phần hệ điều hành kiểm soát. Không che vùng app tự vẽ để giảm sai số.
6. Mục tiêu tôi đề xuất cho test cùng điều kiện là sai số vị trí và kích thước tối đa 2 đơn vị logic, baseline tối đa 2, màu phẳng theo đúng mã, không sai dòng chữ, không icon thay thế, khung thời gian sai tối đa một frame trên máy test ổn định. Khác biệt raster chữ Android và iOS phải được xem riêng. Đây là tiêu chí kiểm tra cần đạt, không phải tuyên bố đã giống tuyệt đối.
7. Nếu màn chưa đạt, tự sửa và đo lại. Lưu trước, sau, chênh lệch, nguyên nhân và test tương ứng. Với thiết bị thật, kiểm tra màn nhỏ, màn lớn, máy gập, xoay ngang, bàn phím, chữ 130% và 200%, TalkBack và VoiceOver. Khi tăng chữ, đọc được và thao tác được ưu tiên hơn giữ tọa độ tuyệt đối.
8. Ghi kết quả tại reports/ui với thư mục Android và iOS, từng viewport và trạng thái. Báo riêng thiếu thiết bị, chưa build, thiếu quyền. Không dùng ảnh preview làm bằng chứng đã chạy app native.

## 09. Trình tự thực thi và định nghĩa hoàn thành

- Đầu tiên kiểm kê SDK và workspace, thiết lập native project và theme. Chạy được H01, intro, chuyển vai và màn báo cáo trong UI test. Đo và chỉnh trước khi nhân rộng component.
- Trong cùng đợt tiếp tục làm lát cắt thật hai máy Android, QR xác thực, chọn JPEG và PDF, truyền qua mạng cục bộ, mở lại kiểm tra tệp đích, báo cáo. Dùng native/core và qa/transfer.py như tài liệu thử luồng byte. Chúng chưa thay cho app di động. Không cần máy chủ lưu nội dung.
- Mở rộng Android và iOS, xử lý quyền, các nhóm, nền, ngắt kết nối, hủy, retry, dọn tạm, lịch sử, ứng dụng tương thích. Chỉ bật khả năng kiểm chứng được. Theo dõi đủ 190 mã màn và 17 tuyến trong TRACE.csv. Không hiển thị khả năng không có dưới dạng đã thành công.
- Mỗi đợt ghi tệp đã thay đổi, lệnh build/test, trạng thái từng màn, ảnh reference/native/diff, APK cài thử khi build được và lỗi còn tồn tại. Chạy kiểm thử release theo qa/device/README.md. Không tự điền chứng cứ, không tự ký thay người duyệt, không xuất bản khi chưa được ủy quyền.
- Nếu thiếu thiết bị thật hoặc SDK, đánh dấu BLOCKED cho phần tương ứng. Tiếp tục phần không phụ thuộc. Không dừng ở câu trả lời tư vấn. Đọc yêu cầu này xong hãy bắt đầu sửa hoặc tạo mã native ngay.
