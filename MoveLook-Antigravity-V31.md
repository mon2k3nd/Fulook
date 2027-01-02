# MoveLook V31 · Lệnh thi công sản phẩm để phát hành

Hãy thực thi ngay trong thư mục này với vai trò kỹ sư Android, iOS, kết nối và QA. Mục tiêu là người dùng cài MoveLook trên hai điện thoại vật lý, chuyển dữ liệu thật, tìm thấy và dùng được dữ liệu ở máy nhận. Không giao lại HTML, demo hay kế hoạch thay cho ứng dụng. Không yêu cầu tôi nhắc “tiếp tục” sau từng phần. Hãy tự chạy các lệnh build và test khả dụng. Khi thiếu công cụ, ghi rõ bằng chứng và tiếp tục phần độc lập.

## Quy định hình ảnh và kiểm thử V31

Áp dụng docs/10-ICONS.md và docs/11-QA.md cho tất cả màn hình hai nền tảng. Dùng đúng 31 SVG trong assets/icons, đặc biệt check.svg. Không thêm nền biểu tượng, không thay dấu xác nhận bằng glyph hệ thống. Trạng thái cài đặt, lưu dữ liệu và xác nhận phải dựa trên biên nhận thật. Bổ sung kiểm thử chọn một phần, thiếu quyền, sai thư mục, mở lại sau gián đoạn và xử lý lịch sử không hợp lệ. Bản thiết kế HTML chỉ dùng đối chiếu giao diện.

## Mốc bắt buộc đầu tiên

1. Kiểm tra Git và SDK hiện có. Tạo dự án trong apps/android và apps/ios. Nếu thư mục đã có mã hãy tích hợp an toàn. Tạo app Kotlin/Compose và Swift/SwiftUI. Chọn target SDK và dependencies được hỗ trợ thực tế. Tạo bản debug cài được. Không dùng một WebView, ứng dụng đọc local cùng máy hay máy chủ Python như sản phẩm.
2. Android A chọn một JPEG và một PDF vô hại bằng API hệ điều hành. Android B ghép bằng QR một lần. Dùng hai máy trên cùng mạng nội bộ đã cho phép, không cần lưu nội dung trên máy chủ. Cả hai phải xác thực đúng cặp trước khi chia sẻ chỉ mục. Đừng lấy localhost hoặc fixtures làm đích trên máy thật.
3. Trên B kiểm tra quyền và chỗ trước khi ghi. Đưa ảnh vào thư viện và tài liệu vào vùng người dùng truy cập được bằng API thích hợp. Ghi tạm an toàn, kiểm tra kích thước và digest, đồng bộ, cam kết, mở lại bằng định danh đích, xác minh dữ liệu đích sau cam kết. Dùng bộ thử giữ nguyên byte. Mở ảnh từ thư viện và PDF từ trình quản lý tệp. Không tính thư mục cache trong app là đích cuối.
4. Chạy lại với tên trùng khác nội dung, truyền lại cùng tệp, tắt mạng giữa chừng, khóa màn hình, bên nhận thiếu chỗ, từ chối quyền và hủy. Nguồn phải còn nguyên. Không ghi đè. Chỉ thử lại phần chưa đủ. Hiện báo cáo thật khi đã kiểm tra đích. Ghi rõ trạng thái từng bài.
5. Làm tương tự iOS ↔ Android và iOS ↔ iOS. Dùng cùng schema và fixture liên thông. Chỉ bổ sung cáp, Direct, tài khoản, ứng dụng, nền nâng cao khi có API và kiểm chứng. Nếu nền tảng không cho thực hiện thì báo trước và đưa vào hướng dẫn phụ. Không giả thành công.
6. native/core là hàm sao chép cấp thấp đã có kiểm tra máy tính. Đánh giá ghép vào worker của từng app hoặc thay bằng API streaming native tương đương có test. Không biến byte count thành bằng chứng dữ liệu đã được nhập. Không dùng bộ đo của prototype. Không nối app với máy chủ kiểm thử.

## Báo cáo bắt buộc trên máy nhận

Khi người dùng đang xem và hàng đợi tự động kết thúc, màn đầu là Báo cáo. Nếu app ở nền, thông báo mở thẳng màn này. Nguồn số liệu duy nhất là nhật ký thực tế theo session và revision. Hiển thị tên máy gửi đã ghép, thời gian đo, dung lượng lưu mới không tính bản đã có, số đã kiểm tra, số có sẵn, từng nhóm, mở được đến tệp đích. Tách tải ứng dụng, cài và đăng nhập. Nếu còn lỗi, báo Đã nhận một phần cùng số thiếu chính xác. Tại chân trang chỉ có một hàng Việc cần làm có số lượng. Chạm vào mới xuất hiện lý do, thử lại hoặc hướng dẫn tay. Điều chỉnh theo kết quả. Không đưa danh sách giới hạn lên thay báo cáo. Nhấn Xong giữ lịch sử có thể xem lại và xóa riêng.

## V31 · Bố cục báo cáo dùng cho bản native

- Khi sắp xếp kết thúc, tự mở kết quả ở máy nhận. Tiêu đề phản ánh trạng thái có bằng chứng. Dưới tiêu đề là mẫu máy gửi và thời gian đo thực tế. Giữ một dòng hoàn thành nổi bật. Không hiện dấu tích nếu vẫn còn lỗi truyền hoặc ghi.
- Ba cột bằng chứng cho dung lượng mới, số mục mới và số có sẵn. Mục có sẵn chỉ tính sau khi xác minh. Tổng số kiểm tra bằng mục mới cộng mục đã có. Không cộng lại các ứng dụng cửa hàng. Trường hợp chỉ có ứng dụng dùng số ứng dụng và bỏ thanh dung lượng.
- Thanh ngang cao 10 đơn vị, khoảng cách 2, bo tròn hai đầu. Dùng tỷ lệ byte thực của ba nhóm lưu mới lớn nhất và phần Khác. Tên và màu tương ứng nằm ngay dưới. Không dùng thanh làm tỷ lệ thành công hoặc phần trăm tiến độ. Chạm vào mở phân tích, liệt kê toàn bộ nhóm và lượng byte. Trình đọc màn hình phải đọc được số theo nhóm.
- Một đường ngang #CFDEED ngăn tổng quan với danh sách. Mỗi hàng có icon, nhãn, dung lượng mới hoặc trạng thái, số mục và mũi tên. Căn các cột số về bên phải. Đưa nhóm chưa đủ lên đầu. Hàng lỗi ghi số thực nhận trên tổng. Không dựa vào màu để báo lỗi.
- Tính số dòng nguyên vẹn vừa với vùng còn lại sau khi đo font và vùng an toàn. Không dùng số hàng cố định. Nút Tất cả mở toàn bộ danh sách và chuyển tới đầu vùng danh sách, Thu gọn quay lại tổng quan. Hỗ trợ phóng chữ mà không mất nút. Dùng chỉ báo cuộn hệ thống tự ẩn. Khi chỉ có vài mục, không tạo danh sách giả.
- Cố định chân trang tách bằng nét #C8DAEB. Việc cần làm là lối phụ kèm số chưa xử lý, hướng dẫn và lỗi chi tiết chỉ mở theo yêu cầu. Nếu không có việc thì hiện Thông tin thêm. Xong là thao tác chính khi đã xử lý hết phần tự động. Lỗi có thể khắc phục thì đưa Tiếp tục xử lý lên trước. Cho xem lại báo cáo.
- Kiểm tra màn hình 320×568, 360×740, 390×844, 412×915, 430×932, 600×700 và cửa sổ kép. Áp dụng cho màn trước khi chuyển, danh sách tùy chọn, hộp chi tiết, trang tìm tệp và thông báo. Không cắt nội dung dưới vùng thao tác, không lặp tên thư mục trùng tiêu đề. Test thử trên máy thật ở cỡ chữ lớn trước phát hành.

## Điều kiện nhận bàn giao

- Tạo bản Android cài thử, chuẩn bị AAB release, và dự án iOS build được bằng Xcode. Tạo archive hoặc bản cài thử iOS khi có môi trường và quyền ký hợp lệ. Console khi build, đường dẫn, version, commit và checksum phải khớp hiện vật. Không chứa khóa ký trong repo. Không tự tải lên cửa hàng.
- Kiểm tra production không có đường vào mã demo, hardcode tên máy, số mục, tốc độ, QR, trạng thái cấp quyền, cài ứng dụng hay tình trạng hoàn tất. Tách debug và release ngay từ đầu. Thử trên bản ứng viên phát hành.
- Lưu bằng chứng theo qa/device/README.md, kiểm tra python qa/release_gate.py. Không sửa gate để vượt lỗi. Chỉ báo ứng viên phát hành khi có build hợp lệ, hồ sơ các cặp máy, rà soát quyền riêng tư, kiểm tra con người và xác nhận đủ điều kiện. Nếu thiếu, báo BLOCKED cho phần đó, không gắn nhãn đã xong. Không dùng ảnh HTML, giả lập hoặc loopback làm bằng chứng máy thật.
- Báo mỗi đợt ngắn gọn bằng thay đổi mã, lệnh vừa chạy, tệp cài đặt thực tế, lỗi nào còn chặn và việc đang tiếp tục. Hãy bắt đầu từ mốc 1 và tiếp tục theo thứ tự ưu tiên.

## 1. Đọc và tạo dự án

1. Đọc README.md và toàn bộ docs/01–11. Đọc contracts, protocol, assets, prototype và qa. Chạy prototype/index.html ở dạng một máy và hai máy. Mở assets/motion/index.html. Xem thử từ chối quyền, cáp, mất kết nối, chờ xác nhận tài khoản, lỗi ghi, báo cáo và từng hướng dẫn. Không copy HTML thành một WebView.
2. Quy định hệ điều hành và quyền thực tế ưu tiên trước mọi giả lập. Kế tiếp là docs/02-PERMISSIONS.md và docs/07-REPORT.md cho hai chủ đề này, docs/01-USER-FLOW.md cho UX, docs/03-ENGINE.md và docs/09-PLATFORM.md cho kỹ thuật. docs/04-DESIGN.md và assets là chuẩn hình ảnh. Danh mục 190 trạng thái là tập tham chiếu kiểm thử, không tạo 190 Activity hoặc 190 lần bấm.
3. Kiểm tra công cụ, SDK, Git và tệp hiện có. Giữ nguyên bộ bàn giao. Tạo apps/android và apps/ios bên cạnh nó. Ưu tiên Kotlin + Compose và Swift + SwiftUI. Xác định bundle id, signing, domain và store ID dưới dạng cấu hình dev có thể thay, không giả mạo tên miền hoặc khóa. Ghi phiên bản SDK thực tế, build reproducible và lệnh chạy từ thư mục sạch. Nếu chưa có macOS thì vẫn triển khai phần logic, mã iOS và kiểm thử khả dụng, ghi rõ chưa chạy Xcode. Không giả báo đã build.
4. Tạo STATUS.md, TRACE.csv và DEV.md. TRACE có một hàng mỗi mã màn hình, vai, module, API, nhánh lỗi, test, bằng chứng. Trạng thái dùng chưa làm, đang làm, mock, qua test tự động, đã kiểm tra máy thật, bị giới hạn kèm lý do. Tách cấu hình demo và release bằng build flag. Dữ liệu mẫu không được lọt vào production.

## 2. Làm lát cắt thật đầu tiên

- Dựng logo hai mảnh và trang Gửi/Nhận. Một máy một vai. Tách UI khỏi engine. UI quan sát snapshot trạng thái bất biến. Không chép thanh công cụ preview, nút chuyển máy hoặc bộ tăng tốc ×8.
- Làm trước Android gửi một JPEG và một PDF sang Android qua LAN, dữ liệu người dùng chủ động chọn. Tạo QR ngắn hạn dùng một lần, chứng thực đúng cặp bằng thư viện chuẩn, thỏa thuận phạm vi, quét theo trang, hiển thị kế hoạch, truyền theo khối, lưu tại đích, mở lại và so sánh nội dung. Chạy thử ngắt mạng giữa chừng và gửi lại cùng tệp. Không ghi đè, không xóa nguồn, không tạo trùng. Không dùng HTTP không bảo vệ cho nội dung cá nhân. Không dùng dịch vụ máy chủ lưu tệp.
- Dùng cùng tập mẫu với iOS. Làm hai chiều Android/iOS và iOS/iOS. Nếu chưa có máy thật, tạo adapter loopback chạy trong test và ghi rõ phạm vi. Không lấy kết quả loopback làm chứng cứ qua thiết bị.
- Dùng protocol/schema.json làm khung ngoài. Bổ sung schema payload theo type, giới hạn độ dài, phiên bản, xử lý sai thứ tự và vé đã dùng. Hai fixture là ví dụ độc lập, payloadLength tính byte UTF-8 của JSON gọn. Chọn encoding thống nhất hai đầu trước khi triển khai. Mở rộng contracts/journal.sql bằng migration có kiểm thử, không lưu bí mật hoặc đường dẫn nhạy cảm vào log.

## 3. Trải nghiệm bắt buộc

- Nền trắng xanh nhạt, chữ gọn, không trang chào dư. Hai mảnh ghép đúng mặt nạ để tạo khe âm, tách xuống bên trái cao hơn cho Gửi, bên phải thấp hơn cho Nhận. Áp dụng tài nguyên và thời gian trong docs/04. Giảm chuyển động theo hệ thống. Không kéo giãn logo, không nhồi thêm logo trang con.
- Khi bấm vai, hệ thống tự hiện yêu cầu cần thiết theo thứ tự. Một callback một bước. Không có trang xin quyền lặp. Từ chối khi còn hỏi được thì Thử lại gọi API ngay. Bị chặn thì Mở Cài đặt rồi tự đọc lại. Không cho phép hỏi vòng lặp, xin toàn bộ bộ nhớ, dùng accessibility tự bấm hoặc ép quyền thông báo. Trường hợp chỉ cấp một phần phải cho dùng phần đó và giải thích giới hạn. Hệ thống có quyền quyết định giao diện và thời điểm hiển thị.
- Sau mã QR, máy gửi chờ và chỉ xử lý yêu cầu bắt buộc. Máy nhận điều khiển chính. Cáp và Direct phải kiểm tra hỗ trợ và khả năng truyền thực trước hiển thị. Không hứa một mã tự cài app rồi tự chuyển nếu hệ điều hành không hỗ trợ.
- Chọn Chuyển hết, Cơ bản, Tùy chọn. Truy cập từng mục con. Giữ bản nháp. Khóa mục không khả dụng, dấu ! giải thích vì sao và cách khác. Hiện phạm vi, số mục, ước lượng và mọi khác biệt trước khi người dùng đồng ý. Không truyền nội dung trước khi xác nhận cần thiết hoàn tất. Chỉ dùng luồng xác nhận thật của nhà cung cấp khi được hỗ trợ. Nếu không có luồng thì đưa Đăng nhập vào việc cần làm. Không thu mật khẩu, token hay mã OTP của dịch vụ khác.
- Hai máy đều có thể tạm dừng hoặc hủy trong khi truyền. Hiện số thực, không suy số mục từ phần trăm byte. Không có tổng thì hiển thị số đã tìm thấy. Không báo rút cáp khi còn thiếu nội dung. Chỉ gửi biên nhận bàn giao khi mọi mục cần nguồn đã đủ và bền vững trên đích. Chạy ghi và xác minh song song có giới hạn. Không ép mọi việc chờ truyền xong mới bắt đầu.
- Rời app, khóa máy, hết thời gian nền, mở lại sau kill, thay đổi mạng và quyền phải cùng đọc một nhật ký. Đừng cộng thời gian đã trôi vào lượng công việc đã làm. Không mở hộp thoại khi ở nền. Chỉ báo tiếp tục dưới nền khi OS thực sự hỗ trợ. Thông báo cần ẩn chi tiết riêng tư.
- Khôi phục đúng thư mục, album hoặc vị trí tương đương hợp lệ. Tách tải, cài, dữ liệu riêng, đăng nhập, bố cục và xác minh. Chỉ xếp khi có adapter đủ quyền. Không biến thao tác mở cửa hàng thành cài thành công. Không đọc vùng riêng, không cài lén, không hứa nhân bản điện thoại.
- Tự mở báo cáo sau xử lý hoặc từ thông báo. Hiển thị kết quả định lượng, chi tiết từng nhóm và vị trí thay đổi, việc còn cần làm + lý do + cách xử lý. Chỉ retry phần lỗi. Hướng dẫn chuyên biệt theo nền tảng. Ghi chú người dùng không thay đổi số đã xác minh. Luôn giữ lịch sử có thể xóa riêng. Không kết luận an toàn xóa máy gửi.

## 4. Nghiệm thu và bàn giao

Ở mỗi đợt chạy build, lint, unit, integration và UI test phù hợp. Thử bốn cặp OS, Wi-Fi, cáp hỗ trợ, thiếu chỗ, bỏ quyền, mất kết nối đúng lúc ghi, tệp trùng tên khác nội dung, tệp lớn, hàng chục nghìn mục, sai thư mục, mất icon, khóa màn hình, tắt ứng dụng, lỗi cửa hàng và xác nhận hết hạn. Kiểm tra chữ lớn, màn hình gập, 320×568 đến tablet, xoay ngang và trình đọc màn hình. Không đánh dấu qua nếu chỉ có ảnh tĩnh.

Mỗi mốc báo tệp đã thay đổi, lệnh và kết quả đã chạy, phiên bản, bằng chứng, rủi ro, việc chưa xác minh, cách chạy và việc tiếp theo. Tiếp tục các hạng mục độc lập nếu thiếu một SDK. Bàn giao source, hướng dẫn build, báo cáo QA, cấu hình ví dụ không chứa khóa, danh sách quyền và lý do, assets, schema, bản kiểm thử nếu build được. Chỉ nhận là sẵn sàng phát hành khi có bằng chứng máy thật. Bắt đầu ngay bằng kiểm kê thư mục và lát cắt truyền tệp thật.
