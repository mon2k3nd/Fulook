
const flows24=[["Chuyển qua Wi-Fi", ["H01", "U01", "P19", "H02", "U02", "H03", "K03", "K07", "S01", "D01", "D07", "D08", "D09", "A01", "A02", "T01", "T11", "R02", "R05"]], ["Chuyển qua cáp", ["H01", "U01", "H02", "U02", "K10", "K11", "K06", "K07", "S01", "D01", "D07", "D08", "D09", "T02", "T11", "R01", "R02", "R05"]], ["Máy nhận chưa cài app", ["H04", "U02", "P01", "P02", "H03", "K03", "K07"]], ["Máy gửi khó thao tác", ["F02", "U01", "H02", "K03", "K07", "S02", "S01", "D01"]], ["Khác hệ điều hành", ["B01", "B03", "U02", "P05", "H03", "K03", "K07", "S01", "D01", "D07", "D08"]], ["Từ chối camera", ["U02", "P01", "P02", "P03", "P01", "P02", "H03"]], ["Chọn từng ảnh", ["D01", "D03", "L01", "L02", "L04", "L02", "D03", "D07"]], ["Xử lý thiếu chỗ", ["D07", "D10", "D11", "D07", "D08", "D09"]], ["Cần xác nhận", ["D09", "A01", "A02", "A03", "A01", "A02", "U09", "T01"]], ["Dừng và nối lại", ["T01", "T03", "T05", "T06", "T03", "T01", "T11", "R02", "R05"]], ["Thử lại mục lỗi", ["T11", "R02", "R04", "G07", "R07", "R05"]], ["Mở từ thông báo", ["N03", "T05", "T06", "T01", "T11", "R02", "R05"]], ["Xem báo cáo", ["R05", "R06", "G09", "G10", "R06", "R05"]], ["Quyền riêng tư", ["F01", "F03", "F05", "X05", "F08", "F11", "F05"]], ["Thử lại quyền máy gửi", ["H01", "U01", "P10", "P11", "U04", "U01", "P19", "H02"]], ["Mục không tương thích", ["D01", "D03", "U05", "U08", "D03", "D07", "D08", "D09"]], ["Tài khoản trên máy gửi", ["D03", "U07", "D07", "D08", "D09", "A01", "A02", "U09", "T01"]]];const cards={"H01": ["Bắt đầu", "Cả hai", "logo", "Chuyển dữ liệu", "Kiểm tra quyền theo vai trò trước khi ghép.", "Gửi>U01", "Nhận>U02", "Trợ giúp>F01"], "H02": ["Bắt đầu", "Gửi", "qr", "Gửi", "Để máy nhận quét mã này.", "Đã quét>K03", "Dùng cáp USB>K10", "Mã hết hạn>K04"], "H03": ["Bắt đầu", "Nhận", "video", "Quét mã QR", "Đặt mã trên máy gửi vào khung.", "Quét thành công>K03", "Mã không hợp lệ>K05", "Dùng cáp USB>K10"], "H04": ["Bắt đầu", "Nhận", "phone", "Mở bằng MoveLook", "Cài ứng dụng rồi quét lại nếu phiên đã hết hạn.", "Đã cài ứng dụng>P01", "Không mở được cửa hàng>H05"], "H05": ["Bắt đầu", "Nhận", "wifi", "Chưa thể cài ứng dụng", "Kiểm tra mạng để tải MoveLook từ cửa hàng chính thức.", "Thử lại>H04", "Đóng>H01"], "H06": ["Bắt đầu", "Cả hai", "pause", "Tiếp tục phiên trước?", "Đã kiểm tra 5,2 GB. Mở MoveLook trên máy còn lại.", "Kết nối lại>T06", "Bỏ phiên>T09", "Hết hạn>B08"], "H07": ["Bắt đầu", "Cả hai", "phone", "Hai máy cùng chọn gửi", "Đổi một máy sang Nhận để quét mã.", "Chuyển sang Nhận>P01", "Giữ vai trò gửi>H02"], "H08": ["Bắt đầu", "Cả hai", "phone", "Phiên bản chưa tương thích", "Cập nhật MoveLook trên máy có phiên bản cũ hơn.", "Đã cập nhật>H01", "Kết thúc>H01"], "P01": ["Quyền truy cập", "Nhận", "video", "Quét mã bằng camera", "Camera chỉ dùng để đọc mã ghép máy.", "Tiếp tục>P02", "Dùng cáp USB>K10"], "P02": ["Quyền truy cập", "Nhận · Hệ thống", "video", "Camera", "Hệ điều hành hỏi quyền dùng camera. Không lưu hình ảnh.", "Cho phép>H03", "Từ chối>P03", "Không hỏi lại>P04"], "P03": ["Quyền truy cập", "Nhận", "video", "Không thể quét mã", "Cần camera để quét mã QR.", "Thử lại>P02", "Mở Cài đặt>P04", "Dùng cáp USB>K10"], "P04": ["Quyền truy cập", "Nhận", "video", "Bật camera trong Cài đặt", "Mở quyền của MoveLook rồi bật Camera.", "Đã bật, quét mã>H03", "Vẫn tắt>P03"], "P05": ["Quyền truy cập", "iOS · Hệ thống", "wifi", "Mạng cục bộ", "Tìm máy đã ghép trên cùng mạng để gửi trực tiếp.", "Cho phép>K07", "Từ chối>P06"], "P06": ["Quyền truy cập", "iOS", "wifi", "Không thấy máy còn lại", "Bật Mạng cục bộ cho MoveLook trong Cài đặt.", "Đã bật>K07", "Đổi cách kết nối>K10"], "P07": ["Quyền truy cập", "Android · Hệ thống", "wifi", "Thiết bị ở gần", "Cấp quyền cho kết nối trực tiếp khi thiết bị yêu cầu.", "Cho phép>K07", "Từ chối>K08"], "P08": ["Quyền truy cập", "Android · Hệ thống", "wifi", "Vị trí khi dùng ứng dụng", "Thiết bị này cần quyền vị trí để tìm máy qua Wi-Fi Direct.", "Cho phép>K07", "Dùng mạng chung>K08"], "P09": ["Quyền truy cập", "Gửi", "file", "Chuẩn bị gửi", "Hệ thống sẽ hỏi quyền cần thiết.", "Tiếp theo>P10", "Hủy>H01"], "P10": ["Quyền truy cập", "Gửi · Hệ thống", "photo", "Quyền thư viện", "Cần quyền đọc thư viện để rà soát ảnh và video được phép.", "Cho phép>P19", "Giới hạn>P11", "Từ chối>U03"], "P11": ["Quyền truy cập", "Gửi", "photo", "Thư viện bị giới hạn", "Chỉ đọc được một phần. Mở quyền thư viện trước khi tiếp tục.", "Thử lại>P10", "Mở Cài đặt>U04"], "P12": ["Quyền truy cập", "Gửi · Hệ thống", "file", "Tệp và thư mục", "Chỉ chọn tệp hoặc thư mục hệ thống cho phép.", "Đã chọn>P19", "Hủy>P09", "Mất quyền>P17"], "P13": ["Quyền truy cập", "Gửi", "user", "Quyền đọc dữ liệu", "Kiểm tra quyền còn thiếu.", "Danh bạ>P14", "Lịch>P15", "Kiểm tra lại>U01"], "P14": ["Quyền truy cập", "Gửi · Hệ thống", "user", "Cho phép đọc danh bạ?", "Tên và số điện thoại chỉ được chia sẻ với máy đã ghép.", "Cho phép>P19", "Chỉ một số liên hệ>P16", "Từ chối>P18"], "P15": ["Quyền truy cập", "Gửi · Hệ thống", "file", "Cho phép đọc lịch?", "Chỉ đọc sự kiện thuộc lịch bạn chọn.", "Cho phép>P19", "Từ chối>P18"], "P16": ["Quyền truy cập", "Gửi", "user", "Chỉ một số liên hệ", "Chưa đủ quyền để đọc toàn bộ liên hệ có thể chia sẻ.", "Thử lại>P14", "Cài đặt>U04"], "P17": ["Quyền truy cập", "Cả hai", "file", "Quyền truy cập đã thay đổi", "Tạm dừng nhóm bị ảnh hưởng. Kiểm tra lại trước khi tiếp tục.", "Chọn lại>P09", "Loại nhóm này>D08"], "P18": ["Quyền truy cập", "Gửi", "file", "Chưa thể đọc ảnh", "Cho phép MoveLook đọc ảnh để chuyển sang máy nhận.", "Thử lại>P10", "Mở Cài đặt>U04"], "P19": ["Quyền truy cập", "Gửi", "check", "Đã có quyền", "Tự động chuyển sang mã QR.", "Tiếp theo>H02"], "P20": ["Quyền truy cập", "Nhận · Hệ thống", "photo", "Thêm vào thư viện ảnh", "Chỉ cần quyền thêm nếu hệ thống hỗ trợ.", "Cho phép>U02", "Từ chối>U03"], "P21": ["Quyền truy cập", "Nhận · Hệ thống", "user", "Lưu liên hệ", "Cần quyền ghi để thêm liên hệ đã chọn.", "Cho phép>U02", "Từ chối>U03"], "P22": ["Quyền truy cập", "Nhận", "file", "Không thể lưu vào Ảnh", "Bạn có thể lưu bản gốc dưới dạng tệp.", "Cho phép>U02", "Từ chối>U03"], "P23": ["Quyền truy cập", "Nhận · Hệ thống", "file", "Chọn thư mục đích", "Vị trí ban đầu không thể ghi. Chọn nơi lưu cho nhóm bị ảnh hưởng.", "Cho phép>U02", "Từ chối>U03"], "P24": ["Quyền truy cập", "Nhận · Hệ thống", "file", "Thêm sự kiện vào lịch", "Dùng quyền chỉ ghi nếu không cần đối chiếu lịch.", "Cho phép>U02", "Từ chối>U03"], "P25": ["Quyền truy cập", "Cả hai", "phone", "Nhận thông báo?", "Có thể theo dõi trong app nếu không bật thông báo.", "Bật thông báo>P26", "Để sau>P27"], "P26": ["Quyền truy cập", "Cả hai · Hệ thống", "phone", "Thông báo", "Cho phép theo dõi phiên và các sự cố.", "Cho phép>U02", "Từ chối>P27"], "P27": ["Quyền truy cập", "Cả hai", "phone", "Thông báo đang tắt", "Bạn vẫn có thể theo dõi trong app.", "Thử lại>P26", "Để sau>U02"], "P28": ["Quyền truy cập", "Cả hai", "phone", "Thiết bị bị quản lý", "Quản trị viên đã chặn quyền này.", "Xem mục bị chặn>D08"], "P29": ["Quyền truy cập", "Gửi · Hệ thống", "music", "Nhạc và ghi âm", "Chọn tệp âm thanh có sẵn. Không cần quyền micro để đọc bản ghi.", "Chọn tệp>P12", "Bỏ qua>P09"], "K03": ["Kết nối", "Cả hai", "loop", "Đang kết nối", "Galaxy S24 · iPhone 15", "Cùng mạng>K07", "iOS cần quyền>P05", "Android cần quyền>P07"], "K04": ["Kết nối", "Gửi", "qr", "Mã đã hết hạn", "Mã trước không còn dùng được.", "Tạo mã mới>H02", "Đóng>H01"], "K05": ["Kết nối", "Nhận", "video", "Mã không hợp lệ", "Quét mã MoveLook đang hiển thị trên máy gửi.", "Quét lại>H03", "Trợ giúp>F01"], "K06": ["Kết nối", "Cả hai", "phone", "Đúng hai máy này?", "Chỉ tiếp tục khi cả hai màn hình cùng hiển thị 428 163.", "Trùng khớp>K07", "Không khớp>K15"], "K07": ["Kết nối", "Cả hai", "check", "Đã kết nối", "Máy nhận tự rà soát. Máy gửi chỉ chờ.", "Máy nhận>S01", "Máy gửi>S02"], "K08": ["Kết nối", "Cả hai", "wifi", "Dùng cùng một mạng", "Kết nối hai máy với cùng mạng Wi-Fi rồi thử lại.", "Tìm lại>K03", "Không thấy máy>K09", "Dùng cáp>K10"], "K09": ["Kết nối", "Cả hai", "wifi", "Không tìm thấy máy", "Mạng khách có thể chặn liên lạc giữa hai thiết bị.", "Đổi mạng>K08", "Quét lại>H03"], "K10": ["Kết nối", "Cả hai", "usb", "Nối cáp dữ liệu", "Mở khóa hai điện thoại. Cắm cáp vào cả hai máy.", "Phát hiện thiết bị>K11", "Chỉ sạc>K12", "Dùng mã QR>H01"], "K11": ["Kết nối", "Android · Hệ thống", "usb", "Cho phép kết nối USB?", "Kiểm tra tên thiết bị trước khi đồng ý.", "Có kênh hỗ trợ>K06", "Từ chối>K10", "Không hỗ trợ>K13"], "K12": ["Kết nối", "Cả hai", "usb", "Cáp chỉ đang sạc", "Thử cáp có truyền dữ liệu và kiểm tra lại đầu nối.", "Thử lại>K10", "Dùng mã QR>H01"], "K13": ["Kết nối", "Cả hai", "usb", "Chưa hỗ trợ cáp trên hai máy này", "Chuyển sang kết nối không dây.", "Dùng mã QR>H01", "Trợ giúp>F01"], "K14": ["Kết nối", "Gửi", "phone", "Đang có một máy nhận", "Ngắt phiên hiện tại trước khi ghép máy khác.", "Giữ phiên>S02", "Ngắt phiên>T09"], "K15": ["Kết nối", "Cả hai", "pause", "Đã ngắt để bảo vệ dữ liệu", "Tạo mã mới và chỉ cho người nhận quét.", "Ghép lại>H01"], "S01": ["Rà soát", "Nhận", "38", "Đang tìm dữ liệu", "Ảnh · 914 / 1.480", "Đã rà xong>D01", "Tạm dừng>S03", "Mất quyền>P17"], "S02": ["Rà soát", "Gửi", "loop", "Đã kết nối với iPhone 15", "Chọn dữ liệu trên máy nhận.", "Tạm dừng>S03", "Hủy>T09"], "S03": ["Rà soát", "Cả hai", "pause", "Đã dừng rà soát", "Các mục đã kiểm tra được giữ trong phiên này.", "Tiếp tục>S01", "Hủy>T09"], "S04": ["Rà soát", "Nhận", "loop", "Đang đếm tệp", "Đã tìm thấy 316 mục. Đang kiểm tra thư mục tiếp theo.", "Đã có tổng>S01", "Không có dữ liệu>S06", "Dừng>S03"], "S05": ["Rà soát", "Gửi", "photo", "12 ảnh chưa tải về", "Cần Internet để lấy bản gốc từ thư viện đám mây.", "Tải qua Wi-Fi>P11", "Bỏ qua>D08"], "S06": ["Rà soát", "Nhận", "file", "Chưa có mục nào", "Kiểm tra phạm vi đã chọn trên máy gửi.", "Chọn lại trên máy gửi>P09", "Kết thúc>H01"], "S07": ["Rà soát", "Nhận", "file", "3 tệp không đọc được", "Các tệp này có thể đã đổi tên hoặc bị xóa.", "Rà soát lại>S04", "Xem phần còn lại>D08"], "D01": ["Chọn và xác nhận", "Nhận", "logo", "Chọn dữ liệu", "2.367 mục · 12,66 GB · khoảng 7 phút", "Chuyển hết>D07", "Cơ bản>D02", "Tùy chọn>D03"], "D02": ["Chọn và xác nhận", "Nhận", "check", "Cơ bản", "Ảnh, danh bạ và tài liệu đã được cấp quyền.", "Tiếp tục>D07", "Chỉnh lựa chọn>D03"], "D03": ["Chọn và xác nhận", "Nhận", "file", "Tùy chọn", "Chọn nhóm để xem từng mục.", "Ảnh>L01", "Video>L05", "Danh bạ>L07", "Tài liệu>L09", "Ứng dụng>L15", "Nhạc>L12", "Lịch>L13", "Ghi chú>L14", "Hình nền>L18", "Xong>D07", "Giới hạn>U05", "Tài khoản>U07"], "D04": ["Chọn và xác nhận", "Nhận", "photo", "Ảnh và video", "24 mục đã chọn · 3 album", "Giữ lựa chọn>D03", "Bỏ chọn hết>D06", "Không có kết quả>D15"], "D05": ["Chọn và xác nhận", "Nhận", "phone", "Ứng dụng đã đối chiếu", "4 gợi ý cài lại từ danh sách đã chia sẻ. Dữ liệu riêng không đi kèm.", "Xem giới hạn>D08", "Bỏ nhóm này>D03"], "D06": ["Chọn và xác nhận", "Nhận", "file", "Chưa chọn mục nào", "Chọn một nhóm hoặc quay về gói Cơ bản.", "Chọn lại>D03", "Cơ bản>D02"], "D07": ["Chọn và xác nhận", "Nhận", "file", "Kiểm tra trước khi nhận", "2.367 mục · 12,66 GB · 22 mục không tương thích", "Xem giới hạn>D08", "Thiếu dung lượng>D10", "Có bản trùng>D12", "Trùng tên>D13", "Nguồn thay đổi>D16"], "D08": ["Chọn và xác nhận", "Nhận", "phone", "Không thể chuyển", "Nhấn ! để xem lý do. Các mục này không tính vào tổng.", "Đã hiểu>D09", "Chọn lại>D03"], "D09": ["Chọn và xác nhận", "Nhận", "check", "Sẵn sàng nhận", "Chỉ chuyển các mục đã chọn và được phép. Bản gốc được giữ nguyên.", "Có tài khoản>A01", "Không có tài khoản>T01", "Chọn lại>D03"], "D10": ["Chọn và xác nhận", "Nhận", "file", "Thiếu 1,4 GB", "Cần thêm dung lượng cho tệp và vùng lưu tạm.", "Xem gợi ý>D11", "Kiểm tra lại>D07", "Tùy chọn>D03"], "D11": ["Chọn và xác nhận", "Nhận", "video", "Bỏ 3 video lớn?", "Giảm 1,8 GB trong lần chuyển này. Không xóa bản gốc.", "Áp dụng>D07", "Giữ lựa chọn>D10"], "D12": ["Chọn và xác nhận", "Nhận", "photo", "36 bản trùng khớp", "Nội dung đã có trong đích được phép đọc.", "Bỏ qua bản trùng>D07", "Giữ cả hai>D07"], "D13": ["Chọn và xác nhận", "Nhận", "file", "Tệp trùng tên", "Nội dung khác nhau. Đổi tên bản nhận để giữ cả hai.", "Tự đổi tên>D07", "Bỏ qua>D08"], "D14": ["Chọn và xác nhận", "Nhận", "phone", "Khác hệ điều hành", "Có thể chuyển ảnh nền dưới dạng ảnh. Vị trí biểu tượng và widget không được sao chép.", "Quay lại>D08"], "D15": ["Chọn và xác nhận", "Nhận", "file", "Không tìm thấy mục phù hợp", "Thử tên ngắn hơn hoặc bỏ bộ lọc.", "Xóa bộ lọc>D04"], "D16": ["Chọn và xác nhận", "Nhận", "file", "Danh sách đã thay đổi", "Có 2 mục không còn khả dụng. Hãy kiểm tra lại trước khi nhận.", "Xem lại>D07", "Rà soát lại>S04"], "A01": ["Xác minh", "Nhận", "loop", "Chờ máy gửi xác nhận", "Chưa bắt đầu truyền dữ liệu.", "Xem máy gửi>A02", "Hết thời gian>A04", "Hủy>T09"], "A02": ["Xác minh", "Gửi", "user", "Xác nhận yêu cầu", "Xác nhận với MoveLook trước khi chuyển. Đăng nhập thật do nhà cung cấp xử lý.", "Xác nhận>T01", "Còn tài khoản>U09", "Từ chối>A03"], "A03": ["Xác minh", "Nhận", "user", "Chưa được xác nhận", "Không chuyển dữ liệu cần xác minh.", "Thử lại>A01", "Bỏ phần này>D08"], "A04": ["Xác minh", "Nhận", "pause", "Yêu cầu đã hết hạn", "Máy gửi chưa phản hồi. Yêu cầu cũ đã đóng.", "Gửi lại>A01", "Quay lại>D03"], "A05": ["Xác minh", "Nhận", "user", "Đăng nhập trên máy này", "Việc đăng nhập được thực hiện trong ứng dụng hoặc cài đặt của nhà cung cấp.", "Đã hiểu>R06", "Để sau>R05"], "T01": ["Truyền và phục hồi", "Nhận", "41", "Đang nhận", "Video · 8 / 42 · 5,2 / 12,66 GB", "Đã nhận đủ>T11", "Tạm dừng>T03", "Mất kết nối>T05"], "T02": ["Truyền và phục hồi", "Gửi", "41", "Đang gửi", "Video · 8 / 42 · 5,2 / 12,66 GB", "Tạm dừng>T03", "Hủy chuyển>T09", "Đã kiểm tra>R01"], "T03": ["Truyền và phục hồi", "Cả hai", "pause", "Đã tạm dừng", "Giữ mốc đã xác minh trên cả hai máy.", "Tiếp tục>T01", "Hủy chuyển>T09", "Mất kết nối>T05"], "T04": ["Truyền và phục hồi", "Cả hai", "usb", "Cáp đã rút", "Đã giữ phần nhận được kiểm tra thành công.", "Cắm lại>T06", "Đổi sang Wi-Fi>T07", "Hủy>T09"], "T05": ["Truyền và phục hồi", "Cả hai", "wifi", "Mất kết nối", "Giữ hai máy ở gần. Đã lưu tiến độ.", "Kết nối lại>T06", "Đổi đường truyền>T07", "Hủy>T09"], "T06": ["Truyền và phục hồi", "Cả hai", "loop", "Đang nối lại", "Đối chiếu máy và dữ liệu đã nhận.", "Đúng phiên>T01", "Trước đó đã dừng>T03", "Sai phiên>K15"], "T07": ["Truyền và phục hồi", "Cả hai", "wifi", "Đổi đường truyền?", "Tiếp tục với cùng máy sau khi kiểm tra lại kết nối.", "Đổi kết nối>T06", "Giữ kết nối cũ>T05"], "T08": ["Truyền và phục hồi", "Nhận", "file", "Hết dung lượng khi nhận", "Giải phóng dung lượng rồi kiểm tra lại. Phần đã nhận vẫn được giữ.", "Kiểm tra lại>T06", "Hủy>T09"], "T09": ["Truyền và phục hồi", "Cả hai", "pause", "Hủy phiên này?", "Dừng trên cả hai máy. Bản gốc và các mục đã lưu vẫn còn.", "Tiếp tục phiên>BACK", "Hủy phiên>T10"], "T10": ["Truyền và phục hồi", "Cả hai", "check", "Đã hủy", "Phiên đã đóng. Tệp tạm của phiên đã được dọn.", "Xong>H01"], "T11": ["Truyền và phục hồi", "Nhận", "loop", "Đang kiểm tra dữ liệu", "2.340 / 2.367 mục đã xác minh. Chưa ngắt kết nối.", "Đã kiểm tra>R02", "Sai nội dung>T12", "Tạm dừng>T14"], "T12": ["Truyền và phục hồi", "Nhận", "file", "2 tệp cần gửi lại", "Nội dung nhận được chưa khớp bản gốc.", "Chỉ gửi lại 2 tệp>T11", "Cần máy gửi>G08"], "T13": ["Truyền và phục hồi", "Cả hai", "pause", "Thiết bị quá nóng", "Đã giảm tốc độ. Để máy nguội rồi tiếp tục.", "Đã ổn định>T01", "Tạm dừng>T03"], "T14": ["Truyền và phục hồi", "Cả hai", "pause", "Đã dừng kiểm tra", "Giữ hai máy kết nối để hoàn tất đối chiếu.", "Tiếp tục>T11", "Hủy>T09"], "T15": ["Truyền và phục hồi", "Cả hai", "phone", "Pin còn 8%", "Nên cắm sạc trước khi tiếp tục.", "Đã cắm sạc>T01", "Tạm dừng>T03"], "T16": ["Truyền và phục hồi", "Cả hai", "phone", "Mở lại MoveLook", "Hệ thống đã tạm ngưng phiên khi ứng dụng chạy nền.", "Kiểm tra phiên>T06", "Hủy>T09"], "T17": ["Truyền và phục hồi", "Cả hai", "loop", "Đang đo tốc độ", "Đã nhận 268 MB. Thời gian còn lại sẽ hiện khi tốc độ ổn định.", "Đã đủ mẫu>T01", "Tạm dừng>T03"], "R01": ["Sắp xếp và kết quả", "Gửi", "check", "Đã gửi xong", "Máy nhận đã xác minh dữ liệu. Bạn có thể ngắt kết nối.", "Xong>H01"], "R02": ["Sắp xếp và kết quả", "Nhận", "76", "Đang sắp xếp", "Đã lưu 1.799 / 2.367 mục · Danh bạ", "Hoàn tất>R05", "Có mục lỗi>R04", "Chạy nền>N06"], "R03": ["Sắp xếp và kết quả", "Nhận", "phone", "Cài ứng dụng", "Mở cửa hàng để cài bản tương thích. MoveLook chỉ tính khi có kết quả cài.", "Mở cửa hàng>R09", "Xem kết quả>R05"], "R04": ["Sắp xếp và kết quả", "Nhận", "file", "Còn 2 mục chưa lưu", "2.365 mục đã lưu. Kiểm tra lý do trước khi kết thúc.", "Thử lại>R07", "Xem lỗi>G07", "Kết thúc>R10"], "R05": ["Sắp xếp và kết quả", "Nhận", "logo", "Đã nhận dữ liệu", "Xem dữ liệu đã lưu và những việc cần làm.", "Việc cần làm>R11", "Chi tiết>R06", "Đóng>H01"], "R06": ["Sắp xếp và kết quả", "Nhận", "check", "Chi tiết phiên", "Ảnh và video 1.522 · Liên hệ 800 · Tài liệu 45", "Bản trùng>G05", "Bỏ qua>G06", "Xuất báo cáo>G09", "Tổng kết>R05"], "R07": ["Sắp xếp và kết quả", "Nhận", "loop", "Đang lưu lại", "Chỉ xử lý 2 mục còn thiếu từ bộ nhớ tạm.", "Đã lưu>R05", "Cần máy gửi>T06", "Vẫn lỗi>R08"], "R08": ["Sắp xếp và kết quả", "Nhận", "file", "Không thể ghi 2 tệp", "Quyền ghi thư mục đã hết hạn.", "Đã cấp lại quyền>R07", "Đóng>R04"], "R09": ["Sắp xếp và kết quả", "Nhận · Hệ thống", "phone", "Cửa hàng ứng dụng", "Kiểm tra nhà phát hành rồi cài ứng dụng từ cửa hàng chính thức.", "Quay về MoveLook>R03"], "R10": ["Sắp xếp và kết quả", "Nhận", "pause", "Kết thúc khi còn thiếu 2 mục?", "Để lấy lại các mục chưa lưu sau khi dọn tệp tạm, bạn cần máy gửi.", "Thử lại>R07", "Kết thúc>R12"], "R11": ["Sắp xếp và kết quả", "Nhận", "user", "Việc cần làm", "Một số thao tác chỉ bạn mới thực hiện được trên máy nhận.", "Đăng nhập>A05", "Đặt hình nền>L18", "Xếp biểu tượng>U08", "Quay lại>R05"], "R12": ["Sắp xếp và kết quả", "Nhận", "check", "Đã kết thúc một phần", "2.365 mục đã lưu · 2 mục chưa chuyển.", "Xong>H01"], "N01": ["Thông báo", "Android · Thông báo", "41", "Đang nhận · 41%", "Còn khoảng 4 phút", "Mở>T01", "Tạm dừng>T03"], "N02": ["Thông báo", "Cả hai · Thông báo", "pause", "Đã tạm dừng", "Mở MoveLook để tiếp tục.", "Mở>T03"], "N03": ["Thông báo", "Cả hai · Thông báo", "wifi", "Mất kết nối", "Đã giữ tiến độ. Mở ứng dụng để kết nối lại.", "Mở>T05"], "N04": ["Thông báo", "Nhận · Thông báo", "file", "Cần thêm dung lượng", "Phiên nhận đã tạm dừng.", "Kiểm tra>T08"], "N05": ["Thông báo", "Gửi · Thông báo", "check", "Đã gửi xong", "Bạn có thể ngắt kết nối.", "Mở>R01"], "N06": ["Thông báo", "Nhận · Thông báo", "76", "Đang sắp xếp · 76%", "Đang lưu dữ liệu trên thiết bị này.", "Mở>R02"], "N07": ["Thông báo", "Nhận · Thông báo", "check", "Đã nhận dữ liệu", "Mở MoveLook để xem kết quả.", "Xem kết quả>R05"], "N08": ["Thông báo", "Nhận · Thông báo", "file", "Cần kiểm tra", "Một số mục chưa được lưu.", "Xem chi tiết>R04"], "N09": ["Thông báo", "Khóa màn hình · Thông báo", "phone", "MoveLook đang hoạt động", "Mở khóa để xem chi tiết.", "Đã mở khóa>T01"], "N10": ["Thông báo", "Cả hai · Thông báo", "pause", "Phiên đã đóng", "Thông báo này không còn hiệu lực.", "Về trang chính>H01"], "N11": ["Thông báo", "iOS · Thông báo", "phone", "Mở MoveLook để tiếp tục", "Phiên cần được kiểm tra lại.", "Mở>T16"], "N12": ["Thông báo", "Gửi · Thông báo", "user", "Cần bạn xác nhận", "Mở MoveLook để kiểm tra yêu cầu.", "Mở>A02"], "F01": ["Trợ giúp và riêng tư", "Cả hai", "phone", "Trợ giúp", "Chọn vấn đề bạn đang gặp.", "Máy gửi khó chạm>F02", "Chẩn đoán>X09", "Phản hồi>X10", "Cài đặt>F03"], "F02": ["Trợ giúp và riêng tư", "Gửi", "phone", "Máy gửi khó thao tác", "Mở Gửi và cấp quyền cần thiết. Sau đó chọn dữ liệu trên máy nhận. Nếu không mở khóa được, dùng bản sao lưu chính thức.", "Bắt đầu>U01", "Quay lại>F01"], "F03": ["Trợ giúp và riêng tư", "Cả hai", "phone", "Cài đặt", "Quyền và thông báo do hệ điều hành quản lý.", "Thông báo>X04", "Hiển thị>X01", "Quyền riêng tư>F05", "Lịch sử>F06", "Về MoveLook>X07"], "F04": ["Trợ giúp và riêng tư", "Cả hai · Hệ thống", "phone", "Thông báo MoveLook", "Kiểm tra quyền thông báo, âm thanh và hiển thị khi khóa màn hình.", "Quay lại>F03"], "F05": ["Trợ giúp và riêng tư", "Cả hai", "file", "Dữ liệu của bạn", "Bản gốc được giữ nguyên. Mã ghép chỉ dùng cho một phiên. Bạn có thể thu hồi quyền trong Cài đặt.", "Quản lý quyền>F10", "Bộ nhớ tạm>X05", "Lưu báo cáo>X06", "Quay lại>F03"], "F06": ["Trợ giúp và riêng tư", "Cả hai", "file", "Phiên gần đây", "Hôm nay · 12,66 GB · Đã nhận dữ liệu", "Xem báo cáo>R06", "Xóa lịch sử>F07", "Quay lại>F03"], "F07": ["Trợ giúp và riêng tư", "Cả hai", "pause", "Xóa lịch sử trên máy này?", "Chỉ xóa báo cáo. Tệp đã nhận vẫn còn.", "Giữ lại>F06", "Xóa lịch sử>F09"], "F08": ["Trợ giúp và riêng tư", "Cả hai", "file", "Dọn 84 MB tệp tạm?", "Chỉ dọn phần dư của các phiên đã đóng.", "Dọn tệp tạm>F11", "Quay lại>F05"], "F09": ["Trợ giúp và riêng tư", "Cả hai", "file", "Chưa có lịch sử", "Báo cáo mới sẽ xuất hiện tại đây.", "Về trang chính>H01"], "F10": ["Trợ giúp và riêng tư", "Cả hai · Hệ thống", "phone", "Quyền của MoveLook", "Kiểm tra từng quyền trong Cài đặt hệ thống.", "Quay lại>F05"], "F11": ["Trợ giúp và riêng tư", "Cả hai", "check", "Đã dọn 84 MB", "Các phiên đang chuyển được giữ nguyên.", "Xong>F05"], "L01": ["Chọn theo nội dung", "Nhận", "photo", "Album ảnh", "Chọn từng album hoặc mở để xem ảnh.", "Camera>L02", "Ảnh chụp màn hình>L03", "Đã chọn>D03"], "L02": ["Chọn theo nội dung", "Nhận", "photo", "Camera", "Chọn ảnh cần chuyển.", "Xem ảnh>L04", "Album khác>L01", "Xong>D03"], "L03": ["Chọn theo nội dung", "Nhận", "photo", "Ảnh chụp màn hình", "Kiểm tra nội dung riêng tư trước khi chia sẻ.", "Xem ảnh>L04", "Quay lại>L01"], "L04": ["Chọn theo nội dung", "Nhận", "photo", "Thông tin ảnh", "IMG_0205.HEIC · 3,8 MB · Ảnh gốc", "Giữ lựa chọn>L02", "Ảnh chưa tải về>S05"], "L05": ["Chọn theo nội dung", "Nhận", "video", "Video", "Chọn video theo kích thước.", "Chi tiết video>L06", "Bộ lọc>L17", "Xong>D03"], "L06": ["Chọn theo nội dung", "Nhận", "video", "Thông tin video", "VID_0072.MOV · 842 MB · 04:12", "Quay lại>L05", "Định dạng không hỗ trợ>L19"], "L07": ["Chọn theo nội dung", "Nhận", "user", "Danh bạ", "Chọn liên hệ cần thêm vào máy nhận.", "Kiểm tra liên hệ trùng>L08", "Xong>D03"], "L08": ["Chọn theo nội dung", "Nhận", "user", "Liên hệ có thể trùng", "Cùng tên nhưng khác số. Không tự gộp hai liên hệ.", "Giữ cả hai>L07", "Bỏ bản nhận>L07"], "L09": ["Chọn theo nội dung", "Nhận", "file", "Tài liệu", "Thư mục tương đối được giữ khi có quyền ghi.", "Mở thư mục>L10", "Tìm tệp>L16", "Xong>D03"], "L10": ["Chọn theo nội dung", "Nhận", "file", "Documents", "Các tệp trong thư mục đã chia sẻ.", "Chi tiết tệp>L11", "Quay lại>L09"], "L11": ["Chọn theo nội dung", "Nhận", "file", "Thông tin tệp", "Lịch trình.pdf · 2,4 MB · Documents", "Trở về thư mục>L10", "Tên đã tồn tại>D13"], "L12": ["Chọn theo nội dung", "Nhận", "music", "Nhạc và bản ghi", "Chỉ tệp âm thanh được phép xuất.", "Quản lý quyền>P29", "Xong>D03"], "L13": ["Chọn theo nội dung", "Nhận", "file", "Lịch", "Giữ múi giờ và quy tắc lặp khi định dạng hỗ trợ.", "Quyền ghi lịch>P24", "Xong>D03"], "L14": ["Chọn theo nội dung", "Nhận", "file", "Ghi chú đã xuất", "Chọn tệp đã xuất từ ứng dụng ghi chú.", "Chọn nguồn>P12", "Xong>D03"], "L15": ["Chọn theo nội dung", "Nhận", "phone", "Chọn ứng dụng", "Gợi ý cài lại, không gồm tài khoản và dữ liệu riêng.", "Chi tiết tương thích>L20", "Xong>D03"], "L16": ["Chọn theo nội dung", "Nhận", "file", "Tìm trong dữ liệu", "Tìm theo tên trong danh sách đã được phép chia sẻ.", "Bộ lọc>L17", "Quay lại>D03"], "L17": ["Chọn theo nội dung", "Nhận", "file", "Lọc và sắp xếp", "Chọn tiêu chí cho danh sách hiện tại.", "Áp dụng>L16", "Bỏ bộ lọc>L16"], "L18": ["Chọn theo nội dung", "Nhận", "photo", "Hình nền", "Lưu ảnh gốc nếu có. Cài đặt hình nền cần thao tác trên máy nhận.", "Giữ ảnh>D03", "Xem giới hạn>D14"], "L19": ["Chọn theo nội dung", "Nhận", "video", "Không phát được bản gốc", "Có thể lưu tệp gốc mà không chuyển đổi.", "Giữ bản gốc>D07", "Bỏ qua>D08"], "L20": ["Chọn theo nội dung", "Nhận", "phone", "Đối chiếu ứng dụng", "Kiểm tra nhà phát hành trước khi mở cửa hàng.", "Quay lại>L15", "Bỏ ứng dụng này>D03"], "B01": ["Thiết bị và kết nối nâng cao", "Nhận", "phone", "Máy gửi dùng hệ nào?", "Chọn khi không nhận diện được tự động.", "Android>B02", "iPhone>B03", "Quay lại>H01"], "B02": ["Thiết bị và kết nối nâng cao", "Nhận", "wifi", "Từ Android", "Mở MoveLook trên máy gửi và chọn Gửi.", "Quét mã>U02", "Thử cáp>K10", "Chưa có app>H04"], "B03": ["Thiết bị và kết nối nâng cao", "Nhận", "wifi", "Từ iPhone", "Mở MoveLook trên iPhone và chọn Gửi.", "Quét mã>U02", "Chưa có app>H04", "Dữ liệu iCloud>B04"], "B04": ["Thiết bị và kết nối nâng cao", "Gửi", "photo", "Ảnh đang ở iCloud", "Chọn ảnh trong thư viện. Hệ thống tải bản gốc khi có mạng.", "Chọn ảnh>P10", "Chưa có mạng>B05"], "B05": ["Thiết bị và kết nối nâng cao", "Gửi", "wifi", "Đang chờ mạng", "Các bản gốc chưa tải sẽ không được tính là đã gửi.", "Thử lại>B04", "Chỉ dùng tệp có sẵn>P19"], "B06": ["Thiết bị và kết nối nâng cao", "Cả hai", "wifi", "Đang chọn đường truyền", "Đối chiếu khả năng kết nối trên cả hai máy.", "Có mạng chung>K07", "Android trực tiếp>P07", "Không có tuyến>K08"], "B07": ["Thiết bị và kết nối nâng cao", "Cả hai", "phone", "Cần mở khóa thiết bị", "Mở khóa bằng phương thức của hệ điều hành.", "Đã mở khóa>T06", "Cần hỗ trợ>F02"], "B08": ["Thiết bị và kết nối nâng cao", "Cả hai", "pause", "Phiên khôi phục đã hết hạn", "Cần ghép lại để tiếp tục với cùng thiết bị.", "Ghép lại>H01", "Dọn bản tạm>F08"], "B09": ["Thiết bị và kết nối nâng cao", "Nhận", "phone", "Liên kết không còn hiệu lực", "Yêu cầu máy gửi mở mã mới.", "Quét lại>H03", "Trợ giúp>F01"], "B10": ["Thiết bị và kết nối nâng cao", "Cả hai", "usb", "Đổi sang cáp?", "Chỉ đổi sau khi xác minh đúng máy đang chuyển.", "Xác minh lại>T06", "Giữ kết nối>T01"], "G01": ["Đối soát sau chuyển", "Nhận", "photo", "Ảnh đã lưu", "Kiểm tra tên và số lượng ảnh đã nhập.", "Xem thông tin>L04", "Báo cáo>R05"], "G02": ["Đối soát sau chuyển", "Nhận", "video", "Video đã lưu", "Đối chiếu video theo kích thước.", "Xem thông tin>L06", "Báo cáo>R05"], "G03": ["Đối soát sau chuyển", "Nhận", "user", "Liên hệ đã thêm", "Kiểm tra các liên hệ đã được ghi.", "Báo cáo>R05"], "G04": ["Đối soát sau chuyển", "Nhận", "file", "Tệp đã lưu", "Các tệp đã được ghi thành công.", "Chi tiết tệp>L11", "Báo cáo>R05"], "G05": ["Đối soát sau chuyển", "Nhận", "file", "Đã giữ bản có sẵn", "Các bản có nội dung giống nhau được bỏ qua theo lựa chọn.", "Báo cáo>R06"], "G06": ["Đối soát sau chuyển", "Nhận", "file", "Mục bị bỏ qua", "Các mục này ở ngoài phạm vi chuyển.", "Xem giới hạn>D14", "Báo cáo>R06"], "G07": ["Đối soát sau chuyển", "Nhận", "file", "Lỗi theo từng mục", "Chỉ thử lại các mục chưa hoàn tất.", "Thử lại>R07", "Cần quyền ghi>R08", "Báo cáo>R04"], "G08": ["Đối soát sau chuyển", "Nhận", "phone", "Cần máy gửi để thử lại", "Dữ liệu tạm không còn trên máy nhận.", "Ghép lại>T06", "Kết thúc>R10"], "G09": ["Đối soát sau chuyển", "Nhận", "file", "Xuất báo cáo", "Chỉ gồm tổng số và trạng thái, không có tên tệp hay tài khoản.", "Lưu bản tóm tắt>G10", "Hủy>R06"], "G10": ["Đối soát sau chuyển", "Nhận", "check", "Đã tạo bản tóm tắt", "Bản xem thử không ghi tệp ra thiết bị.", "Báo cáo>R06", "Xong>H01"], "X01": ["Cá nhân hóa và hỗ trợ", "Cả hai", "phone", "Hiển thị và thao tác", "Tùy chỉnh cách xem tiến độ.", "Chuyển động>X02", "Trợ năng>X03", "Cài đặt>F03"], "X02": ["Cá nhân hóa và hỗ trợ", "Cả hai", "phone", "Chuyển động", "Thiết lập giảm chuyển động của hệ thống luôn được ưu tiên.", "Quay lại>X01"], "X03": ["Cá nhân hóa và hỗ trợ", "Cả hai", "user", "Hỗ trợ thao tác", "Dùng cỡ chữ và trình đọc của hệ thống.", "Máy gửi khó chạm>F02", "Quay lại>X01"], "X04": ["Cá nhân hóa và hỗ trợ", "Cả hai", "phone", "Loại thông báo", "Quyền hệ thống quyết định thông báo có hiển thị hay không.", "Mở Cài đặt>F04", "Quay lại>F03"], "X05": ["Cá nhân hóa và hỗ trợ", "Cả hai", "file", "Dữ liệu tạm", "Không dọn dữ liệu của phiên đang hoạt động.", "Dọn phần còn dư>F08", "Quay lại>F05"], "X06": ["Cá nhân hóa và hỗ trợ", "Cả hai", "file", "Lưu báo cáo trên máy", "Chỉ lưu thông tin tóm tắt. Có thể xóa lịch sử bất cứ lúc nào.", "Xem lịch sử>F06", "Quay lại>F05"], "X07": ["Cá nhân hóa và hỗ trợ", "Cả hai", "phone", "Về MoveLook", "Bản thiết kế V24 · Dữ liệu thử nghiệm.", "Khả năng chuyển>X08", "Trợ giúp>F01"], "X08": ["Cá nhân hóa và hỗ trợ", "Cả hai", "file", "Có thể chuyển gì?", "Bảng minh họa phụ thuộc quyền và hệ điều hành.", "Khác hệ điều hành>D14", "Quay lại>X07"], "X09": ["Cá nhân hóa và hỗ trợ", "Cả hai", "file", "Chẩn đoán kết nối", "Kiểm tra điện thoại, đường truyền và quyền truy cập.", "Xem hướng dẫn>K09", "Quay lại>F01"], "X10": ["Cá nhân hóa và hỗ trợ", "Cả hai", "file", "Gửi phản hồi", "Bản mẫu không gửi báo cáo hoặc thông tin cá nhân ra ngoài.", "Kiểm tra nội dung>X09", "Hủy>F01"], "U01": ["Quyền và giới hạn", "Gửi", "phone", "Chuẩn bị gửi", "Quyền đọc trước khi hiện mã.", "Đã cấp đủ>P19", "Từ chối>U03"], "U02": ["Quyền và giới hạn", "Nhận", "phone", "Chuẩn bị nhận", "Quyền lưu và ghép máy.", "Đã cấp đủ>H03", "Từ chối>U03"], "U03": ["Quyền và giới hạn", "Cả hai", "user", "Thiếu quyền truy cập", "Chỉ hiện Thử lại nếu hệ thống còn cho phép yêu cầu.", "Thử lại>P10", "Mở Cài đặt>U04", "Hủy>H01"], "U04": ["Quyền và giới hạn", "Cả hai · Hệ thống", "phone", "Bật lại trong Cài đặt", "Mở quyền của MoveLook và kiểm tra khi quay về.", "Đã bật>U10", "Vẫn tắt>U03"], "U05": ["Quyền và giới hạn", "Nhận", "file", "Cần lưu ý", "Chạm dấu ! để xem lý do.", "Quay lại>D03"], "U06": ["Quyền và giới hạn", "Nhận", "check", "Có thể chuyển", "Chỉ gồm nhóm có định dạng hoặc cách xuất phù hợp.", "Quay lại>D03"], "U07": ["Quyền và giới hạn", "Nhận", "user", "Tài khoản", "Google · Gmail và Microsoft · Outlook là ví dụ. Máy gửi xác nhận từng yêu cầu.", "Tiếp tục>D07", "Quay lại>D03"], "U08": ["Quyền và giới hạn", "Nhận", "phone", "Màn hình chính", "Không áp dụng bố cục giữa hai hệ điều hành. Có thể giữ ảnh chụp bố cục để tham khảo.", "Đã hiểu>D03"], "U09": ["Quyền và giới hạn", "Gửi", "user", "Xác nhận tiếp theo", "Microsoft · Outlook. Chưa truyền dữ liệu trước khi đủ xác nhận.", "Xác nhận>T01", "Từ chối>A03"], "U10": ["Quyền và giới hạn", "Cả hai", "check", "Kiểm tra quyền", "Ứng dụng tự kiểm tra khi bạn quay lại.", "Đã cấp>H02", "Vẫn bị chặn>U04"]},cuts=["M-4 -63 Q5 -63 12 -55 L53.95 -6.3 Q59.8 0 53.95 6.3 L16 54 Q8 63 -2 63H260V-63Z", "M-4 -63 Q-14 -63 -20 -54 Q-24 -48 -18 -42 L13.04 -4.68 Q17.225 0 13.04 4.68 L-33 63 L-2 63 Q8 63 16 54 L53.95 6.3 Q59.8 0 53.95 -6.3 L12 -55 Q5 -63 -4 -63Z"],shape="M-51 -95H51Q83 -95 83 -63V63Q83 95 51 95H-51Q-83 95 -83 63V-63Q-83 -95 -51 -95Z",qr="<svg viewBox=\"0 0 41 41\" fill=\"#183655\" aria-label=\"QR minh h\u1ecda\"><path d=\"M4 4h1v1h-1ZM5 4h1v1h-1ZM6 4h1v1h-1ZM7 4h1v1h-1ZM8 4h1v1h-1ZM9 4h1v1h-1ZM10 4h1v1h-1ZM13 4h1v1h-1ZM14 4h1v1h-1ZM16 4h1v1h-1ZM17 4h1v1h-1ZM20 4h1v1h-1ZM21 4h1v1h-1ZM22 4h1v1h-1ZM23 4h1v1h-1ZM24 4h1v1h-1ZM25 4h1v1h-1ZM27 4h1v1h-1ZM28 4h1v1h-1ZM30 4h1v1h-1ZM31 4h1v1h-1ZM32 4h1v1h-1ZM33 4h1v1h-1ZM34 4h1v1h-1ZM35 4h1v1h-1ZM36 4h1v1h-1ZM4 5h1v1h-1ZM10 5h1v1h-1ZM13 5h1v1h-1ZM16 5h1v1h-1ZM17 5h1v1h-1ZM18 5h1v1h-1ZM19 5h1v1h-1ZM21 5h1v1h-1ZM25 5h1v1h-1ZM26 5h1v1h-1ZM30 5h1v1h-1ZM36 5h1v1h-1ZM4 6h1v1h-1ZM6 6h1v1h-1ZM7 6h1v1h-1ZM8 6h1v1h-1ZM10 6h1v1h-1ZM12 6h1v1h-1ZM13 6h1v1h-1ZM14 6h1v1h-1ZM16 6h1v1h-1ZM17 6h1v1h-1ZM20 6h1v1h-1ZM21 6h1v1h-1ZM22 6h1v1h-1ZM23 6h1v1h-1ZM24 6h1v1h-1ZM25 6h1v1h-1ZM26 6h1v1h-1ZM30 6h1v1h-1ZM32 6h1v1h-1ZM33 6h1v1h-1ZM34 6h1v1h-1ZM36 6h1v1h-1ZM4 7h1v1h-1ZM6 7h1v1h-1ZM7 7h1v1h-1ZM8 7h1v1h-1ZM10 7h1v1h-1ZM12 7h1v1h-1ZM13 7h1v1h-1ZM18 7h1v1h-1ZM20 7h1v1h-1ZM23 7h1v1h-1ZM26 7h1v1h-1ZM27 7h1v1h-1ZM28 7h1v1h-1ZM30 7h1v1h-1ZM32 7h1v1h-1ZM33 7h1v1h-1ZM34 7h1v1h-1ZM36 7h1v1h-1ZM4 8h1v1h-1ZM6 8h1v1h-1ZM7 8h1v1h-1ZM8 8h1v1h-1ZM10 8h1v1h-1ZM12 8h1v1h-1ZM14 8h1v1h-1ZM15 8h1v1h-1ZM16 8h1v1h-1ZM19 8h1v1h-1ZM21 8h1v1h-1ZM22 8h1v1h-1ZM25 8h1v1h-1ZM27 8h1v1h-1ZM30 8h1v1h-1ZM32 8h1v1h-1ZM33 8h1v1h-1ZM34 8h1v1h-1ZM36 8h1v1h-1ZM4 9h1v1h-1ZM10 9h1v1h-1ZM12 9h1v1h-1ZM14 9h1v1h-1ZM15 9h1v1h-1ZM17 9h1v1h-1ZM18 9h1v1h-1ZM19 9h1v1h-1ZM20 9h1v1h-1ZM25 9h1v1h-1ZM30 9h1v1h-1ZM36 9h1v1h-1ZM4 10h1v1h-1ZM5 10h1v1h-1ZM6 10h1v1h-1ZM7 10h1v1h-1ZM8 10h1v1h-1ZM9 10h1v1h-1ZM10 10h1v1h-1ZM12 10h1v1h-1ZM14 10h1v1h-1ZM16 10h1v1h-1ZM18 10h1v1h-1ZM20 10h1v1h-1ZM22 10h1v1h-1ZM24 10h1v1h-1ZM26 10h1v1h-1ZM28 10h1v1h-1ZM30 10h1v1h-1ZM31 10h1v1h-1ZM32 10h1v1h-1ZM33 10h1v1h-1ZM34 10h1v1h-1ZM35 10h1v1h-1ZM36 10h1v1h-1ZM12 11h1v1h-1ZM13 11h1v1h-1ZM16 11h1v1h-1ZM18 11h1v1h-1ZM19 11h1v1h-1ZM22 11h1v1h-1ZM23 11h1v1h-1ZM24 11h1v1h-1ZM25 11h1v1h-1ZM28 11h1v1h-1ZM4 12h1v1h-1ZM6 12h1v1h-1ZM7 12h1v1h-1ZM8 12h1v1h-1ZM9 12h1v1h-1ZM10 12h1v1h-1ZM17 12h1v1h-1ZM19 12h1v1h-1ZM21 12h1v1h-1ZM23 12h1v1h-1ZM25 12h1v1h-1ZM26 12h1v1h-1ZM27 12h1v1h-1ZM28 12h1v1h-1ZM30 12h1v1h-1ZM31 12h1v1h-1ZM32 12h1v1h-1ZM33 12h1v1h-1ZM34 12h1v1h-1ZM4 13h1v1h-1ZM5 13h1v1h-1ZM7 13h1v1h-1ZM9 13h1v1h-1ZM14 13h1v1h-1ZM15 13h1v1h-1ZM20 13h1v1h-1ZM23 13h1v1h-1ZM24 13h1v1h-1ZM27 13h1v1h-1ZM28 13h1v1h-1ZM30 13h1v1h-1ZM33 13h1v1h-1ZM36 13h1v1h-1ZM4 14h1v1h-1ZM7 14h1v1h-1ZM8 14h1v1h-1ZM10 14h1v1h-1ZM12 14h1v1h-1ZM14 14h1v1h-1ZM16 14h1v1h-1ZM19 14h1v1h-1ZM20 14h1v1h-1ZM22 14h1v1h-1ZM24 14h1v1h-1ZM26 14h1v1h-1ZM28 14h1v1h-1ZM29 14h1v1h-1ZM30 14h1v1h-1ZM32 14h1v1h-1ZM33 14h1v1h-1ZM5 15h1v1h-1ZM7 15h1v1h-1ZM8 15h1v1h-1ZM11 15h1v1h-1ZM13 15h1v1h-1ZM15 15h1v1h-1ZM18 15h1v1h-1ZM20 15h1v1h-1ZM23 15h1v1h-1ZM24 15h1v1h-1ZM25 15h1v1h-1ZM28 15h1v1h-1ZM30 15h1v1h-1ZM32 15h1v1h-1ZM33 15h1v1h-1ZM34 15h1v1h-1ZM35 15h1v1h-1ZM36 15h1v1h-1ZM4 16h1v1h-1ZM6 16h1v1h-1ZM8 16h1v1h-1ZM9 16h1v1h-1ZM10 16h1v1h-1ZM12 16h1v1h-1ZM22 16h1v1h-1ZM23 16h1v1h-1ZM31 16h1v1h-1ZM32 16h1v1h-1ZM33 16h1v1h-1ZM35 16h1v1h-1ZM36 16h1v1h-1ZM5 17h1v1h-1ZM6 17h1v1h-1ZM12 17h1v1h-1ZM14 17h1v1h-1ZM18 17h1v1h-1ZM19 17h1v1h-1ZM20 17h1v1h-1ZM21 17h1v1h-1ZM23 17h1v1h-1ZM25 17h1v1h-1ZM27 17h1v1h-1ZM30 17h1v1h-1ZM34 17h1v1h-1ZM36 17h1v1h-1ZM4 18h1v1h-1ZM5 18h1v1h-1ZM9 18h1v1h-1ZM10 18h1v1h-1ZM11 18h1v1h-1ZM15 18h1v1h-1ZM22 18h1v1h-1ZM25 18h1v1h-1ZM26 18h1v1h-1ZM30 18h1v1h-1ZM34 18h1v1h-1ZM35 18h1v1h-1ZM5 19h1v1h-1ZM9 19h1v1h-1ZM11 19h1v1h-1ZM12 19h1v1h-1ZM14 19h1v1h-1ZM16 19h1v1h-1ZM20 19h1v1h-1ZM24 19h1v1h-1ZM25 19h1v1h-1ZM29 19h1v1h-1ZM30 19h1v1h-1ZM33 19h1v1h-1ZM34 19h1v1h-1ZM35 19h1v1h-1ZM4 20h1v1h-1ZM5 20h1v1h-1ZM8 20h1v1h-1ZM9 20h1v1h-1ZM10 20h1v1h-1ZM11 20h1v1h-1ZM14 20h1v1h-1ZM16 20h1v1h-1ZM21 20h1v1h-1ZM22 20h1v1h-1ZM26 20h1v1h-1ZM28 20h1v1h-1ZM31 20h1v1h-1ZM32 20h1v1h-1ZM33 20h1v1h-1ZM35 20h1v1h-1ZM36 20h1v1h-1ZM4 21h1v1h-1ZM7 21h1v1h-1ZM8 21h1v1h-1ZM12 21h1v1h-1ZM14 21h1v1h-1ZM20 21h1v1h-1ZM21 21h1v1h-1ZM22 21h1v1h-1ZM23 21h1v1h-1ZM24 21h1v1h-1ZM25 21h1v1h-1ZM27 21h1v1h-1ZM28 21h1v1h-1ZM30 21h1v1h-1ZM33 21h1v1h-1ZM34 21h1v1h-1ZM36 21h1v1h-1ZM4 22h1v1h-1ZM5 22h1v1h-1ZM6 22h1v1h-1ZM7 22h1v1h-1ZM8 22h1v1h-1ZM10 22h1v1h-1ZM12 22h1v1h-1ZM15 22h1v1h-1ZM16 22h1v1h-1ZM19 22h1v1h-1ZM21 22h1v1h-1ZM25 22h1v1h-1ZM28 22h1v1h-1ZM32 22h1v1h-1ZM35 22h1v1h-1ZM5 23h1v1h-1ZM7 23h1v1h-1ZM9 23h1v1h-1ZM12 23h1v1h-1ZM13 23h1v1h-1ZM14 23h1v1h-1ZM15 23h1v1h-1ZM16 23h1v1h-1ZM18 23h1v1h-1ZM19 23h1v1h-1ZM21 23h1v1h-1ZM22 23h1v1h-1ZM25 23h1v1h-1ZM28 23h1v1h-1ZM32 23h1v1h-1ZM33 23h1v1h-1ZM34 23h1v1h-1ZM35 23h1v1h-1ZM36 23h1v1h-1ZM5 24h1v1h-1ZM6 24h1v1h-1ZM9 24h1v1h-1ZM10 24h1v1h-1ZM13 24h1v1h-1ZM15 24h1v1h-1ZM16 24h1v1h-1ZM17 24h1v1h-1ZM20 24h1v1h-1ZM24 24h1v1h-1ZM26 24h1v1h-1ZM27 24h1v1h-1ZM29 24h1v1h-1ZM31 24h1v1h-1ZM32 24h1v1h-1ZM4 25h1v1h-1ZM5 25h1v1h-1ZM6 25h1v1h-1ZM8 25h1v1h-1ZM14 25h1v1h-1ZM15 25h1v1h-1ZM16 25h1v1h-1ZM17 25h1v1h-1ZM18 25h1v1h-1ZM19 25h1v1h-1ZM21 25h1v1h-1ZM22 25h1v1h-1ZM23 25h1v1h-1ZM24 25h1v1h-1ZM25 25h1v1h-1ZM26 25h1v1h-1ZM27 25h1v1h-1ZM29 25h1v1h-1ZM30 25h1v1h-1ZM34 25h1v1h-1ZM4 26h1v1h-1ZM6 26h1v1h-1ZM8 26h1v1h-1ZM9 26h1v1h-1ZM10 26h1v1h-1ZM12 26h1v1h-1ZM13 26h1v1h-1ZM14 26h1v1h-1ZM16 26h1v1h-1ZM17 26h1v1h-1ZM18 26h1v1h-1ZM19 26h1v1h-1ZM20 26h1v1h-1ZM21 26h1v1h-1ZM24 26h1v1h-1ZM25 26h1v1h-1ZM26 26h1v1h-1ZM28 26h1v1h-1ZM34 26h1v1h-1ZM35 26h1v1h-1ZM4 27h1v1h-1ZM6 27h1v1h-1ZM7 27h1v1h-1ZM8 27h1v1h-1ZM13 27h1v1h-1ZM15 27h1v1h-1ZM16 27h1v1h-1ZM19 27h1v1h-1ZM22 27h1v1h-1ZM25 27h1v1h-1ZM26 27h1v1h-1ZM27 27h1v1h-1ZM28 27h1v1h-1ZM31 27h1v1h-1ZM32 27h1v1h-1ZM33 27h1v1h-1ZM34 27h1v1h-1ZM4 28h1v1h-1ZM6 28h1v1h-1ZM8 28h1v1h-1ZM10 28h1v1h-1ZM12 28h1v1h-1ZM15 28h1v1h-1ZM16 28h1v1h-1ZM18 28h1v1h-1ZM19 28h1v1h-1ZM21 28h1v1h-1ZM22 28h1v1h-1ZM26 28h1v1h-1ZM28 28h1v1h-1ZM29 28h1v1h-1ZM30 28h1v1h-1ZM31 28h1v1h-1ZM32 28h1v1h-1ZM35 28h1v1h-1ZM12 29h1v1h-1ZM14 29h1v1h-1ZM16 29h1v1h-1ZM20 29h1v1h-1ZM22 29h1v1h-1ZM23 29h1v1h-1ZM25 29h1v1h-1ZM27 29h1v1h-1ZM28 29h1v1h-1ZM32 29h1v1h-1ZM33 29h1v1h-1ZM34 29h1v1h-1ZM36 29h1v1h-1ZM4 30h1v1h-1ZM5 30h1v1h-1ZM6 30h1v1h-1ZM7 30h1v1h-1ZM8 30h1v1h-1ZM9 30h1v1h-1ZM10 30h1v1h-1ZM16 30h1v1h-1ZM18 30h1v1h-1ZM19 30h1v1h-1ZM20 30h1v1h-1ZM22 30h1v1h-1ZM24 30h1v1h-1ZM25 30h1v1h-1ZM26 30h1v1h-1ZM27 30h1v1h-1ZM28 30h1v1h-1ZM30 30h1v1h-1ZM32 30h1v1h-1ZM33 30h1v1h-1ZM34 30h1v1h-1ZM35 30h1v1h-1ZM4 31h1v1h-1ZM10 31h1v1h-1ZM12 31h1v1h-1ZM14 31h1v1h-1ZM15 31h1v1h-1ZM17 31h1v1h-1ZM18 31h1v1h-1ZM23 31h1v1h-1ZM24 31h1v1h-1ZM25 31h1v1h-1ZM28 31h1v1h-1ZM32 31h1v1h-1ZM33 31h1v1h-1ZM34 31h1v1h-1ZM4 32h1v1h-1ZM6 32h1v1h-1ZM7 32h1v1h-1ZM8 32h1v1h-1ZM10 32h1v1h-1ZM12 32h1v1h-1ZM17 32h1v1h-1ZM22 32h1v1h-1ZM23 32h1v1h-1ZM26 32h1v1h-1ZM28 32h1v1h-1ZM29 32h1v1h-1ZM30 32h1v1h-1ZM31 32h1v1h-1ZM32 32h1v1h-1ZM34 32h1v1h-1ZM4 33h1v1h-1ZM6 33h1v1h-1ZM7 33h1v1h-1ZM8 33h1v1h-1ZM10 33h1v1h-1ZM12 33h1v1h-1ZM13 33h1v1h-1ZM14 33h1v1h-1ZM15 33h1v1h-1ZM18 33h1v1h-1ZM19 33h1v1h-1ZM20 33h1v1h-1ZM23 33h1v1h-1ZM24 33h1v1h-1ZM29 33h1v1h-1ZM31 33h1v1h-1ZM32 33h1v1h-1ZM35 33h1v1h-1ZM36 33h1v1h-1ZM4 34h1v1h-1ZM6 34h1v1h-1ZM7 34h1v1h-1ZM8 34h1v1h-1ZM10 34h1v1h-1ZM12 34h1v1h-1ZM13 34h1v1h-1ZM14 34h1v1h-1ZM16 34h1v1h-1ZM22 34h1v1h-1ZM25 34h1v1h-1ZM26 34h1v1h-1ZM27 34h1v1h-1ZM28 34h1v1h-1ZM29 34h1v1h-1ZM34 34h1v1h-1ZM4 35h1v1h-1ZM10 35h1v1h-1ZM15 35h1v1h-1ZM16 35h1v1h-1ZM20 35h1v1h-1ZM22 35h1v1h-1ZM25 35h1v1h-1ZM26 35h1v1h-1ZM27 35h1v1h-1ZM29 35h1v1h-1ZM31 35h1v1h-1ZM33 35h1v1h-1ZM34 35h1v1h-1ZM4 36h1v1h-1ZM5 36h1v1h-1ZM6 36h1v1h-1ZM7 36h1v1h-1ZM8 36h1v1h-1ZM9 36h1v1h-1ZM10 36h1v1h-1ZM12 36h1v1h-1ZM13 36h1v1h-1ZM17 36h1v1h-1ZM18 36h1v1h-1ZM23 36h1v1h-1ZM26 36h1v1h-1ZM27 36h1v1h-1ZM28 36h1v1h-1ZM32 36h1v1h-1ZM35 36h1v1h-1Z\"/></svg>"
cuts[0]='M-4 -63 Q-14 -63 -20 -54 Q-24 -48 -18 -42 L13.04 -4.68 Q17.225 0 13.04 4.68 L-33 63H260V-63Z'
const $=s=>document.querySelector(s),all=s=>[...document.querySelectorAll(s)],rm=matchMedia('(prefers-reduced-motion:reduce)'),cl=x=>Math.max(0,Math.min(1,x)),ease=x=>(x=cl(x),x*x*x*(10-15*x+6*x*x)),fmt=n=>n.toLocaleString('vi-VN'),mb=n=>n>=1000?(n/1000).toLocaleString('vi-VN',{maximumFractionDigits:2})+' GB':fmt(Math.round(n))+' MB'
const paths={
 check:['M3.4 12.2 8.65 17.45','M10.75 17.05 20.6 6.35'],
 up:['M3.5 14.5v3A3 3 0 0 0 6.5 20.5h11a3 3 0 0 0 3-3v-3','M12 15V3.5m-5 5 5-5 5 5'],
 down:['M3.5 14.5v3A3 3 0 0 0 6.5 20.5h11a3 3 0 0 0 3-3v-3','M12 3.5V15m-5-5 5 5 5-5'],
 back:['M14.7 4.8 8 12','M8 12l6.7 7.2'],next:['M9.3 19.2 16 12','M16 12 9.3 4.8'],
 x:['M5 5l14 14','M19 5 5 19'],
 help:['M4.9 6.4A9 9 0 1 1 3 12','M9.3 9a2.9 2.9 0 1 1 4.6 2.35Q12 12.6 12 14m0 3.1v.2'],
 redo:['M4 9a8.4 8.4 0 1 1 .6 7.4','M3.5 3.7V10h6.2'],
 menu:['M3.5 5h.8m-.8 7h.8m-.8 7h.8','M9 5h11M9 12h11M9 19h11'],
 swap:['M3.5 8h16l-4-4','M20.5 16h-16l4 4'],
 pause:['M8 4.5v15','M16 4.5v15'],play:['M6.5 5v14','M9 4.2 19.2 11q1.3 1 0 2L9 19.8'],
 phone:['M8 21.3h-.5A3 3 0 0 1 4.5 18V6A3.3 3.3 0 0 1 8 2.7h8A3.3 3.3 0 0 1 19.5 6v12a3.3 3.3 0 0 1-3.5 3.3h-4','M10 17.8h4'],
 wifi:['M2.4 8.4a14.8 14.8 0 0 1 19.2 0M5.6 12a9.8 9.8 0 0 1 12.8 0','M8.7 15.6a5.1 5.1 0 0 1 6.6 0M12 19.4v.1'],
 photo:['M7 21H6a3 3 0 0 1-3-3V6a3 3 0 0 1 3-3h12a3 3 0 0 1 3 3v12a3 3 0 0 1-3 3h-7','M3.5 16.5 8.4 11.6q.8-.8 1.6 0l4.1 4.1 2.1-2q.8-.8 1.6 0l3 3M15.8 8.1v.3'],
 video:['M9 19H5a2.5 2.5 0 0 1-2.5-2.5v-9A2.5 2.5 0 0 1 5 5h8a2.5 2.5 0 0 1 2.5 2.5v9A2.5 2.5 0 0 1 13 19','M16 10l5.5-3.5v11L16 14'],
 user:['M3.7 20.5c.6-4.5 4-7 8.3-7s7.7 2.5 8.3 7','M16.2 7A4.2 4.2 0 1 1 7.8 7a4.2 4.2 0 0 1 8.4 0Z'],
 file:['M8 21H7A2.5 2.5 0 0 1 4.5 18.5v-13A2.5 2.5 0 0 1 7 3h6.6l5.9 5.9v9.6A2.5 2.5 0 0 1 17 21h-5','M13 3v5a1.5 1.5 0 0 0 1.5 1.5h5M9 13.6h6M9 17h3'],
 usb:['M6 9h12v3a6 6 0 0 1-12 0zM12 18v3.5','M8.5 8.5V3m7 5.5V3'],
 music:['M9.5 17V5.5l10-2v11','M9.5 17.5a3.3 2.8 0 1 1-6.6 0 3.3 2.8 0 0 1 6.6 0ZM19.5 15.4a3.3 2.8 0 1 1-6.6 0 3.3 2.8 0 0 1 6.6 0Z'],
 apps:['M3 6Q3 3 6 3h4v7H3ZM14 14h7v4q0 3-3 3h-4Z','M14 3h4q3 0 3 3v4h-7ZM3 14h7v7H6q-3 0-3-3Z'],
 calendar:['M4 10H20M8 21H6q-3 0-3-3V8q0-3 3-3h12q3 0 3 3v10q0 3-3 3h-6','M8 3v4m8-4v4M8 14h2m4 0h2M8 17h2'],
 record:['M3.8 10.5v3M8 6v12M12 3v18','M16 7v10m4-6.5v3'],
 notes:['M11 21H6a3 3 0 0 1-3-3V6q0-3 3-3h12q3 0 3 3v8l-7 7','M14 21v-5q0-2 2-2h5M8 8h8M8 12h3'],
 wallpaper:['M8 21q-3 0-3-3V6q0-3 3-3h8q3 0 3 3v12q0 3-3 3h-4','M5 16l4.5-4.6 4.2 4.2 2.3-2.3 3 3M14.2 8v.2'],
 alert:['M12 4v10','M12 19v.25'],minus:['M5 12h6','M11 12h8'],
 qr:['M3 3h6v6H3zM3 15h6v6H3zM15 3h6v6h-6Z','M14 14h3v3h4v4m-7-2v2'],
 folder:['M8 20H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h5l3 3h6q2 0 2 2v9q0 2-2 2h-7','M3 11h18'],
 lock:['M6 10h12q2 0 2 2v7q0 2-2 2H6q-2 0-2-2v-7q0-2 2-2Z','M8 10V7a4 4 0 1 1 8 0v3m-4 4v3'],
 bell:['M4 17l1.5-3V10a6.5 6.5 0 0 1 13 0v4l1.5 3H4Z','M10 20a2.5 2.5 0 0 0 4 0M12 2v1.5']
}
function ic(n,z=22){
 if(!Object.hasOwn(paths,n))n='file'
 const [a,b]=paths[n],w=n==='check'?3.5:n==='alert'?3:1.9
 return '<svg class="ml31 ml-'+n+'" width="'+z+'" height="'+z+'" viewBox="0 0 24 24" fill="none" stroke-width="'+w+'" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="'+a+'" stroke="'+(n==='alert'?'#c02f3c':'#278ad8')+'"/><path d="'+b+'" stroke="'+(n==='alert'?'#ae263c':'#1957c3')+'"/></svg>'
}

const btn=(t,a,c='cta',label='')=>`<button class="${c}" onclick="${a.replaceAll('"','&quot;')}" ${label?'aria-label="'+label+'"':''}>${t}</button>`,circ=(i,a,l)=>btn(ic(i),a,'circle',l),foot=(...a)=>'<div class=foot>'+a.join('')+'</div>',go=(n)=>"show('"+n+"')",help=()=>circ('help',"entry('F01')",'Trợ giúp')
let uid=0
function logo(big=false){
 let id='m'+(++uid)
 return `<svg aria-hidden="true" class="${big?'board':'mark'}" viewBox="${big?'0 0 390 810':'-145 -145 290 290'}" ${big?'preserveAspectRatio="none"':''}><defs>${[0,1].map(k=>`<linearGradient id="${id}g${k}" x2=".6" y2="1"><stop stop-color="${k?'#397dfb':'#a6e3ff'}"/><stop offset="1" stop-color="${k?'#104fce':'#51b5fc'}"/></linearGradient><mask id="${id}m${k}" maskUnits="userSpaceOnUse" x="-500" y="-500" width="1000" height="1000"><rect x="-500" y="-500" width="1000" height="1000" fill="white"/><path data-cut="${k}" d="${cuts[k]}" fill="black"/></mask>`).join('')}</defs>${[1,0].map(k=>`<g data-tile="${k}"><g mask="url(#${id}m${k})"><g transform="translate(${k?41:-41} ${k?32:-32}) skewX(-8.53)"><path d="${shape}" fill="url(#${id}g${k})"/>${big?'<path class="glint" d="M-80 -49Q-4 -18 82 -65V-61Q82 -94 50 -94H-50Q-82 -94 -80 -49" fill="white" opacity=".09"/>':''}</g></g></g>`).join('')}</svg>`
}
function field(){
 let id='s'+(++uid)
 return `<div class=field><svg viewBox="0 0 390 250" preserveAspectRatio="none"><defs><linearGradient id="${id}" x2="1" y2=".2"><stop stop-color="#56caff"/><stop offset=".45" stop-color="#428bfa"/><stop offset="1" stop-color="#75d7ff"/></linearGradient></defs><g fill="none" stroke="url(#${id})">${Array.from({length:32},(_,i)=>{let u=i/31;return `<path opacity="${.11+.28*Math.pow(u,3)}" stroke-width="${i===31?1.8:.9}" d="M-20 ${50+127*u}C105 ${20+170*u},206 ${290-161*u},410 ${115-86*u}"/>`}).join('')}</g>
 ${[0,1,2].map(k=>`<g class=parcel><rect x="-32" y="-25" width="64" height="64" rx="18" fill="#236cdc" opacity=".09"/><rect x="-32" y="-32" width="64" height="64" rx="18" fill="#fff" stroke="#dceafa"/>${['<rect x="-20" y="-20" width="40" height="40" rx="10" fill="#deedff"/><circle cy="-6" r="7" fill="#569bfa"/><path d="M-13 14Q-13 -5 0 2Q13 -5 13 14" fill="#3176ef"/>','<rect x="-25" y="-25" width="50" height="50" rx="11" fill="#ccefff"/><circle cx="10" cy="-12" r="5.6" fill="#ffb960"/><path d="M-25 6L-13 -6Q-10 -9 -7 -6L22 21Q20 25 13 25H-14Q-25 25 -25 14" fill="#4faeff"/><path d="M-16 25L9 2Q12 -1 15 2L25 11V14Q25 25 14 25" fill="#235eda"/>','<path d="M-17 -16Q-17 -22 -11 -22H6L18 -10V16Q18 22 12 22H-11Q-17 22 -17 16" fill="#458cff"/><path d="M6 -22V-10H18" fill="#a9daff"/><path d="M-8 0H9M-8 8H4" stroke="white" stroke-width="3" stroke-linecap="round"/>'][k]}</g>`).join('')}</svg></div>`
}
let names=['Galaxy S24','iPhone 15'];let stage='home',role=0,started=0,progress=0,paused=false,disconnect=false,wire=false,mode=0,group=0,scope=0,locked=null,simTime=null,current=0
const now=()=>simTime??performance.now()
const groups=[['photo','Ảnh',1480,3580],['video','Video',42,8220],['user','Danh bạ',800,4],['file','Tài liệu',45,856],['apps','Ứng dụng',4,0],['music','Nhạc',24,186],['record','Ghi âm',12,65],['notes','Ghi chú đã xuất',8,3],['wallpaper','Hình nền',2,6],['calendar','Lịch',34,2]]
let plan26=null, minimized26=false, duplicate26=true, autoRetry26=true, route26=0, result26={}, current26=0,freeze26=0, lastUI26=-1, lastSave26=0
const devices26=[['Galaxy S24','iPhone 15'],['Galaxy S24','Galaxy S25'],['iPhone 15','Galaxy S24'],['iPhone 15','iPhone 16']]
function platform26(){return names.map(n=>n.startsWith('iPhone')?'iOS':'Android')}
function changeRoute26(){route26=(route26+1)%devices26.length;names=devices26[route26].slice();reset25();settings()}
const destinations26=['Ảnh · Camera','Video','Danh bạ','Documents','Ứng dụng','Music','Recordings','Ghi chú · Tệp','Ảnh nền','Lịch']
function dest26(i){
 let ios=platform26()[1]==='iOS'
 return (ios?['Ảnh · Thư viện','Ảnh · Video','Danh bạ','Tệp · Documents','App Store','Tệp · Music','Tệp · Recordings','Tệp · Notes','Ảnh · Hình nền','Lịch']:['DCIM/Camera','Movies','Danh bạ','Documents','Google Play','Music','Recordings','Documents/Notes','Pictures/Wallpaper','Lịch'])[i]
}
function appRoute26(j){
 let [src,dst]=platform26()
 if(j===2)return 'Đã cài trên máy nhận'
 if(src==='Android'&&dst==='Android'&&j===1)return 'Bộ cài tương thích · Cần xác nhận'
 return dst==='iOS'?'Đối chiếu App Store':'Đối chiếu Google Play'
}
function chosenApp26(){return info().apps?custom[4].flatMap((x,j)=>mode===2&&!x?[]:[j]):[]}
function appList26(){
 return chosenApp26().map(j=>'<div class=row><div class=circle>'+ic('phone')+'</div><span>'+itemName(4,j)+'<small>'+(result26[j]||appRoute26(j))+'</small></span>'+(result26[j]||j===2?ic('check'):btn('Xem','action26('+j+')','blue'))+'</div>').join('')
}
function apps26(){
 panel('Ứng dụng','<p>Đối chiếu cho '+names[1]+'. Đây là mô phỏng, không cài phần mềm thật.</p><div class=scroll>'+appList26()+'</div>'+foot(btn('Xong','closePanel()')))
}
function action26(j){
 let pkg=appRoute26(j).startsWith('Bộ')
 panel(itemName(4,j),'<p>'+(pkg?'Mẫu Android có gói cài tương thích. Hệ thống cần xác nhận trước khi cài.':'Bản phù hợp trên '+dest26(4)+'. Cần người dùng mở cửa hàng và xác nhận cài đặt.')+'</p><p>Dữ liệu riêng và phiên đăng nhập không nằm trong bộ cài.</p>'+foot(btn('Mô phỏng đã cài','result26['+j+']="Đã cài · Mô phỏng";save26(true);apps26()'),btn('Để sau','apps26()','alt')))
}
function compat26(){
 let [s,d]=platform26(),same=s===d
 return limits25.map((x,i)=>{let z=x.slice()
 if(i===0&&same){z[2]='Cần công cụ hệ thống';z[3]='Cùng hệ điều hành chưa đủ để MoveLook áp dụng bố cục. Cần quy trình khôi phục của hệ thống hoặc launcher hỗ trợ.'}
 if(i===9&&d==='Android'){z[2]='Thiết lập có xác nhận';z[3]='Có thể đề nghị đặt lại báo thức nếu có dữ liệu nguồn và ứng dụng Đồng hồ hỗ trợ. Phiên này chưa có dữ liệu báo thức có thể đọc.'}
 if(i===4&&d==='Android'){z[2]='Cần luồng nhập hợp lệ';z[3]='Không có quyền nhập SMS trong cấu hình mẫu. Kiểm tra công cụ thiết lập Android.'}
 if(i===12&&same){z[2]='Chưa có bản tương thích';z[3]='Một gói mẫu không phù hợp phiên bản hệ điều hành hoặc phần cứng của máy nhận.'}
 return z})
}
function unavailable26(){
 let groups26=[['Cần thiết lập trên máy nhận',[0,1,2,8,9,10]],['Cần công cụ hoặc quyền riêng',[3,4,5,6,7,11]],['Không có bản tương thích',[12,13]]]
 panel('Mục cần lưu ý','<p>'+platform26().join(' → ')+' · Chỉ tính dữ liệu đã xác minh.</p><div class=scroll>'+groups26.map(([t,a])=>'<h3 class=label25>'+t+'</h3>'+a.map(locked25).join('')).join('')+'</div>'+btn('Đóng','closePanel()','plain'))
}
function model26(d){
 const order=[2,9,7,8,3,6,5,0,1],queue=[],rows=[],speed=wire?62:32
 let net=0,check=0,commit=0,total=0,dupes=0,skipped=0
 for(let key of order){
  let o=d.items.find(x=>x.i===key)
  if(!o)continue
  const ids=custom[key].flatMap((v,i)=>mode===2&&!v?[]:[i])
  let row={key,n:o.n,bytes:o.mb,start:queue.length,ids,duplicates:[],netStart:net}
  let size=o.mb/o.n
  for(let id of ids){
   let same=duplicate26&&((key===0&&id<34)||(key===3&&id<2))
   if(same){dupes++;skipped+=size;row.duplicates.push(id);continue}
   let begin=net;net+=size/speed+.006
   check=Math.max(check,net)+size/170+.001
   commit=Math.max(commit,check)+size/83+([2,9].includes(key)?.009:.004)
   queue.push({key,id,size,begin,net,check,commit,total:total+=size})
  }
  row.end=queue.length;row.netEnd=net;rows.push(row)
 }
 return {rows,queue,dupes,skipped,total,net,checked:Math.max(net,check,commit)+.7,finish:Math.max(net,commit,check)+.7,all:d.count}
}
function build26(){job27=null;plan26=model26(info());current26=0;lastUI26=-1;result26={};minimized26=false;lastSave26=0}
function amount26(arr,k,t){
 let a=0,b=arr.length
 while(a<b){let mid=(a+b)>>1;if(arr[mid][k]<=t)a=mid+1;else b=mid}
 return a
}
function snap26(){
 let p=plan26,q=p.queue,raw=stage==='lost'?disconnect[0]:stage,t=raw==='run'?p.net*progress:raw==='verify'?p.net+progress*(p.checked-p.net):raw==='sort'?p.checked+progress*(p.finish-p.checked):p.finish
 let n=amount26(q,'net',t),v=amount26(q,'check',t),m=amount26(q,'commit',t),focus=q[Math.min(n,q.length-1)],received=n?q[n-1].total:0
 if(n<q.length)received+=focus.size*cl((t-focus.begin)/(focus.net-focus.begin))
 let broken=fail24&&['sort','partial24','retry24','partialEnd'].includes(stage)&&m===q.length&&m>0
 if(broken)m--
 let all=p.rows.map(x=>({...x,received:Math.max(0,Math.min(x.end,n)-x.start),saved:Math.max(0,Math.min(x.end,m)-x.start)+x.duplicates.length}))
 return {n,v,m,received,all,total:q.length,ready:m+p.dupes,time:t,focus,broken}
}
function previewPlan26(d){if(!d.count)return '<p>Thời gian cài tùy thuộc vào cửa hàng và kết nối mạng.</p>';
 let p=model26(d)
 return '<div class=plan26><b>'+mb(p.total)+' cần truyền</b><small>'+(p.dupes?fmt(p.dupes)+' bản trùng đã có · Giảm '+mb(p.skipped):'Không có bản trùng trong lựa chọn')+'</small><small>Ưu tiên '+p.rows.slice(0,3).map(o=>groups[o.key][1].toLowerCase()).join(', ')+'</small></div>'
}
function live26(i){
 let p=plan26,sort=stage==='sort',check=stage==='verify'
 let title=paused?'Đã tạm dừng':sort?'Đang hoàn tất':check?'Đang kiểm tra':i?'Đang nhận':'Đang gửi'
 let header='<div class=top><span class=pill>'+(sort?names[1]:names[1-i])+'</span>'+help()+'</div>'
 let actions=stage==='run'?controls(i):foot(btn('Xem tiến độ','queue26()','alt'))
 if(minimized26&&i)return '<div class="mini26"><div class=top><span>Thông báo · Mô phỏng</span>'+ic('phone')+'</div><h1>09:41</h1>'+btn('<span>'+title+' · <b class=pc26></b><small class=done26></small><div class=track><div></div></div></span>','minimized26=false;render()','toast26')+'</div>'+foot(btn('Mở MoveLook','minimized26=false;render()'))
 return header+'<h1>'+title+'</h1><div class=number><span class=pc26></span></div><p class=eta26></p>'+field()+'<div class=measure><div class=row><b class=key26></b><span class=amt26 style="text-align:right"></span></div><div class=track><div></div></div><small class=bytes26></small></div>'+btn('<span class=done26></span>'+ic('next',18),'queue26()','ready26')+actions
}
function draw26(t,force=false){
 if(!plan26||!['run','verify'].includes(stage))return
 if(!force&&t-lastUI26<65&&progress<1)return
 lastUI26=t
 let p=plan26,s=snap26(),sort=stage==='sort',verify=stage==='verify'
 let cur=sort?s.all.find(x=>x.saved<x.n):s.all.find(x=>x.key===s.focus?.key)
 let fraction=sort?s.ready/p.all:verify?(s.total?s.v/s.total:1):p.total?s.received/p.total:1
 function put(c,val){for(let e of all('.'+c))if(e.textContent!==val)e.textContent=val}
 let pct=Math.min(100,Math.floor(fraction*100+1e-8))
 put('pc26',pct+'%')
 put('eta26',paused?'Tiến độ đã được giữ':sort?'Đang ghi những mục cuối':verify?'Giữ hai máy kết nối':'Còn khoảng '+eta(Math.max(1,Math.ceil(p.finish-s.time))))
 put('key26',verify?'Đã kiểm tra':cur?groups[cur.key][1]:'Hoàn tất')
 put('amt26',verify?fmt(s.v)+' / '+fmt(s.total):cur?fmt(sort?cur.saved:cur.received)+' / '+fmt(sort?cur.n:cur.end-cur.start):fmt(s.ready)+' / '+fmt(p.all))
 put('bytes26',sort?fmt(s.ready)+' / '+fmt(p.all)+' mục đã sẵn sàng':mb(s.received)+' / '+mb(p.total))
 put('done26',fmt(s.ready)+' mục đã lưu tạm'+(s.ready>0&&s.ready<p.all?' · Xem chi tiết':''))
 all('.work .track div,.mini26 .track div').forEach(x=>x.style.transform='scaleX('+fraction+')')
 if($('#liveQueue26'))updateQueue26()
}
function updateQueue26(){
 let q=snap26(),el=$('#liveQueue26')
 if(!el)return
 let key=[q.n,q.v,q.m,stage].join('-');if(el.dataset.state===key)return
 el.dataset.state=key
 el.innerHTML='<p>'+fmt(q.n)+' đã nhận · '+fmt(q.v)+' đã kiểm tra<br>'+fmt(q.m)+' đã lưu · '+fmt(plan26.dupes)+' đã có sẵn</p>'+q.all.map(o=>'<div class=row><div class=circle>'+ic(groups[o.key][0])+'</div><span>'+groups[o.key][1]+'<small>'+dest26(o.key)+'</small></span><b>'+(o.saved===o.n?'Sẵn sàng':fmt(o.saved)+' / '+fmt(o.n))+'</b></div>').join('')
}
function queue26(){panel('Tiến độ lưu','<div class=scroll id=liveQueue26></div>'+foot(btn('Đóng','closePanel()','alt')));locked=null;updateQueue26()}
function save26(force=false){
 if(!plan26||!['run','sort','verify','lost','partial24','retry24','report','partialEnd'].includes(stage))return
 if(!force&&(!['run','verify','sort'].includes(stage)||now()-lastSave26<650))return
 lastSave26=now()
 try{sessionStorage.setItem('movelook31',JSON.stringify({mode,custom,ack25,chosen25,stage,progress,paused,wire,duplicate26,fail24,sent,route26,names,disconnect,result26,job27,grants25,autoRetry26,scope}))}catch{}
}
function load31(key){
 try{
 const raw=sessionStorage.getItem(key)
 if(!raw||raw.length>250000)return null
 const d=JSON.parse(raw),bool=x=>typeof x==='boolean',range=(x,max)=>Number.isInteger(x)&&x>=0&&x<=max
 if(!d||!range(d.route26,devices26.length-1)||!range(d.mode,2)||!range(d.ack25,2)||!['run','lost','verify','sort','report'].includes(d.stage))return null
 if(!Number.isFinite(d.progress)||d.progress<0||d.progress>1||![d.wire,d.sent,d.paused,d.duplicate26,d.fail24,d.autoRetry26].every(bool))return null
 if(!Array.isArray(d.custom)||d.custom.length!==groups.length||!d.custom.every((a,i)=>Array.isArray(a)&&a.length===groups[i][2]&&a.every(bool)))return null
 if(!Array.isArray(d.chosen25)||d.chosen25.length!==2||!d.chosen25.every(bool)||!Array.isArray(d.grants25)||d.grants25.length!==2)return null
 if(d.stage==='lost'&&(!Array.isArray(d.disconnect)||!['run','verify'].includes(d.disconnect[0])||!Number.isFinite(d.disconnect[1])||d.disconnect[1]<0||d.disconnect[1]>1||!bool(d.disconnect[2])))return null
 d.grants25=d.grants25.map((g,i)=>Object.fromEntries(rights25[i].map(([k])=>[k,g[k]]).filter(([k,v])=>['skip','ok','block','no'].includes(v))))
 d.names=devices26[d.route26].slice();d.scope=d.scope===1?1:0;d.result26={}
 if(!['sort','report'].includes(d.stage)){d.job27=null;return d}
 let j=d.job27
 if(!j||!Array.isArray(j.files)||j.files.length>15||!Array.isArray(j.apps)||j.apps.length>4||!Number.isFinite(j.age)||j.age<0||![1,8].includes(j.speed)||!bool(j.lab))return null
 if(!Array.isArray(j.accounts)||!j.accounts.every(a=>acc25.includes(a))||!Array.isArray(j.actual)||!Array.isArray(j.slots)||!['skip','wait','error','ok','unknown'].includes(j.layout)||!['skip','wait','ok','unknown'].includes(j.wall))return null
 if(j.notes&&!Array.isArray(j.notes))return null
 return d
 }catch{return null}
}
function validatedJob31(candidate){
 let lab=lab27
 lab27=candidate.lab;start27();lab27=lab
 let j=job27
 const equal=(a,b)=>JSON.stringify(a)===JSON.stringify(b),valid=x=>Number.isFinite(x)&&x>=0
 if(j.files.length!==candidate.files.length||j.apps.length!==candidate.apps.length||!equal(j.slots,candidate.slots))throw Error('scope')
 for(let [i,f] of j.files.entries()){
  let v=candidate.files[i]
  if(!equal(v.ids,f.ids)||v.k!==f.k||!Number.isInteger(v.done)||v.done<0||v.done>f.ids.length||!equal(v.verified,f.ids.slice(0,v.done))||!valid(v.cost)||!valid(v.tries))throw Error('receipt')
  if(v.done&&v.actual!==f.target)throw Error('folder')
  if(v.err&&!['Chưa ghi được','Sai thư mục'].includes(v.err))throw Error('reason')
  Object.assign(f,{done:v.done,verified:v.verified,cost:v.cost,tries:v.tries,err:v.err,actual:v.done?f.target:v.err==='Sai thư mục'?'Documents/Other':undefined})
 }
 for(let [i,a] of j.apps.entries()){
  let v=candidate.apps[i]
  if(a.id!==v.id||!valid(v.time)||!valid(v.bytes)||v.bytes>a.size||!['ok','install','download','denied','queue','check'].includes(v.state)||v.state==='ok'&&(v.receipt!==a.id||v.bytes!==a.size))throw Error('app')
  Object.assign(a,{state:v.state,time:v.time,bytes:v.bytes,receipt:v.state==='ok'?a.id:undefined})
 }
 if(!equal(candidate.actual,j.slots.slice(0,candidate.actual.length)))throw Error('layout')
 for(let k of ['offline','bad','fault','allow','missing'])j[k]=candidate[k]===true
 for(let k of ['wall','layout','age','speed','accounts','actual'])j[k]=candidate[k]
 j.clock=valid(candidate.clock)?candidate.clock:0
 j.notes=(candidate.notes||[]).filter(x=>typeof x==='string'&&x.length<64)
 return j
}
function invalid31(){
 try{sessionStorage.removeItem('movelook31')}catch{}
 reset25();show('home')
 panel('Không thể mở phiên','<p>Thông tin đã lưu không đầy đủ. Hãy tạo phiên mới để kiểm tra lại.</p>'+btn('Đã hiểu','closePanel()'))
}

function recover26(){
 let d
 try{d=sessionStorage.getItem('movelook31')}catch{}
 if(!d)return
 if(!load31('movelook31'))return invalid31()
 panel('Mở lại phiên mẫu?','<p>Đã giữ lựa chọn và mốc xử lý trong thẻ này.</p>'+foot(btn('Tiếp tục','resumeSaved26()'),btn('Bỏ phiên',go('home'),'plain')))
}
function resumeSaved26(){
 let d=load31('movelook31');if(!d)return invalid31()
 closePanel()
 ;({mode,custom,ack25,chosen25,stage,progress,paused,wire,duplicate26,fail24,sent,route26,names,disconnect,grants25,autoRetry26,scope}=d)
 build26();try{job27=d.job27?validatedJob31(d.job27):null}catch{return invalid31()};result26=d.result26;role=1;started=now()-progress*duration();if(stage==='report')sent=false
 if(stage==='run'||stage==='verify'){disconnect=[stage,progress,paused];stage='lost'}
 if(stage==='retry24')stage='partial24'
 render()
}
let custom=groups.map(g=>Array(g[2]).fill(true))
function entries(){return groups.map((g,i)=>{let n=denied28(i)||scope&&i>1?0:mode===2?custom[i].filter(Boolean).length:mode===1&&![0,2,3].includes(i)?0:g[2];return {i,n,mb:g[3]*n/g[2]}}).filter(e=>e.n)}
function info(){let items=entries(),size=items.reduce((a,o)=>a+o.mb,0),count=items.reduce((a,o)=>a+(o.i===4?0:o.n),0),apps=items.find(o=>o.i===4)?.n||0;let d={items,size,count,apps};d.secs=['pick','review'].includes(stage)&&count?Math.ceil(model26(d).finish):Math.ceil(size/(wire?62:32)+count*.006+1);return d}
const eta=v=>v>=60?Math.floor(v/60)+' phút '+(v%60?v%60+' giây':''):v+' giây'
function home(i){return `<div class=top><div class=brand>${logo()}MoveLook</div>${help()}</div><h1>Chuyển<br>dữ liệu<span class=dot>.</span></h1>${field()}${logo(true)}${btn(ic('up')+'Gửi','startPair(0)','hit give')}${btn(ic('down')+'Nhận','startPair(1)','hit receive')}`}
function startPair(k){if(stage==='home')init25(k)}
const nav22=(t,back="askCancel()")=>`<div class=top>${circ('back',back,'Quay lại')}<span>${t}</span>${help()}</div>`
const mid=(title,p,art='')=>`<div class=mid>${art}<h1>${title}</h1><p>${p}</p></div>`
function picker(d){
 let labels=['Chuyển hết','Cơ bản','Tùy chọn']
 let sub=[scope?'Ảnh và video':'Tất cả mục có thể chuyển',scope?'Chỉ ảnh':[0,2,3].filter(i=>!denied28(i)).map(i=>groups[i][1]).join(' · ')||'Không có dữ liệu','Chọn từng mục']
 return nav22('Máy nhận')+'<h1>Chọn dữ liệu</h1><div class=total>'+mb(d.size)+'</div><p>'+fmt(d.count)+' mục · Khoảng '+eta(d.secs)+'</p>'+blockedLink25()+'<div class=pad></div>'+labels.map((l,i)=>btn('<span>'+l+'<small>'+sub[i]+'</small></span>'+(i===2?ic('next'):'<i class=tick>'+(mode===i?ic('check',16):'')+'</i>'),'choose('+i+')','choice '+(i===mode?'active':''))).join('')+'<div class=pad></div>'+foot((d.count||d.apps)?btn('Tiếp tục',go('review')):btn('Chọn dữ liệu khác',go('custom')))
}
const tick=k=>'<i class=tick>'+(k?ic('check',15):'')+'</i>'
function choose(k){mode=k;if(k===2){tab25=0;return show('custom')};let old=$('#b .active .tick')?.getBoundingClientRect();render(false);let n=$('#b .active .tick');if(old&&n)anim(n,[{translate:'0 '+(old.top-n.getBoundingClientRect().top)+'px'},{translate:'0 0'}],310)}
const limits25=[
 ['Màn hình chính','phone','Cần tự sắp xếp','MoveLook không đọc được vị trí từng biểu tượng trên máy gửi.','Giữ một ảnh chụp màn hình để sắp xếp lại.'],
 ['Widget','phone','Không tương thích','Widget phụ thuộc ứng dụng và trình khởi chạy trên máy nhận.','Cài lại ứng dụng rồi thêm widget trên máy nhận.'],
 ['Cài đặt hệ thống','file','Hệ thống quản lý','MoveLook không được ghi toàn bộ tùy chỉnh hệ thống của điện thoại khác.','Kiểm tra công cụ chuyển máy chính thức khi thiết lập thiết bị.'],
 ['Mạng và mật khẩu Wi-Fi','wifi','Dữ liệu được bảo vệ','MoveLook không đọc hay xuất mật khẩu đã lưu.','Dùng tính năng chia sẻ Wi-Fi của thiết bị nếu có.'],
 ['Tin nhắn SMS','file','Thiếu hỗ trợ hệ thống','Cặp thiết bị mẫu này không có luồng nhập tin nhắn được cấp phép.','Kiểm tra công cụ chuyển máy tích hợp của hệ điều hành.'],
 ['Nhật ký cuộc gọi','phone','Quyền hệ thống','Phiên này không có quyền nhập lịch sử cuộc gọi vào máy nhận.','Dùng tính năng khôi phục của thiết bị nếu được hỗ trợ.'],
 ['Dữ liệu trong ứng dụng','file','Vùng lưu trữ riêng','Ứng dụng khác quản lý nội dung, phiên đăng nhập và bản sao lưu của họ.','Dùng tính năng đồng bộ hoặc xuất dữ liệu trong ứng dụng đó.'],
 ['Thư mục bảo mật','file','Vùng lưu trữ riêng','Không thể rà soát nội dung bảo mật của máy gửi từ phiên này.','Kiểm tra phương thức xuất được hệ thống hỗ trợ trên máy gửi.'],
 ['Thiết bị Bluetooth','wifi','Cần ghép lại','Khóa ghép nối không chuyển qua phiên này.','Kết nối lại phụ kiện trên máy nhận.'],
 ['Báo thức','file','Không có đích ghi','Không thể ghi trực tiếp vào ứng dụng đồng hồ của máy nhận trong bản mẫu này.','Tạo lại các báo thức cần dùng trên máy nhận.'],
 ['eSIM','phone','Nhà mạng quản lý','Hồ sơ eSIM không phải là tệp có thể sao chép.','Sử dụng quy trình chuyển eSIM của nhà mạng hoặc thiết bị.'],
 ['Mật khẩu và khóa đăng nhập','user','Dữ liệu được bảo vệ','Không đọc mật khẩu, mã xác thực hay phiên đăng nhập.','Dùng trình quản lý mật khẩu và xác minh trên máy nhận.'],
 ['Ứng dụng không có bản phù hợp','phone','Không tương thích','Không tìm được bản cài tương thích cho một ứng dụng mẫu trên máy nhận.','Kiểm tra cửa hàng ứng dụng chính thức.'],
 ['Video được bảo vệ','video','Nội dung có bản quyền','Tệp ngoại tuyến mẫu bị giới hạn bởi ứng dụng phát video.','Mở dịch vụ trên máy nhận để tải lại nếu giấy phép cho phép.']
]
let tab25=0,query25='',scroll25=0,focus25=null
const alert25='<i class=warnIcon25>'+ic('alert')+'</i>'
function locked25(j){
 let [name,icn,why]=compat26()[j]
 return '<div class=blocked25><button disabled aria-disabled=true><div class=kind23>'+ic(icn)+'</div><span>'+name+'<small>'+why+'</small></span></button>'+btn(alert25,'reason25('+j+')','explain25','Vì sao không thể chuyển '+name+'?')+'</div>'
}
function reason25(j){
 let [n,icon,why,reason,action]=compat26()[j]
 let body='<div class=review25><b>'+([1,2,8,9,10].includes(j)?'':alert25)+' '+why+'</b><p>'+reason+'</p></div><p>'+action+'</p>'
 if(!studio.hidden){$('#view24').insertAdjacentHTML('beforeend','<div class=why25><div class=panel><h2>'+n+'</h2>'+body+btn('Đã hiểu',"this.closest('.why25').remove()")+'</div></div>');return}
 focus25=document.activeElement;panel(n,body+btn('Đã hiểu','closePanel()'))
}
function unavailable25(){unavailable26()}
function counts25(){let a=info();return fmt(a.count)+' mục'+(a.apps?' · '+a.apps+' ứng dụng':'')+' · '+mb(a.size)}
function blockedLink25(){return btn(ic('phone')+'<span>Mục cần lưu ý</span>'+ic('next',17),'unavailable25()','blockedLink25')}
function changeTab25(i){tab25=i;scroll25=0;render(false)}
function keep25(){scroll25=$('#b .scroll')?.scrollTop||0}
function refresh25(){keep25();render(false);$('#b .scroll').scrollTop=scroll25}
function toggleGroup25(i){custom[i].fill(!custom[i].every(Boolean));refresh25()}
function openItems25(i){keep25();group=i;show('items')}
function returnItems25(){show('custom');$('#b .scroll').scrollTop=scroll25}
function eligibleRow25(i){
 if(denied28(i))return '<div class=blocked25><button disabled><span>'+groups[i][1]+'<small>Đã bỏ qua quyền truy cập</small></span></button>'+btn(ic('alert'),"panel('Thiếu quyền','<p>Bạn đã bỏ qua nhóm này. Quay lại màn hình đầu và chọn Gửi hoặc Nhận để cấp quyền.</p>')",'circle danger','Vì sao không chọn được?')+'</div>' 
 let [icon,name,n,size]=groups[i],num=custom[i].filter(Boolean).length
 let desc=fmt(num)+' / '+fmt(n)+(i===4?' · Tìm bản phù hợp':i===8?' · Chỉ tệp ảnh':'')
 return '<div class=selectRow25>'+btn('<div class=kind23>'+ic(icon)+'</div><span>'+name+'<small>'+desc+'</small></span>'+ic('next',16),'openItems25('+i+')','open25',name)+btn(num&&num<n?'<i class="tick minus25">'+ic('minus')+'</i>':tick(num===n),'toggleGroup25('+i+')','toggle25 '+(num===n?'active':''),'Chọn hoặc bỏ '+name)+'</div>'
}
function selectEvery25(){
 let yes=!(custom.every((a,i)=>denied28(i)||a.every(Boolean))&&chosen25.every(Boolean));custom.forEach((a,i)=>a.fill(!denied28(i)&&yes));chosen25.fill(yes);refresh25()
}
function customPage(d){
 const label=(t,i)=>btn(t,'changeTab25('+i+')',tab25===i?'on':'')
 let ok=tab25!==2,no=tab25!==1
 return nav22('Máy nhận',go('pick'))+'<h1>Tùy chọn</h1><div class=line25><p>'+counts25()+'</p>'+(tab25===2?'':btn(custom.every((a,i)=>denied28(i)||a.every(Boolean))&&chosen25.every(Boolean)?'Bỏ chọn hết':'Chọn tất cả','selectEvery25()','blue'))+'</div><div class=tabs25>'+label('Tất cả',0)+label('Có thể chuyển',1)+label('Cần lưu ý',2)+'</div><div class="scroll options25">'+(ok?[0,1,2,3,4].map(eligibleRow25).join(''):'')+(no?locked25(0):'')+(ok?[5,6,7,8,9].map(eligibleRow25).join('')+accountRows25():'')+(no?limits25.slice(1).map((o,i)=>locked25(i+1)).join(''):'')+'</div>'+foot((d.count||d.apps)?btn('Tiếp tục',go('review')):'Chọn ít nhất một nhóm dữ liệu dữ liệu')
}

function toggleAll(i){let y=$('#b .scroll')?.scrollTop||0;custom[i].fill(!custom[i].every(Boolean));render(false);$('#b .scroll').scrollTop=y;$('#b .page>.plain')?.focus({preventScroll:true})}
function itemName(i,j){return i===4?['Spotify','Zalo','YouTube','Gmail'][j]:['IMG_','VID_','Liên hệ ','Tài liệu ','Nhạc ','Ghi âm ','Ghi chú ','Hình nền ','Sự kiện '][i]+String(j+1).padStart(4,'0')+['.jpg','.mp4','','.pdf','','.mp3','.m4a','.txt','.jpg',''][i]}
function selectItem31(e,j){
 let a=custom[group];a[j]=!a[j]
 e.classList.toggle('active',a[j]);e.setAttribute('aria-pressed',String(a[j]))
 e.lastChild.innerHTML=a[j]?ic('check',22):''
 $('#b .page>.plain').textContent=a.every(Boolean)?'Bỏ chọn hết':'Chọn tất cả'
}
function items(){return nav22('Tùy chọn','returnItems25()')+'<h1>'+groups[group][1]+'</h1>'+btn(custom[group].every(Boolean)?'Bỏ chọn hết':'Chọn tất cả','toggleAll(group)','plain')+'<div class=scroll>'+(group===4?locked25(12):group===1?locked25(13):'')+custom[group].map((on,j)=>btn('<span>'+itemName(group,j)+'</span>'+tick(on),'selectItem31(this,'+j+')'
,'row '+(on?'active':''))).join('')+'</div>'+foot(btn('Xong','returnItems25()'))}
function summary(d){return d.items.map(o=>'<div class=row><div class=circle>'+ic(groups[o.i][0])+'</div><span>'+groups[o.i][1]+'<small>'+(o.i===4?'Đối chiếu · '+dest26(4):dest26(o.i))+'</small></span><b>'+fmt(o.n)+'</b></div>').join('')}
function controls(i){return foot(btn(ic(paused?'play':'pause')+(paused?'Tiếp tục':'Tạm dừng'),'pause22('+i+')','alt'),btn('Hủy','askCancel()','plain danger'))}
function files28(n,fromGroup=false){
 let f=job27.files[n]
 panel(groups[f.k][1],'<p>'+f.target+'</p><input style="width:100%;padding:12px;border:1px solid #b5cbe4;border-radius:14px;font:inherit" type=search aria-label="Tìm mục" placeholder="Tìm theo tên" oninput="filter28('+n+',this.value)"><div id=found28 style="max-height:44dvh;overflow:auto"></div>'+btn('Quay lại',fromGroup?'group29('+f.k+')':'receipt28()','alt'))
 filter28(n,'')
}
function filter28(n,q){
 let f=job27.files[n],ids=new Set(f.verified),list=f.ids.filter(id=>norm24(itemName(f.k,id)).includes(norm24(q)))
 $('#found28').innerHTML=list.map(id=>'<div class=row><span>'+itemName(f.k,id)+'<small>'+(ids.has(id)?'Đã kiểm tra':'Chưa lưu')+'</small></span></div>').join('')||'<p>Không tìm thấy mục phù hợp.</p>'
}
function receipt28(){panel('Chi tiết đã nhận',detailList27())}

let job27=null,lab27=false,offline27=false,wrong27=false,last27=null,stamp27=''
function demo27(lab){reset25();
 closePanel();show('home');lab27=lab;route26=lab?1:0;names=devices26[route26].slice();chosen25=[false,false];build26();show('sort')
}
function start27(){
 const [src,dst]=platform26(),files=[],apps=chosenApp26().map(id=>({id,name:itemName(4,id),size:[92,148,0,216][id],bytes:0,state:id===2?'check':'queue',time:0}))
 for(let r of plan26.rows){
 let k=r.key,paths=({0:['DCIM/Camera','Pictures/Screenshots'],1:['DCIM/Camera','Movies'],3:['Documents/Work','Download'],5:['Music'],6:['Recordings'],7:['Documents/Notes'],8:['Pictures/Wallpaper']})[k]||[dest26(k)]
 if(src==='iOS'&&k<2)paths=k?['Ảnh · Video']:['Ảnh · Thư viện','Ảnh · Ảnh màn hình']
 paths.forEach((path,j)=>{
 let ids=r.ids.filter(id=>id%paths.length===j)
 if(!ids.length)return
 let target=path
 if(src!==dst&&![2,9].includes(k))target=dst==='iOS'?(k<=1||k===8?dest26(k)+' / '+path.split('/').pop():'Tệp / '+path):k<=1?dest26(k)+'/iPhone':path
 files.push({k,path,target,ids,verified:[],unit:r.bytes/r.n,done:0,cost:0,tries:0,dup:ids.filter(x=>r.duplicates.includes(x)).length})
 })
 }
 let slots=apps.map(a=>['Trang '+(a.id<2?1:2),a.id<2?'Giải trí':'Google',a.id%2+1,a.id].join(' · '))
 job27={accounts:accounts25().slice(0,ack25),files,apps,slots,actual:[],lab:lab27,offline:offline27,bad:wrong27,fault:fail24,allow:lab27,layout:apps.length?'wait':'skip',wall:files.some(f=>f.k===8)?'wait':'skip',speed:8,age:0}
 last27=null;stamp27=''
}
const fixed27=f=>f.done===f.ids.length&&f.verified.length===f.ids.length&&f.verified.every((id,i)=>id===f.ids[i])&&f.actual===f.target
const ready27=a=>a.state==='ok'&&a.receipt===a.id
function issues27(j){
 let a=[]
 if(j.files.some(f=>!fixed27(f)))a.push('Chưa xác minh đủ tệp hoặc bản ghi')
 if(j.files.some(f=>f.path!==f.target))a.push('Khác hệ điều hành · Vị trí gốc đã thay đổi')
 if(j.apps.some(a=>!ready27(a)))a.push('Ứng dụng chưa được xác minh')
 if(j.layout!=='skip'&&(j.layout!=='ok'||JSON.stringify(j.actual)!==JSON.stringify(j.slots)))a.push(j.lab?'Sai vị trí biểu tượng':'Không đọc được bố cục màn hình chính')
 if(j.wall!=='skip'&&j.wall!=='ok')a.push('Đã lưu ảnh, chưa xác minh hình nền')
 return a
}
function tick27(t){
 let j=job27
 if(!j||stage!=='sort'||paused||document.hidden||locked!==null){last27=null;return}
 let dt=Math.min(.2,Math.max(0,(t-(last27??t))/1000))*j.speed;last27=t
 if(!dt)return
 j.age+=dt
 let f=j.files.find(f=>!fixed27(f)&&!f.err)
 if(f){
 f.cost+=dt
 let unit=f.unit/115+([2,9].includes(f.k)?.023:.011)
 while(f.cost>=unit&&f.done<f.ids.length){
 f.cost-=unit
 if(j.fault){j.fault=false;if(!autoRetry26)f.err='Chưa ghi được';else f.tries++;break}
 if(j.bad&&f.k===3){f.actual='Documents/Other';f.err='Sai thư mục';j.bad=false;break}
 f.actual=f.target;f.verified.push(f.ids[f.done]);f.done++
 }
 }
 let a=j.apps.find(a=>!ready27(a)&&a.state!=='denied'&&(a.state==='check'||j.allow&&(!j.offline||a.state==='install')))
 if(a){
 if(a.state==='queue')a.state='download'
 if(a.state==='download'){
 a.bytes=Math.min(a.size,a.bytes+dt*4)
 if(a.bytes>=a.size)a.state='install'
 }else{
 a.time+=dt
 if(a.state==='install'&&a.time>=6+a.size/38){a.state='check';a.time=0}
 else if(a.state==='check'&&a.time>=2){a.receipt=a.id;a.state='ok'}
 }
 }
 if(j.wall==='wait'&&j.files.filter(f=>f.k===8).every(fixed27))j.wall=j.lab?'ok':'unknown'
 if(j.layout==='wait'&&j.apps.every(ready27)){
 if(!j.lab)j.layout='unknown'
 else if((j.clock=(j.clock||0)+dt)>=2){
 j.clock=0;j.actual.push(j.slots[j.actual.length])
 if(j.actual.length===j.slots.length){if(j.missing)j.actual.pop();j.layout=j.missing?'error':'ok'}
 }
 }
 if(j.files.every(fixed27)&&j.apps.every(ready27)&&j.layout!=='wait'&&j.wall!=='wait'&&j.layout!=='error'){show('report');return}
 update27()
}
function block27(j){
 if(j.files.some(f=>f.err))return "Thử lưu lại"
 if(j.apps.some(a=>a.state==='denied'))return 'Thử cài lại'
 if(j.apps.some(a=>a.state==='queue')&&!j.allow)return 'Cài ứng dụng'
 if(j.offline&&j.apps.some(a=>['queue','download'].includes(a.state)))return 'Đang chờ mạng'
 if(j.layout==='error')return 'Xếp lại biểu tượng'
 return ''
}
function resolve27(){
 let j=job27
 if(j.files.some(f=>f.err))j.files.forEach(f=>{if(f.err)f.tries++;delete f.err})
 else if(j.apps.some(a=>a.state==='denied')){j.apps.forEach(a=>{if(a.state==='denied')a.state='queue'});return resolve27()}
 else if(!j.allow&&j.apps.some(a=>a.state==='queue')){return panel('Cài ứng dụng?', '<p>'+j.apps.filter(a=>a.state==='queue').map(a=>a.name).join(' · ')+'</p><p>Mô phỏng phản hồi từ cửa hàng. Máy thật có thể yêu cầu duyệt từng ứng dụng.</p>'+foot(btn('Cho phép · Mô phỏng','decision27(true)'),btn('Từ chối','decision27(false)','plain')))}
 else if(j.offline)j.offline=false
 else if(j.layout==='error'){j.layout='wait';j.missing=false}
 refresh27()
}
function decision27(ok){job27.allow=ok;if(!ok)job27.apps.forEach(a=>{if(a.state==='queue')a.state='denied'});refresh27()}
function refresh27(){closePanel();last27=null;save26(true);render(false)}
function data27(){
 let j=job27,f=j.files.find(f=>!fixed27(f)&&!f.err)||j.files.find(f=>f.err),a=j.apps.find(a=>!ready27(a)),n=j.files.reduce((s,f)=>s+f.done,0),m=j.apps.filter(ready27).length
 let lines=[]
 if(plan26.all)lines.push(['file','Dữ liệu',fmt(n)+' / '+fmt(plan26.all),f?f.err||f.target:'Đã kiểm tra nơi lưu',n/plan26.all])
 if(j.apps.length)lines.push(['apps','Ứng dụng',m+' / '+j.apps.length,a?a.name+' · '+state27(a):'Đã kiểm tra bản cài',m/j.apps.length])
 if(j.layout!=='skip')lines.push(['photo','Màn hình chính',j.lab?j.actual.length+' / '+j.slots.length:'',layout27(j),j.actual.length/j.slots.length])
 return lines
}
function layout27(j){return j.layout==='unknown'?'Cần xếp lại thủ công':j.layout==='error'?'Thiếu biểu tượng':j.layout==='ok'?'Đúng trang, thư mục và ô':j.apps.every(ready27)?'Đang kiểm tra':'Chờ cài đủ ứng dụng'}
function state27(a){return ({queue:job27.allow?'Chờ tải':'Chờ xác nhận',download:(job27.offline?'Chờ mạng · ':'')+Math.floor(a.bytes)+' / '+a.size+' MB',install:'Đang cài',check:'Đang kiểm tra',ok:'Đã kiểm tra',denied:'Đã từ chối'})[a.state]}
function sortScreen27(){
 let j=job27,b=block27(j);stamp27=b
 if(minimized26)return '<div class=mini26><div class=top>Thông báo · Mô phỏng</div><h1>09:41</h1>'+btn('<span>MoveLook · '+(b||'Đang sắp xếp')+'<small id=note27></small></span>','minimized26=false;render()','toast26')+'</div>'+foot(btn('Mở MoveLook','minimized26=false;render()'))
 return '<div class=top><span class=pill>'+names[1]+'</span>'+btn('Mô phỏng ×'+j.speed,'job27.speed=job27.speed===8?1:8;refresh27()','blue')+'</div><h1>Đang sắp xếp</h1><p>Có thể ngắt kết nối máy gửi.</p><div class="scroll tasks27"><div class=linking>'+logo()+'</div><div id=lines27></div></div>'+foot(b?btn(b==='Đang chờ mạng'?'Nối lại mạng · Mô phỏng':b,'resolve27()'):'',btn('Xem chi tiết','details27()','alt'),btn('Thu gọn','minimized26=true;render()','plain'))
}
function update27(){
 let j=job27;if(!j||stage!=='sort')return
 if(stamp27!==block27(j)){render(false);return}
 let lines=data27(),el=$('#lines27')
 if(el){
 let html=lines.map(([icn,name,v,s,p])=>'<div class=task27><b>'+name+'</b><strong>'+v+'</strong><div class=track><div style="transform:scaleX('+p+')"></div></div><small>'+s+'</small></div>').join('')
 let title=$('#b h1'),waiting=block27(j)&&j.files.every(f=>fixed27(f)||f.err)
 if(title)title.textContent=waiting?'Cần bạn hỗ trợ':'Đang sắp xếp'
 if(el.dataset.value!==html){el.dataset.value=html;el.innerHTML=html}
 }
 if($('#note27'))$('#note27').textContent=lines.map(x=>x[1]+' '+x[2]).join(' · ')
}
function detailList27(){
 let j=job27
 return j.files.map((f,n)=>btn('<span>'+groups[f.k][1]+(groups[f.k][1]===f.path?'':' · '+f.path)+'<small>'+(f.err?f.err+' · '+(f.actual||'Chưa ghi'):f.path===f.target?'Đúng vị trí':'→ '+f.target)+(f.dup?' · '+f.dup+' bản trùng':'')+(f.tries?' · '+f.tries+' lần thử lại':'')+'</small></span><b>'+fmt(f.done)+' / '+fmt(f.ids.length)+'</b>'+ic('next',16),'files28('+n+')','row')).join('')+j.apps.map(a=>'<div class=row><span>'+a.name+'<small>'+state27(a)+(j.lab&&j.actual.includes(j.slots[j.apps.indexOf(a)])?' · '+j.slots[j.apps.indexOf(a)].replace(/ · (\d+) · \d+$/, ' · Ô $1'):'')+'</small></span></div>').join('')+(j.layout==='skip'?'':'<div class=row><span>Màn hình chính<small>'+layout27(j)+'</small></span></div>')+(j.wall==='skip'?'':'<div class=row><span>Hình nền<small>'+({wait:'Đang chờ',ok:'Đã đối chiếu',unknown:'Chỉ lưu ảnh'})[j.wall]+'</small></span></div>')
}
function details27(){panel('Chi tiết · Đang tạm dừng','<div class=scroll>'+detailList27()+'</div>'+foot(btn('Tiếp tục','closePanel()'),block27(job27)?btn('Dừng và xem kết quả','show("report")','plain'):''))}
const help28=[
 ['Chụp từng trang màn hình chính trên máy gửi.','Trên máy nhận, nhấn giữ và kéo từng biểu tượng đến vị trí tương ứng.'],
 ['Cài ứng dụng đi kèm tiện ích.','Nhấn giữ vùng trống trên màn hình chính, tìm mục thêm tiện ích.','Chọn kích thước và đặt vào vị trí mong muốn.'],
 ['Trên máy gửi, ghi lại cỡ chữ, âm thanh, chế độ tập trung và giao diện đang dùng.','Mở Cài đặt trên máy nhận, tìm từng mục để áp dụng lại.'],
 ['Mở thông tin mạng trên máy đã kết nối.','Nếu có nút Chia sẻ, dùng tính năng đó với máy nhận. Nếu không, nhập mật khẩu trực tiếp trên máy nhận.'],
 ['Kiểm tra công cụ chuyển dữ liệu chính thức khi thiết lập máy nhận.','Nếu máy đã thiết lập xong, kiểm tra lựa chọn đồng bộ của nhà cung cấp. Không xóa máy chỉ để thử lại.'],
 ['Kiểm tra bản sao lưu do hệ điều hành hỗ trợ.','Nếu không có tùy chọn nhập, giữ lại lịch sử trên máy gửi.'],
 ['Mở ứng dụng trên máy gửi. Tìm Sao lưu, Đồng bộ hoặc Chuyển thiết bị.','Làm theo hướng dẫn riêng của ứng dụng. Kiểm tra nội dung trên máy nhận trước khi đăng xuất ở máy gửi.'],
 ['Mở vùng bảo mật bằng phương thức xác thực của thiết bị.','Chỉ dùng công cụ sao lưu hoặc chuyển được nhà sản xuất hỗ trợ. Không đưa tệp riêng tư vào thư mục công khai.'],
 ['Đưa phụ kiện vào chế độ ghép đôi.','Mở Bluetooth trên máy nhận, chọn đúng phụ kiện rồi xác nhận.'],
 ['Ghi lại giờ, các ngày lặp và âm báo.','Mở Đồng hồ trên máy nhận, tạo báo thức rồi kiểm tra lần đổ chuông tiếp theo.'],
 ['Kiểm tra nhà mạng có hỗ trợ chuyển eSIM trên cặp máy này không.','Dùng mục thêm eSIM hoặc liên hệ nhà mạng. Kiểm tra nghe gọi trước khi gỡ cấu hình cũ.'],
 ['Mở trình quản lý mật khẩu bạn đang sử dụng.','Đăng nhập trên máy nhận và xác thực bằng phương thức chính thức. Không gửi mật khẩu hoặc mã xác nhận qua MoveLook.'],
 ['Kiểm tra tên ứng dụng và nhà phát hành trong cửa hàng chính thức.','Nếu chưa hỗ trợ, tìm bản web chính thức hoặc xuất nội dung trên máy gửi.'],
 ['Mở dịch vụ đã cung cấp video.','Đăng nhập đúng tài khoản và kiểm tra nút tải xuống. Một số nội dung chỉ cho xem trực tuyến.']
]
function library28(){
 panel('Hướng dẫn chuyển thủ công','<p>Tra cứu theo nhu cầu. Các mục này không được tính là lỗi của phiên.</p>'+compat26().map(([name,icon,why],i)=>btn('<span>'+name+'<small>'+why+'</small></span>'+ic('next',18),'manual28('+i+')','row')).join(''))
}
function manual28(i){
 let [name,icon,why,reason]=compat26()[i]
 panel(name,'<p>'+reason+'</p><ol class=list28>'+help28[i].map(x=>'<li>'+x+'</li>').join('')+'</ol>'+btn('Xem hướng dẫn khác','library28()','alt'))
}

function tasks28(){
 let j=job27,a=[],ios=platform26()[1]==='iOS'
 function add(id,title,why,steps,kind='manual'){a.push({id,title,why,steps,kind})}
 let bad=j.files.filter(f=>!fixed27(f))
 if(bad.length)add('write','Lưu tiếp '+fmt(bad.reduce((s,f)=>s+f.ids.length-f.done,0))+' mục',bad.some(f=>f.err==='Sai thư mục')?'Có tệp được ghi sai thư mục.':'Một số mục chưa được ghi hoặc kiểm tra xong.',bad.map(f=>f.target+' · '+(f.err||'Đang chờ xử lý')).concat(['Kiểm tra bộ nhớ và quyền ghi. Tiếp tục để xử lý phần còn thiếu.']),'retry')
 let apps=j.apps.filter(a=>!ready27(a))
 if(apps.length)add('apps','Cài tiếp '+apps.length+' ứng dụng',apps.some(a=>a.state==='denied')?'Bạn chưa cho phép cài.':j.offline?'Cửa hàng đang mất kết nối.':'Chưa có kết quả cài đặt từ cửa hàng.',[apps.map(a=>a.name).join(', '),'Kết nối Internet, mở '+(ios?'App Store':'Google Play')+' và kiểm tra tài khoản.','Chọn đúng nhà phát triển. Mở ứng dụng sau khi cài và đăng nhập nếu cần.'],'retry')
 if(j.layout==='error')add('grid','Xếp lại biểu tượng','Thiếu biểu tượng ở vị trí đã lưu.',['Kiểm tra ứng dụng đã cài.','Tiếp tục để xếp lại ô còn thiếu.'],'retry')
 else if(j.layout==='unknown')add('home','Sắp xếp màn hình chính','MoveLook không đọc được vị trí từng biểu tượng trên hai máy.',['Chụp từng trang màn hình chính trên máy gửi để đối chiếu.',ios?'Trên iPhone, nhấn giữ vùng trống đến khi biểu tượng rung.':'Trên máy nhận, nhấn giữ một biểu tượng.','Kéo biểu tượng sang đúng trang. Kéo hai biểu tượng chồng lên nhau để tạo thư mục.','Thêm lại tiện ích sau khi cài ứng dụng liên quan.'])
 if(j.wall==='unknown')add('wall','Đặt lại hình nền','Ảnh đã lưu. MoveLook chưa xác nhận được hình nền đang dùng.',[ios?'Mở Ảnh, tìm ảnh trong album vừa nhận.':'Mở Bộ sưu tập và chọn ảnh trong Pictures/Wallpaper.',ios?'Chọn Chia sẻ → Dùng làm hình nền.':'Chọn menu của ảnh → Đặt làm hình nền nếu có.','Chọn màn hình chính hoặc màn hình khóa rồi kiểm tra kết quả.'])
 for(let acct of j.accounts||[])add('account'+acct,'Đăng nhập '+acct.split(' · ')[0],'Xác nhận trên máy gửi không đăng nhập thay bạn trên máy nhận.',['Mở '+acct.split(' · ')[1]+' trên máy nhận.','Chọn thêm tài khoản, đăng nhập qua nhà cung cấp rồi xác nhận nếu được yêu cầu.','Kiểm tra thư mới trước khi gỡ tài khoản trên máy gửi.'])
 for(let key of Object.keys(map28))if(skip28(key))add(key,rights25[0].find(r=>r[0]===key)[1],'Bạn đã bỏ qua quyền truy cập trong phiên này.',['Mở Cài đặt của MoveLook trên '+grants25.map((g,i)=>g[key]==='skip'?names[i]:'').filter(Boolean).join(' và ')+'.','Cho phép truy cập hoặc chọn lại thư mục.','Tạo phiên mới, vào Tùy chọn và chỉ chọn nhóm còn thiếu.'],'skip')
 let moved=j.files.filter(f=>f.target!==f.path&&f.done)
 if(moved.length)add('moved','Nơi lưu trên '+names[1],'Hai hệ điều hành tổ chức thư viện khác nhau. Các mục dưới đây đã được lưu ở vị trí tương ứng.',moved.map(f=>f.path+' → '+f.target+' · '+fmt(f.done)),'info')
 return a
}
function read28(n){
 let j=job27,a=tasks28()[n],done=j.notes?.includes(a.id)
 panel(a.title,'<p>'+a.why+'</p><ol class=list28>'+a.steps.map(s=>'<li>'+s+'</li>').join('')+'</ol>'+foot(a.kind==='retry'?btn('Tiếp tục xử lý','show("sort")'):a.kind==='manual'?btn(done?'Đánh dấu cần làm':'Tôi đã làm xong','note28('+n+')'):btn('Đóng','closePanel()'),btn('Quay lại','follow29()','plain'),a.kind==='manual'?'<small>Ghi chú của bạn. MoveLook không tự xác minh bước này.</small>':''))
}
function note28(n){
 let id=tasks28()[n].id,j=job27;j.notes??=[]
 if(j.notes.includes(id))j.notes=j.notes.filter(x=>x!==id);else j.notes.push(id)
 refresh27();follow29()
}
function summary29(){
 const j=job27
 const rows=plan26.rows.map(r=>{
  const old=new Set(r.duplicates),files=j.files.filter(f=>f.k===r.key)
  let saved=0,existing=0,size=0
  let expected=new Set(r.ids),seen=new Set();for(let f of files){if(f.actual!==f.target)continue;let allowed=new Set(f.ids);for(let id of f.verified){if(seen.has(id)||!allowed.has(id)||!expected.has(id))continue;seen.add(id)
   if(old.has(id))existing++
   else {saved++;size+=f.unit}}
  }
  return {k:r.key,n:r.ids.length,saved,existing,size,ok:saved+existing}
 })
 let sum=k=>rows.reduce((total,r)=>total+r[k],0)
 const chosen=new Set(chosenApp26()),m=new Set(j.apps.filter(a=>ready27(a)&&chosen.has(a.id)).map(a=>a.id)).size,ok=sum('ok')
 return {rows,saved:sum('saved'),existing:sum('existing'),size:sum('size'),ok,m,complete:ok===plan26.all&&m===chosen.size&&m===j.apps.length&&j.files.every(fixed27)}
}
function group29(k){
 let j=job27
 if(k===4)return panel('Ứng dụng',j.apps.map(a=>'<div class=row><span>'+a.name+'<small>'+(ready27(a)?a.id===2?'Đã có trên máy':'Đã cài đặt':state27(a))+'</small></span>'+ic(ready27(a)?'check':'phone')+'</div>').join('')+'<p>Trạng thái cài đặt không bao gồm dữ liệu riêng và phiên đăng nhập.</p>'+btn('Đóng','closePanel()'))
 let r=summary29().rows.find(r=>r.k===k)
 panel(groups[k][1],'<p>'+fmt(r.saved)+' mới · '+fmt(r.existing)+' đã có'+(r.ok<r.n?' · '+fmt(r.n-r.ok)+' chưa lưu':'')+'</p>'+j.files.map((f,n)=>f.k!==k?'':btn('<span>'+f.target+'<small>'+(f.err|| (f.path===f.target?'Giữ vị trí gốc':'Từ '+f.path))+'</small></span><b>'+fmt(f.done)+' / '+fmt(f.ids.length)+'</b>'+ic('next',16),'files28('+n+',true)','row')).join('')+btn('Đóng','closePanel()'))
}
function follow29(){
 const a=tasks28(),done=x=>job27.notes?.includes(x.id)
 let pending=a.filter(x=>x.kind!=='info'&&!done(x)),rest=a.filter(x=>!pending.includes(x))
 const rows=l=>l.map(x=>btn('<span>'+x.title+'<small>'+(done(x)?'Bạn đã đánh dấu xong':x.why)+'</small></span>'+ic('next',18),'read28('+a.indexOf(x)+')','row guide28')).join('')
 panel(pending.length?'Việc cần làm':'Thông tin thêm',(pending.length?rows(pending):'')+(rest.length?(pending.length?'<h3>Thông tin thêm</h3>':'')+rows(rest):'')+btn('Hướng dẫn chuyển thủ công','library28()','alt')+'<p>Giữ dữ liệu trên máy gửi đến khi kiểm tra xong.</p>'+btn('Về báo cáo','closePanel()','plain'))
}
const tint30=['#438df7','#2356c9','#158977','#7c72da','#2972af','#7567bb','#138f98','#5178ac','#4489ac','#21879a']
function amount30(size){return size>0&&size<.5?'< 1 MB':mb(size)}
function pieces30(s){
 let sorted=s.rows.filter(r=>r.size>0).sort((a,b)=>b.size-a.size)
 let parts=sorted.slice(0,3).map(r=>({label:groups[r.k][1],size:r.size,ink:tint30[r.k]}))
 if(sorted.length>3)parts.push({label:'Khác',size:sorted.slice(3).reduce((n,r)=>n+r.size,0),ink:'#a7c8e9'})
 return parts
}
function sizes30(){
 let s=summary29()
 panel('Dung lượng đã lưu', '<p>'+amount30(s.size)+' mới · Không tính mục đã có và ứng dụng tải từ cửa hàng.</p>'+s.rows.filter(r=>r.size>0).sort((a,b)=>b.size-a.size).map(r=>btn('<span>'+groups[r.k][1]+'<small>'+fmt(r.saved)+' mục mới</small></span><b>'+amount30(r.size)+'</b>'+ic('next',16),'group29('+r.k+')','row')).join('')+btn('Về báo cáo','closePanel()','alt'))
}
function bar30(s){
 if(!s.size)return ''
 let parts=pieces30(s)
 return btn('<div class=bar30>'+parts.map(x=>'<i style="background:'+x.ink+';flex:'+x.size+'"></i>').join('')+'</div><div class=legend30>'+parts.map(x=>'<span><i style="background:'+x.ink+'"></i>'+x.label+'</span>').join('')+'</div>','sizes30()','storage30','Xem dung lượng đã lưu theo nhóm')
}
function resize30(){
 let el=$('#b .main29')
 if(!el||!el.clientHeight)return
 let rows=[...el.querySelectorAll('.line29')],expand=el.querySelector('.all30')
 if(el.classList.contains('full30'))return
 let scroll=el.scrollTop
 rows.forEach(e=>{e.hidden=false;e.style.removeProperty('min-height')})
 let bottom=el.getBoundingClientRect().top+el.clientHeight-2
 let fit=rows.filter(e=>e.getBoundingClientRect().bottom+scroll<=bottom).length
 fit=Math.max(1,fit)
 rows.forEach((e,i)=>e.hidden=i>=fit)
 if(fit<rows.length){
  const extra=Math.max(0,bottom-rows[fit-1].getBoundingClientRect().bottom-scroll-6)
  const heights=rows.slice(0,fit).map(e=>e.getBoundingClientRect().height)
  rows.slice(0,fit).forEach((e,k)=>e.style.minHeight=(heights[k]+Math.min(12,extra/fit))+'px')
 }
 expand.hidden=fit>=rows.length
 expand.textContent='Tất cả ('+rows.length+')'
}
function expand30(){
 let el=$('#b .main29'),open=el.classList.toggle('full30'),bt=el.querySelector('.all30')
 bt.setAttribute('aria-expanded',String(open))
 if(open){
  el.querySelectorAll('.line29').forEach(e=>{e.hidden=false;e.style.removeProperty('min-height')})
  bt.textContent='Thu gọn'
  el.scrollTo({top:el.querySelector('.items29').getBoundingClientRect().top-el.getBoundingClientRect().top+el.scrollTop,behavior:rm.matches?'instant':'smooth'})
 }else{el.scrollTop=0;resize30()}
}
function report27(){
 let j=job27,s=summary29(),pending=tasks28().filter(x=>x.kind!=='info'&&!j.notes?.includes(x.id)).length
 let h=s.complete?'Đã nhận dữ liệu':s.ok||s.m?'Đã nhận một phần':'Chưa nhận được dữ liệu'
 if(!plan26.all)h=s.complete?'Ứng dụng đã sẵn sàng':'Đang chờ cài đặt'
 if(minimized26)return '<div class=mini26><div class=top>Thông báo · Mô phỏng</div><h1>09:41</h1>'+btn('<span>MoveLook<small>'+h+' · Xem báo cáo</small></span>','minimized26=false;render()','toast26')+'</div>'
 let duration=eta(Math.ceil(plan26.checked+j.age)).trim()
 let rows=s.rows.slice()
 if(j.apps.length)rows.push({k:4,ok:s.m,n:j.apps.length})
 rows.sort((a,b)=>Number(b.ok<b.n)-Number(a.ok<a.n)||a.k-b.k)
 let line=r=>{
  let k=r.k,good=r.ok===r.n
  let title=k===8?'Ảnh nền':k===7?'Ghi chú':groups[k][1],detail=!good?(k===4?'Chờ cài':'Chưa đủ'):k===4?'Đã cài':r.saved?amount30(r.size):'Có sẵn'
  return btn('<i style="--ink:'+tint30[k]+'">'+ic(groups[k][0],18)+'</i><span>'+title+'</span><small>'+detail+'</small><b class="'+(good?'':'left29')+'">'+fmt(r.ok)+(good?'':' / '+fmt(r.n))+'</b>'+ic('next',15),'group29('+k+')','line29')
 }
 let metrics=plan26.all?[[amount30(s.size),'Đã lưu mới'],[fmt(s.saved),'Mục mới'],[fmt(s.existing),'Đã có sẵn']]:[[s.m+' / '+j.apps.length,'Ứng dụng đã cài']]
 let stats='<div class=stats29>'+metrics.map(([n,label])=>'<div><strong>'+n+'</strong><small>'+label+'</small></div>').join('')+'</div>'
 let status='<div class="mark29 '+(s.complete?'':'part29')+'">'+(s.complete?ic('check',30):ic('alert',30))+'</div><h1 aria-live=polite>'+h+'</h1><p>Từ '+names[0]+' · '+duration+'</p>'
 let heading=plan26.all?fmt(s.ok)+(s.ok!==plan26.all?' / '+fmt(plan26.all):'')+' mục đã kiểm tra':'Ứng dụng'
 let list='<div class=items29><div class=group30><h3>'+heading+'</h3><button class=all30 aria-expanded=false onclick="expand30()">Tất cả</button></div>'+rows.map(line).join('')+'</div>'
 let extra=btn('<span>'+(pending?'Việc cần làm':'Thông tin thêm')+'</span>'+(pending?'<b>'+pending+'</b>':'')+ic('next',16),'follow29()','more29')
 return '<div class="top top30"><span>Báo cáo</span>'+btn('Chi tiết','receipt28()','blue')+'</div><div class="scroll main29">'+status+stats+bar30(s)+list+'</div>'+foot(extra,block27(j)?btn('Tiếp tục xử lý','show("sort")')+btn('Đóng báo cáo','end28()','plain'):btn('Xong','end28()'))
}
function end28(){
 save26(true)
 try{let saved=load31('movelook31');if(saved?.stage!=='report')throw Error();sessionStorage.setItem('previous31',JSON.stringify(saved))}catch{return panel('Không lưu được báo cáo','<p>Bạn có thể xem lại ngay hoặc đóng mà không lưu phiên này.</p>'+foot(btn('Xem lại','closePanel()'),btn('Đóng không lưu',go('home'),'plain')))}
 show('home')
}
function previous28(){
 let d=load31('previous31');if(!d||d.stage!=='report')return invalid31();d=JSON.stringify(d)
 try{sessionStorage.setItem('movelook31',d)}catch{return invalid31()}resumeSaved26()
}
function has28(){try{return load31('previous31')?.stage==='report'}catch{return false}}
function sample28(){
 reset25();demo27(false);job27.allow=true;job27.accounts=[acc25[0]];job27.offline=false;job27.bad=false;job27.fault=false
 let t=0;for(let i=0;i<400&&stage==='sort';i++)tick27(t+=200)
}

function screen(i){
 if(stage==='sort'&&i)return sortScreen27()
 if(stage==='report'&&i&&job27)return report27()
 if(stage==='access')return permission25(i);let extra=accountScreen25(i)||prepare24(i,info());if(extra)return extra;const d=info(),peer=names[1-i],tag='<div class=top><span class=pill>'+peer+'</span>'+help()+'</div>'
 if(stage==='home')return home(i)
 if(stage==='pair')return nav22(i?'Máy nhận':'Máy gửi',go('home'))+mid(i?'Quét mã QR':'Gửi dữ liệu',i?'Chạm vào mã để thử quét':'Dùng máy nhận quét mã này',btn(qr,"connect(false)",'code '+(i?'reader':''),'Mô phỏng quét mã'))+foot(btn(ic('usb')+'Dùng cáp USB','connect(true)','alt'))
 if(stage==='cable')return nav22('USB',go('home'))+mid('Nối hai máy','Dùng cáp truyền dữ liệu và mở khóa hai máy.',ic('usb',56))+foot(btn('Đã nối cáp',go('link')),btn('Dùng mã QR','init25(role)','plain'))
 if(stage==='link')return mid('Đang kết nối với',peer,'<div class=linking>'+logo()+'</div>')+foot(btn('Hủy',go('home'),'plain'))
 if(stage==='lost')return mid('Mất kết nối','Đã lưu tiến độ '+Math.floor(progress*100)+'%.',ic('wifi',60))+foot(btn('Kết nối lại','restore()'),btn('Hủy','askCancel()','plain'))
 if(i===0&&['scan','pick','custom','items','review'].includes(stage))return mid(paused?'Đã tạm dừng':'Đã kết nối với',peer,'<div class=linking>'+logo()+'</div>')+(stage==='scan'?controls(i):foot(btn('Hủy','askCancel()','plain')))
 if(stage==='pick')return picker(d)
 if(stage==='custom')return customPage(d)
 if(stage==='items')return items()
 if(stage==='review')return nav22('Máy nhận',go(mode===2?'custom':'pick'))+'<h1>Trước khi chuyển</h1><p>'+(d.count?fmt(d.count)+' mục · '+mb(d.size)+' · Khoảng '+eta(d.secs):d.apps+' ứng dụng')+'</p><div class=scroll>'+(Object.keys(map28).some(skip28)?'<p>Đã bỏ qua vì thiếu quyền · '+groups.filter((x,i)=>denied28(i)).map(x=>x[1]).join(', ')+'</p>':'')+'<p>'+(platform26()[0]!==platform26()[1]?'Một số thư mục sẽ đổi. ':'')+(d.apps?'Bạn cần duyệt cài ứng dụng và tự xếp lại biểu tượng. ':'')+(d.items.some(o=>o.i===8)?'Hình nền được lưu thành ảnh.':'')+'</p>'+previewPlan26(d)+blockedLink25()+accountReview25()+summary(d)+(d.apps||accounts25().length?'<p>Bạn có thể cần đăng nhập lại.</p>':'')+'</div>'+foot(btn('Bắt đầu chuyển','approve24()'))
 if(stage==='verify'||stage==='run'||(stage==='sort'&&i))return live26(i);
 if(!i&&['sort','end','report'].includes(stage))return mid('Đã gửi xong', (plan26?.total?mb(plan26.total)+' đến '+names[1]+'<br>':'')+'Có thể ngắt kết nối.','<div class=done>'+ic('check')+'</div>')+foot(btn('Xong','finishSend()'))
 if(stage==='report'||stage==='end')return mid('Chưa có kết quả','Hãy bắt đầu phiên chuyển dữ liệu.',logo())+foot(btn('Về trang đầu',go('home')))
 let sort=stage==='sort'
 return (sort?'<div class=top><span>Máy nhận</span>'+help()+'</div>':tag)+'<h1>'+(paused?'Đã tạm dừng':stage==='scan'?'Đang tìm dữ liệu':sort?'Đang sắp xếp':i?'Đang nhận':'Đang gửi')+'</h1><div class=number><span>0</span><i>%</i></div><p class=eta></p>'+field()+'<div class=measure><div class=row><b></b><span style="text-align:right"></span></div><div class=track><div></div></div><small></small></div>'+(sort?foot(btn('Xem thông báo',"entry('N06')",'alt')):controls(i))
}
function finishSend(){role=1;document.body.dataset.role=1;$('#a').innerHTML='<div class=page>'+mid('Đã gửi xong','Máy nhận đang xử lý độc lập.')+'</div>';sent=true;tools();save26(true)}
let sent=false
function tools(){ $('#tools').innerHTML=btn(ic('redo',18)+'<span>Làm lại</span>',go('home'),'reset24','Làm lại')+btn(ic('swap',18)+(stage==='home'?'Bản thử':role?'Máy nhận':'Máy gửi'),"swap22()",'swap')+btn(ic('menu',18)+'190 mục','catalog()')+btn('Luồng','guide24()','flowbtn')+(['run','sort','verify'].includes(stage)?btn(ic('down',17),'minimized26=!minimized26;role=1;render()','shrink26','Thu gọn tiến độ'):'')+btn('•••','settings()','','Tình huống')}
function swap22(){if(stage==='home')return settings();role=1-role;document.body.dataset.role=role;tools()}
function connect(v){if(v)return cable25();wire=false;if(check25())show('link')}
function anim(e,frames,t,delay=0){if(!rm.matches&&e)e.animate(frames,{duration:t,delay,fill:'backwards',easing:'cubic-bezier(.2,.77,.22,1)'})}
function render(motion=true){
 document.body.dataset.role=role;tools()
 for(let i=0;i<2;i++){
 let el=$(i?'#b':'#a');if(!i&&sent){if(!el.textContent.includes('xử lý độc lập'))el.innerHTML='<div class=page>'+mid('Đã gửi xong','Máy nhận đang xử lý độc lập.')+'</div>';continue}
 if(!i&&['report','partial24','retry24','partialEnd'].includes(stage)&&el.querySelector('.done'))continue;let html=screen(i)
 let same=!i&&['pick','custom','items','review'].includes(stage)&&el.querySelector('.linking')&&el.querySelector('h1').textContent==='Đã kết nối với'&&!el.querySelector('.alt')
 if(same)continue
 el.innerHTML='<div class="page '+(stage==='home'?'home':html.includes('class=number')?'work':'')+'">'+html+'</div>'
 if(stage!=='home'&&motion){
 let page=el.firstElementChild
 anim(page,[{opacity:.28,translate:'0 10px'},{opacity:1,translate:'0 0'}],300)
 page.querySelectorAll('.choice,.measure,.foot,.scroll>.row,.item23').forEach((e,k)=>{if(k<8)anim(e,[{opacity:0,translate:'0 14px'},{opacity:1,translate:'0 0'}],360,55+45*k)})
 }
 }
for(let t of all('main .tick')){const b=t.closest('button');if(b){if(b.matches('.toggle25')){b.setAttribute('role','checkbox');b.setAttribute('aria-checked',t.classList.contains('minus25')?'mixed':String(!!t.firstElementChild))}else b.setAttribute('aria-pressed',String(!!t.firstElementChild))}}
 if(stage==="report")resize30()
 for(const scroll of all('main .page>.scroll:not(.main29)')){
  function fade(){scroll.classList.toggle('fade30',scroll.scrollTop+scroll.clientHeight<scroll.scrollHeight-2)}
  scroll.onscroll=fade;requestAnimationFrame(fade)
 }
 lastUI26=-1;update27();paint(now());draw26(now(),true)
}
function show(v){if(v==='home'){for(let g of grants25)for(let k in g)if(g[k]==='ask'||g[k]==='settings')g[k]='block';job27=null;lab27=false;plan26=null;minimized26=false;result26={};try{sessionStorage.removeItem('movelook31')}catch{}}if(['link','run'].includes(v)&&!check25())return;if(v==='run'&&accounts25().length>ack25)return askAccounts25();
 if(locked!==null)closePanel()
 if(v==='home'){tab25=0;ack25=0;chosen25=[true,true];scope=0;role=0;sent=false;mode=0;wire=false;custom.forEach(a=>a.fill(true))}
 if(v==='auth25')role=0;if(v==='rejected25')role=1
 if(['camera','noCam','short','denied24','notify24','partial24','partialEnd','retry24','scan','pick','run','sort','end','report'].includes(v))role=1
 if(v==='run'){build26();if(!plan26.queue.length)v='verify'}
 if(['sort','verify'].includes(v)&&!plan26)build26()
 if(!['run','verify','sort','report'].includes(v))minimized26=false
 if($('#liveQueue26')&&!['run','verify'].includes(v))closePanel()
 if(v==='sort'&&!job27)start27();last27=null;stage=v;started=now();progress=0;paused=false;render();save26(true)
}
function pause22(){paused=!paused;if(!paused)started=now()-progress*duration();render(false)}
function lose(){disconnect=[stage,progress,paused];show('lost');progress=disconnect[1];render(false);save26(true)}
function restore(){[stage,progress,paused]=disconnect;started=now()-progress*duration();render();save26(true)}
function duration(){return ({retry24:1450,link:1600,scan:5800,run:plan26?Math.max(3400,Math.min(18500,plan26.net*38)):12600,verify:plan26?Math.max(950,(plan26.checked-plan26.net)*50):950})[stage]||0}
const next={retry24:'report',link:'scan',scan:'pick',run:'verify',verify:'sort'}
function paint(t){
 let m=t-started,still=rm.matches
 if(stage==='home'){
 let v=still?2000:m
 for(let el of all('.home')){
  if(el.dataset.ready)continue
  let board=el.querySelector('.board')
  for(let k=0;k<2;k++){
   let d=k?1:-1,a=ease((v-k*48)/510),u=ease((v-705-k*35)/785),b=Math.sin(u*Math.PI),x=195+d*(41+(1-a)*215+51*u+14*b),y=371+d*(32-4*u+52*(1-a))+236*u-24*b
   let g=board.querySelector('[data-tile="'+k+'"]')
   g.setAttribute('transform','translate('+x+' '+y+') rotate('+(d*(1-a)*16)+') translate('+(-41*d)+' '+(-32*d)+')')
   board.querySelector('[data-cut="'+k+'"]').setAttribute('transform','translate('+(-d*(1-a+u)*180)+' 0)')
   let bt=el.querySelector(k?'.receive':'.give'),f=ease((v-1210-45*k)/315)
   bt.style.opacity=f;bt.style.translate='0 '+(10-10*f)+'px'
  }
  for(let [j,e] of [...el.querySelectorAll('.top,h1,.field')].entries()){let f=ease((v-870-j*70)/520);e.style.opacity=f;e.style.translate='0 '+(14-14*f)+'px'}
  if(v>1580)el.dataset.ready=1
 }
 }
 draw26(t,false);if(!['home','scan','run','sort','link','pick','custom','items','review','verify'].includes(stage))return;let d=stage==='scan'?info():null,p=progress
 if(stage==='scan')for(let e of all('.work')){if(!d.count){e.querySelector('.number span').textContent=Math.floor(progress*100);e.querySelector('.measure b').textContent='Ứng dụng';e.querySelector('.measure span').textContent=d.apps;e.querySelector('.eta').textContent='Đang tìm ứng dụng phù hợp';continue}
 let tx=stage==='run',list=d.items.filter(o=>o.i!==4),sum=tx?d.size:d.count,target=p*sum,n=0
 while(n<list.length-1&&target>=(tx?list[n].mb:list[n].n)){target-=tx?list[n].mb:list[n].n;n++}
 let o=list[n];if(!o)continue
 let f=cl(target/(tx?o.mb:o.n)),num=Math.floor(p*100)
 const put=(s,v)=>{let a=e.querySelector(s);if(a.textContent!==v)a.textContent=v}
 put('.number span',String(num));put('.eta',paused?'Tiến độ đã được giữ':tx?'Còn khoảng '+eta(Math.ceil(d.secs*(1-p))):stage==='scan'?'Đang đọc danh sách':'Đang lưu trên máy này')
 put('.measure b',groups[o.i][1]);put('.measure span',fmt(Math.floor(f*o.n))+' / '+fmt(o.n))
 put('.measure small',tx?mb(p*d.size)+' / '+mb(d.size):fmt(Math.floor(p*d.count))+' / '+fmt(d.count)+' mục')
 e.querySelector('.track div').style.transform='scaleX('+f+')'
 }
 all('.linking .mark').forEach(svg=>{for(let k=0;k<2;k++){let a=still||paused?0:Math.pow(Math.sin(m*Math.PI/1650),4),d=k?1:-1;svg.querySelector('[data-tile="'+k+'"]').setAttribute('transform','translate('+d*a*44+' '+d*a*15+')');svg.querySelector('[data-cut="'+k+'"]').setAttribute('transform','translate('+(-d*a*160)+' 0)')}})
 for(let el of all('.field')){
 let h=stage==='home',time=still?0:paused?progress*duration():m
 el.querySelectorAll('.parcel').forEach((g,k)=>{
 let phase=h?cl(((time+500)%6800-3900)/2500):0
 let u=still?k/3+.155:h?((k/3+.16+ease(phase))%1):((k/3+.16+time/5100)%1)
 let x=h?u*319+37:u*510-60,y=127-43*Math.sin((u-.45)*3.7)+10*Math.sin(u*7)+5*Math.sin(time/780+2*k)
 let scale=(h?[.72,1.11,.79][k]:.7+.21*Math.sin(u*Math.PI))*cl(Math.min(u,1-u)*8)
 g.setAttribute('transform','translate('+x+' '+y+') rotate('+((u-.5)*36)+') scale('+scale+')')
 })
 }
}
let last=-100
function loop(t){if(simTime===null&&stage==="sort")tick27(t);if(simTime===null&&locked===null&&!document.hidden){if(stage==='auth25'&&t-authClock25>=120000)answer25(request25,false,true);let d=duration();save26();if(d&&!paused){progress=cl((t-started)/d);if(t-started>d+240)show(stage==='sort'&&fail24&&plan26?.queue.length?(autoRetry26?'retry24':'partial24'):next[stage])}if((!paused&&t-last>15&&(!rm.matches||d))||t<started+100){paint(t);last=t}}requestAnimationFrame(loop)}
function panel(title,html){
 if(locked===null)locked=now()
 $('#overlay').innerHTML='<div class=modal><div role=dialog aria-modal=true class=panel><div class=top><h2>'+title+'</h2>'+circ('x','closePanel()','Đóng')+'</div>'+html+'</div></div>'
 anim($('.panel'),[{translate:'0 28px',opacity:.25},{translate:'0 0',opacity:1}],295)
 $('main').inert=true;$('#tools').inert=true;$('.panel button').focus({preventScroll:true})
}
function closePanel(){if(locked!==null)started+=now()-locked;locked=null;$('#overlay').innerHTML='';$('main').inert=false;$('#tools').inert=false;if(focus25?.isConnected)focus25.focus({preventScroll:true});focus25=null}
function askCancel(){panel('Hủy phiên này?','<p>Bản gốc vẫn ở máy gửi. Mục đã lưu trên máy nhận được giữ lại.</p>'+foot(btn('Quay lại','closePanel()'),btn('Hủy phiên',go('home'),'plain danger')))}
const rights25=[
 [['net','Kết nối gần','Ghép và truyền trực tiếp','wifi'],['media','Ảnh và video','Đọc thư viện được phép','photo'],['people','Danh bạ','Đọc liên hệ được phép','user'],['calendar','Lịch','Đọc sự kiện','file'],['docs','Tài liệu','Đọc thư mục đã cấp quyền','file'],['notify','Thông báo','Tiến độ và sự cố','bell']],
 [['cam','Camera','Quét mã trên máy gửi','video'],['net','Kết nối gần','Tìm máy gửi trên mạng','wifi'],['media','Ảnh và video','Lưu vào thư viện','photo'],['people','Danh bạ','Thêm liên hệ đã chọn','user'],['calendar','Lịch','Ghi sự kiện','file'],['docs','Tài liệu','Ghi vào thư mục được phép','file'],['notify','Thông báo','Tiến độ và kết quả','bell']]
]
let grants25=[{},{}],steps25=[null,null],return25=0,ack25=0,chosen25=[true,true],request25=0,batch25=[false,false],tested25=false,authClock25=0
const acc25=['Google · Gmail','Microsoft · Outlook']
function accounts25(){return acc25.filter((a,i)=>(mode===0||mode===2&&chosen25[i]))}
function need25(i){return rights25[i].filter(([k])=>!(wire&&['cam','net'].includes(k))&&!['ok','skip'].includes(grants25[i][k]))}
function reset25(){grants25=[{},{}];steps25=[null,null];batch25=[false,false];wire=false;tested25=false}
const map28={media:[0,1,8],people:[2],calendar:[9],docs:[3,5,6,7]}
const skip28=k=>grants25.some(g=>g[k]==='skip')
const denied28=i=>Object.entries(map28).some(([k,ids])=>ids.includes(i)&&skip28(k))
const reasons28=[
 {net:'Kết nối với máy nhận ở gần.',media:'Tìm ảnh và video để gửi.',people:'Đọc các liên hệ bạn muốn chuyển.',calendar:'Đọc các sự kiện để gửi.',docs:'Chọn thư mục có tệp cần gửi.',notify:'Báo khi gửi xong hoặc mất kết nối.'},
 {net:'Tìm máy gửi ở gần.',cam:'Quét mã QR trên máy gửi.',media:'Thêm ảnh và video vào thư viện.',people:'Thêm liên hệ vào danh bạ.',calendar:'Thêm sự kiện vào lịch.',docs:'Chọn thư mục để lưu tệp.',notify:'Báo khi cần bạn xử lý hoặc khi nhận xong.'}
]
function init25(k){
 return25=k;role=k;wire=false;steps25=[null,null];batch25=[true,true]
 for(let g of grants25)for(let key in g)if(g[key]==='skip'){if(g[key+'Blocked'])g[key]='block';else delete g[key]}
 begin28()
}
function begin28(){
 steps25=[0,1].map(i=>need25(i)[0]||null)
 if(!steps25[role])role=1-role
 if(!steps25.some(Boolean)){role=1;return show(wire?'cable':'pair')}
 show('access')
}
function permission25(i){
 let r=steps25[i],type=i?'Máy nhận':'Máy gửi'
 if(!r)return nav22(type,go('home'))+mid(!i&&!wire?'Gửi dữ liệu':'Đã sẵn sàng','Tiếp tục trên '+names[1-i]+'.',!i&&!wire?btn(qr,'switch25(1)','code','Xem máy nhận'):'<div class=done>'+ic('check')+'</div>')+foot(btn('Xem máy '+(i?'gửi':'nhận'),'switch25('+(1-i)+')','alt'))
 let [k,h,p,icon]=r,g=grants25[i][k],os=platform26()[i],blocked=g==='block',denied=blocked||g==='no',folder=k==='docs',setting=g==='settings'
 const act=v=>"decide25("+i+",'"+v+"')"
 let wrong={net:'Chưa thể kết nối không dây',cam:'Không thể quét mã',media:i?'Chưa thể lưu ảnh và video':'Chưa thể đọc ảnh và video',people:'Chưa thể chuyển danh bạ',calendar:'Chưa thể chuyển lịch',docs:'Chưa chọn thư mục',notify:'Thông báo đang tắt'}
 if(denied)return nav22(type,go('home'))+mid(wrong[k],blocked?'Mở Cài đặt, chọn MoveLook rồi bật quyền '+h.toLowerCase()+'.':k==='notify'?'Bạn vẫn có thể xem tiến độ trong MoveLook.':reasons28[i][k],'<div class=badge25>'+ic(icon,36)+'</div>')+foot(btn(blocked?'Mở Cài đặt':'Thử lại',act(blocked?'settings':'ask')),['net','cam'].includes(k)?btn('Dùng cáp USB','cable25()','alt'):btn(k==='notify'?'Tiếp tục không có thông báo':'Bỏ qua lần này',act('skip'),'alt'))
 let heading=setting?h:folder?'Chọn thư mục':({cam:'Cho phép MoveLook dùng camera?',net:'Cho phép MoveLook tìm thiết bị ở gần?',notify:'Cho phép MoveLook gửi thông báo?',people:'Cho phép MoveLook truy cập danh bạ?',calendar:'Cho phép MoveLook truy cập lịch?',media:i?'Cho phép MoveLook thêm ảnh và video?':'Cho phép MoveLook đọc ảnh và video?'})[k]
 let actions=btn(setting?'Bật quyền':folder?'Dùng thư mục này':'Cho phép',act('ok'),'osYes28')+btn(setting?'Quay lại':folder?'Hủy':'Không cho phép',act(setting?'block':'no'),'osNo28')
 return '<div class=wait28 inert>'+logo()+'<p>Đang chuẩn bị '+(i?'nhận':'gửi')+'</p></div><div class=shade28><section class=os28 role=dialog aria-label="'+h+'"><small>'+os+' · '+(setting?'Cài đặt':folder?'Trình chọn tệp':'Hệ thống')+' · Mô phỏng</small><h2>'+heading+'</h2><p>'+reasons28[i][k]+'</p>'+actions+'</section></div>'
}
function switch25(i){role=i;render(false)}
function decide25(i,flag){
 if(stage!=='access'||!steps25[i])return
 let k=steps25[i][0],g=grants25[i],old=g[k]
 if(flag==='no'&&k!=='docs'&&(platform26()[i]==='iOS'||old==='ask'))flag='block'
 if(flag==='skip')g[k+'Blocked']=old==='block';if(flag==='ok')delete g[k+'Blocked'];g[k]=flag;role=i
 if(!['ok','skip'].includes(flag))return render(false)
 if(flag==='skip'&&map28[k])for(let id of map28[k])custom[id].fill(false)
 steps25[i]=need25(i)[0]||null
 if(!steps25[i]&&steps25[1-i])role=1-i
 if(!steps25.some(Boolean)){role=1;show(wire?'cable':'pair');return}
 render(false)
}
function cable25(){wire=true;begin28()}
function check25(){if(!need25(0).length&&!need25(1).length)return true;begin28();return false}

function accountRows25(){return '<h3 class=label25>Tài khoản cần xác nhận</h3>'+acc25.map((a,i)=>btn('<span>'+a+'<small>Xác nhận trên máy gửi</small></span>'+tick(chosen25[i]),'chosen25['+i+']=!chosen25['+i+'];refresh25()','row '+(chosen25[i]?'active':''))).join('')}
function accountReview25(){
 let a=accounts25();return a.length?'<div class=review25><b>'+a.length+' tài khoản cần xác nhận</b><small>'+a.join(' • ')+'</small>'+btn('Thay đổi','editAccounts25()','plain')+'</div>':''
}
function editAccounts25(){if(mode!==2){chosen25=acc25.map(a=>accounts25().includes(a));custom.forEach((a,i)=>a.fill(!denied28(i)&&(mode===0||[0,2,3].includes(i))));mode=2}show('custom')}
function askAccounts25(){
 if(!check25())return
 if(stage!=='rejected25')ack25=0;request25++
 if(!accounts25().length)return show('run')
 authClock25=now();show('auth25')
}
function accountScreen25(i){
 let a=accounts25(),title=a[ack25]||'',tag='<div class=hint25>Minh họa · '+(ack25+1)+' / '+a.length+'</div>'
 if(stage==='rejected25')return !i?wait24('Đã dừng yêu cầu','Chưa chuyển dữ liệu.'):mid('Chưa xác nhận',title+' · '+(tested25?'Yêu cầu đã hết hạn.':'Máy gửi đã từ chối.'),ic('user',55))+foot(btn('Yêu cầu lại','askAccounts25()'),btn('Chọn lại tài khoản','editAccounts25()','alt'),btn('Hủy phiên','askCancel()','plain'))
 if(stage!=='auth25')return ''
 return i?tag+mid('Chờ máy gửi xác nhận',title+' trên '+names[0]+'. Chưa bắt đầu chuyển dữ liệu.','<div class=linking>'+logo()+'</div>')+foot(btn('Mở máy gửi','switch25(0)','alt'),btn('Hủy phiên','askCancel()','plain')):tag+mid('Xác nhận yêu cầu',title+' · Máy nhận '+names[1],'<div class=badge25>'+ic('user',38)+'</div>')+'<p class=hint25>Chỉ xác nhận yêu cầu của MoveLook. Máy nhận có thể cần đăng nhập lại.</p>'+foot(btn('Xác nhận','answer25('+request25+',true)'),btn('Từ chối','answer25('+request25+',false)','alt'))
}
function answer25(id,yes,expired=false){
 if(stage!=='auth25'||request25!==id)return;if(now()-authClock25>=120000)expired=true
 request25++;tested25=expired
 if(!yes||expired)return show('rejected25')
 ack25++
 if(ack25<accounts25().length){authClock25=now();role=0;render();return}
 if(check25())show('run')
}

let limited24=false,fail24=false
const wait24=(h,p)=>mid(h,p,'<div class=linking>'+logo()+'</div>')+foot(btn('Hủy','askCancel()','plain'))
function prepare24(i,d){

 if(stage==='short')return i?mid('Thiếu '+mb(d.size-2000),'Máy nhận còn 2 GB. Điều chỉnh lựa chọn hoặc giải phóng dung lượng.',ic('file',50))+foot(btn('Chọn lại',go('custom')),btn('Đã giải phóng · Mô phỏng',"limited24=false;show('review')",'alt')):wait24('Đã kết nối với',names[1])

 if(stage==='partial24'||stage==='retry24'||stage==='partialEnd')return !i?mid('Đã gửi xong','Có thể ngắt kết nối.','<div class=done>'+ic('check')+'</div>')+foot(btn('Xong','finishSend()')):stage==='retry24'?mid('Đang lưu lại','Chỉ xử lý mục còn thiếu.','<div class=linking>'+logo()+'</div>'):mid(stage==='partial24'?'Còn 1 mục chưa lưu':'Hoàn tất một phần','Đã lưu '+fmt(d.count-1)+' / '+fmt(d.count)+' mục. Một mục chưa ghi được vào bộ nhớ.',ic('file',54))+foot(stage==='partial24'?btn('Thử lưu lại',go('retry24'))+btn('Kết thúc',go('partialEnd'),'plain'):btn('Xong',go('home')))
 return ''
}
function approve24(){if(limited24&&info().size>2000){editAccounts25();show('short');return}askAccounts25()}
function settings(){
 const option=(t,k,v)=>btn('<span>'+t+'</span><b class=blue>'+(v?'Bật':'Tắt')+'</b>',k+'=!'+k+';settings()','row')
 panel('Thử tình huống','<p>'+names.join(' → ')+' · Dữ liệu mô phỏng</p>'+(stage==='home'?(has28()?btn('Kết quả lần trước','previous28()','row')+btn('Xóa kết quả lần trước','sessionStorage.removeItem("previous31");settings()','row'):'')+btn('Xem báo cáo mẫu','sample28()','row')+btn('Sắp xếp · Android sang iPhone','demo27(false)','row')+btn('Thử sắp xếp · Máy có quyền sắp xếp','demo27(true)','row')+btn('Đổi cặp máy · '+platform26().join(' → '),'changeRoute26()','row')+option('Bỏ qua bản trùng đã xác minh','duplicate26',duplicate26)+btn('Đặt lại quyền mẫu','reset25();closePanel()','row'):'')+
 (['run','scan'].includes(stage)?btn('Mất kết nối','closePanel();lose()','row'):'')+(stage==='sort'?option('Mất mạng cửa hàng','job27.offline',job27.offline)+option('Thiếu biểu tượng · Tích hợp','job27.missing',job27.missing):option('Mất mạng cửa hàng','offline27',offline27)+option('Sai thư mục tài liệu','wrong27',wrong27))+option('Chỉ còn 2 GB','limited24',limited24)+(stage==='auth25'?btn('Thử hết hạn','closePanel();answer25(request25,false,true)','row'):'')+(job27?option('Lỗi ghi một mục','job27.fault',job27.fault):option('Lỗi ghi một mục','fail24',fail24))+option('Tự thử lại khi có lỗi','autoRetry26',autoRetry26)+btn('Luồng xử lý và tính năng','guide24()','row')+btn('Cài đặt và hỗ trợ',"entry('F03')",'row'))
}
function guide24(){walkIndex=-1;
 panel('Luồng xử lý','<p>Chọn một bước để xem màn hình mẫu và những nhánh liên quan.</p>'+flows24.map((a,i)=>btn('<span>'+a[0]+'<small>'+a[1].join(' → ')+'</small></span>'+ic('next'),'walk24('+i+',0)','row')).join('')+btn('Khả năng chuyển',"entry('X08')",'alt'))
}
let walkIndex=-1,walkPos=0
function walk24(i,n){walkIndex=i;walkPos=n;entry(flows24[i][1][n]);$('#info24').scrollTop=0}
const ids=Object.keys(cards), trail=[], saved24={},studio=$('#studio')
const listdata={
 P12:'Documents|Download|Bản ghi',P23:'Trên iPhone|Downloads|Tài liệu',
 P16:'An Bình|Hoàng Anh|Minh Hà|Thảo Vy',U01:'Kết nối gần|Ảnh và video|Danh bạ|Lịch|Tài liệu|Thông báo',U02:'Camera|Kết nối gần|Ảnh và video|Danh bạ|Lịch|Tài liệu|Thông báo',
 D05:'Spotify|Zalo|YouTube|Gmail',D08:'Bố cục màn hình|Tài khoản đăng nhập|Cài đặt hệ thống',D10:'Cần 12,66 GB|Còn trống 11,26 GB',D11:'VID_12 · 842 MB|VID_15 · 548 MB|VID_18 · 410 MB',
 D12:'Ảnh · 34|Tài liệu · 2',D13:'Đã có · Lịch trình.pdf|Bản mới · Lịch trình (1).pdf',
 D14:'Hình nền · Chỉ tệp ảnh|Widget · Không hỗ trợ|Ứng dụng · Kiểm tra cửa hàng',
 R03:'Spotify|Zalo|YouTube|Gmail',R04:'Đã lưu · 2.365 mục|Cần kiểm tra · 2 mục',R06:'Ảnh và video · 1.522|Danh bạ · 800|Tài liệu · 45',R08:'Báo giá.pdf · Thiếu quyền|Chuyến đi.mov · Thiếu quyền',R11:'Kiểm tra ảnh và tệp|Cài ứng dụng|Đăng nhập',
 L01:'Camera · 1.028|Ảnh chụp màn hình · 204|Đã tải về · 248',L05:'VID_0072.MOV · 842 MB|VID_0059.MOV · 548 MB|VID_0044.MOV · 410 MB|VID_0027.MOV · 84 MB',
 L07:'An Bình|Hoàng Anh|Minh Hà|Thảo Vy|Tuấn Vũ',L08:'Ngọc An · ••• 891|Ngọc An · ••• 135',
 L09:'Documents · 24 tệp|Download · 18 tệp|Hồ sơ · 3 tệp',L10:'Lịch trình.pdf|Báo giá.xlsx|Ghi chú.txt|Bài tập.docx',
 L11:'PDF · 12 trang|Cập nhật 12 tháng 5',L12:'Họp nhóm.m4a|Bản thu 01.wav|Luyện nghe.mp3',
 L13:'Cá nhân · 41|Công việc · 12|Sinh nhật · 8',L14:'Danh sách mua sắm.txt|Lịch công tác.pdf|Kế hoạch.md',L15:'Spotify|Zalo|YouTube|Gmail',
 L16:'IMG_0205.HEIC|Lịch trình.pdf|Ghi chú.txt|Báo giá.xlsx',L17:'Lớn nhất trước|Mới nhất trước|Theo tên A–Z',
 L20:'Ứng dụng · Spotify|Nguồn · Cửa hàng|Đăng nhập lại · Có',
 G01:'IMG_0205.HEIC|IMG_0206.HEIC|IMG_0207.JPG',G02:'VID_0072.MOV|VID_0059.MOV|VID_0044.MOV',G03:'An Bình|Hoàng Anh|Minh Hà|Tuấn Vũ',G04:'Lịch trình.pdf|Ghi chú.txt|Báo giá.xlsx',G05:'Ảnh · 34|Tệp · 2',G06:'Widget|Cài đặt mạng|Dữ liệu riêng của ứng dụng',G07:'Báo giá.pdf · Quyền ghi|Chuyến đi.mov · Thiếu tệp',G09:'Đã lưu · 2.367|Dung lượng · 12,66 GB|Chi tiết cá nhân · Ẩn',
 F06:'Hôm nay · 12,66 GB|Thứ hai · 3,9 GB',F08:'Phiên đã đóng · 84 MB|Phiên đang chạy · Giữ lại',
 X02:'Theo hệ thống|Giảm chuyển động|Phản hồi rung',X03:'Chữ lớn|Đọc tiến độ|Tăng tương phản',X04:'Tiến độ|Cần thao tác|Kết quả',X05:'Có thể dọn · 84 MB|Đang dùng · 2,6 GB',X06:'Lưu tóm tắt|Tự xóa sau 30 ngày',X08:'Ảnh và video · Có quyền|Tệp · Chọn từ hệ thống|Liên hệ · Có quyền|Ứng dụng · Gợi ý|Bố cục · Tùy nền tảng',X09:'Cùng mạng · Đã kết nối|Thiết bị · Đã ghép|Cấp quyền · Cần kiểm tra',X10:'Lỗi kết nối|Lỗi khi ghi tệp|Khác'
}
function image24(i){return `<svg viewBox="0 0 100 100"><rect width="100" height="100" fill="${['#a5dcff','#ffd9b7','#bfd7fa'][i%3]}"/><circle cx="${25+i*6}" cy="26" r="12" fill="#fff7d6"/><path d="M0 78L${23+i*5} 38L100 92V100H0" fill="${['#4c99e7','#e2927b','#7499da'][i%3]}"/><path d="M0 98Q35 58 100 ${40+i*5}V100H0" fill="${['#2762ba','#994c52','#4965a4'][i%3]}"/></svg>`}
function toggle24(e,id,i){
 const v=e.classList.toggle('active');saved24[id+i]=v
 if(e.querySelector('.tick'))e.querySelector('.tick').innerHTML=v?ic('check',15):''
 e.setAttribute('aria-pressed',String(v))
}
function rows24(id,k){
 const sw=['X02','X03','X04','X06'].includes(id),multi='P16 D05 D11 L05 L07 L10 L12 L13 L14 L15 L17 X10'.split(' ').includes(id)
 return (id==='L16'?'<input aria-label="Tìm kiếm" placeholder="Tìm theo tên" oninput="search24(this)">':'')+'<div class=screen24>'+listdata[id].split('|').map((v,i)=>{
 let on=saved24[id+i]??(i!==1),a=v.split(' · '),body='<div class=circle>'+ic(k,19)+'</div><span>'+a[0]+(a[1]?'<small>'+a[1]+'</small>':'')+'</span>'
 return multi||sw?btn(body+(sw?'<div class=switch24><i></i></div>':tick(on)),"toggle24(this,'"+id+"',"+i+")",'row '+(on?'active':'')):'<div class=row>'+body+'</div>'
 }).join('')+'</div>'
}
function search24(e){let n=0;for(let r of e.nextSibling.children){r.hidden=!norm24(r.textContent).includes(norm24(e.value));if(!r.hidden)n++}let a=e.parentElement.querySelector('.empty24');if(!a){a=document.createElement('p');a.className='empty24';a.textContent='Không có kết quả';e.after(e.nextSibling,a)}a.hidden=!!n}
function gallery24(id){return '<div class=gallery24>'+Array.from({length:6},(_,i)=>{let on=saved24[id+i]??(i!==2);return btn(image24(i)+tick(on),"toggle24(this,'"+id+"',"+i+")",'thumb24 '+(on?'active':''),'Ảnh '+(i+1))}).join('')+'</div>'}
const main24={H01:'home',H02:'pair',H03:'pair',D01:'pick',D03:'custom',D07:'review'}
function detail24(id){
 let [g,r,k,h,p,...actions]=cards[id],sys=r.includes('Hệ thống'),nt=id[0]==='N',sender=r.startsWith('Gửi')
 let heading='<div class=top>'+circ('back','back22()','Trở lại')+'<span>'+r+'</span>'+circ('x','exit24()','Đóng')+'</div>'
 let controls=foot(...actions.map((a,i)=>{let [t,v]=a.split('>');return btn(t,"entry('"+v+"')",i===0?'cta':i===1?'alt':'plain')}))
 let info='<h1>'+h+'</h1><p>'+p+'</p>',symbol='<div class=big24>'+(['loop','logo'].includes(k)?logo():ic(k))+'</div>'
 let pair='<div class=strip24>'+ic('phone',54)+(k==='usb'?ic('usb',40):logo())+ic('phone',54)+'</div>'
 let track='<div class=track><div style="width:'+k+'%"></div></div>'
 if(['U05','D08'].includes(id))return ['',heading+info+'<div class=scroll>'+limits25.map((x,j)=>locked25(j)).join('')+'</div>'+controls]
 if(id==='U06')return ['',heading+info+'<div class=scroll>'+groups.map((x,j)=>btn('<span>'+x[1]+'</span>'+ic('next'),"entry('"+['L01','L05','L07','L09','L15','L12','L12','L14','L18','L13'][j]+"')",'row')).join('')+'</div>'+controls]
 if(nt)return ['notif',heading+'<div class=giant>09:41</div><div class=sys24><div class=brand>'+logo()+'MoveLook</div>'+info+(+k?track:'')+'</div>'+controls]
 
 if(listdata[id])return ['',heading+info+rows24(id,k)+controls]
 if(sys)return ['system',heading+'<div class=sys24>'+symbol+info+controls+'</div>']
 if(+k)return ['',heading+info+'<div class=giant>'+k+'%</div>'+field()+'<div class=pad></div>'+track+controls]
 if(['L02','L03','D04'].includes(id))return ['',heading+info+gallery24(id)+controls]
 if(['L04','L06','L18'].includes(id))return ['',heading+info+'<div style="margin:3cqh auto;width:65%;border-radius:20px;overflow:hidden">'+image24(2)+'</div>'+controls]
 if(id==='K06')return ['',heading+pair+'<h1>'+h+'</h1><p>So sánh mã trên cả hai máy.</p><div class=giant>428 163</div>'+controls]
 if(id==='D02')return ['',heading+info+'<div class=box24>Ảnh · 1.480</div><div class=box24>Danh bạ · 800</div><div class=box24>Tài liệu · 45</div>'+controls]
 if(['F03','F01','X01','F05','P13','B01'].includes(id))return ['',heading+info+'<div class=box24>'+actions.map((a,i)=>btn('<span>'+a.split('>')[0]+'</span>'+ic('next'),"entry('"+a.split('>')[1]+"')",'row')).join('')+'</div>']
 return ['',heading+'<div class=hero24>'+(['K','B'].includes(id[0])?pair:symbol)+info+'</div>'+controls]
}
let id24='H01'
function focus24(id){
 id24=id
 const [g,r,k,h,p,...actions]=cards[id],el=$('#view24')
 $('#id24').textContent=id
let walk=walkIndex>=0&&flows24[walkIndex][1][walkPos]===id
let nav=$('#center24 .bar')
nav.children[3].onclick=()=>{if(!walk)return step24(1);if(walkPos+1<flows24[walkIndex][1].length)return walk24(walkIndex,walkPos+1);exit24();guide24()}
nav.children[2].onclick=()=>walk&&walkPos?walk24(walkIndex,walkPos-1):step24(-1)
nav.children[3].textContent=walk?(walkPos+1===flows24[walkIndex][1].length?'Xong':'Tiếp'):'›'
nav.children[2].textContent=walk?'Lùi':'‹'
 if(main24[id]){
 let i=id==='H02'?0:1
 let v=stage,old=mode,oldScope=scope,ot=tab25;tab25=0;stage=main24[id];mode=0;scope=0
 el.innerHTML='<div class="page '+(id==='H01'?'home':'')+'">'+screen(i)+'</div>'
 if(id==='H01')paint(started+2150)
 stage=v;mode=old;scope=oldScope;tab25=ot
 let branches={H01:['F01','U01','U02'],H02:['H01','F01','K03','K10'],H03:['H01','F01','K03','K10'],D01:['S01','F01','U05','D07','D02','D03','D07'],D03:['D01','F01',...['L01','L05','L07','L09','L15'].flatMap(n=>[n,n]),'D07'],D07:['D01','F01','D08','D03','D09'],R05:['G01','G02','G03','G04','G04','G04','G04','G01','G04','R03','U05','H01']}
 el.querySelectorAll('button').forEach((b,i)=>{
 if(b.classList.contains('blockedLink25')){b.onclick=()=>entry('U05');return}
 if(b.disabled||b.classList.contains('explain25'))return
 if(id==='D03'){
 if(b.closest('.tabs25')){b.onclick=()=>entry(['D03','U06','U05'][[...b.parentElement.children].indexOf(b)]);return}
 if(b.closest('.line25')){b.onclick=()=>entry('D06');return}
 let m=b.getAttribute('onclick').match(/(?:openItems25|toggleGroup25)\((\d+)\)/)
 b.onclick=()=>entry(m?['L01','L05','L07','L09','L15','L12','L12','L14','L18','L13'][+m[1]]:i===0?'D01':i===1?'F01':b.classList.contains('cta')?'D07':b.closest('.options25')?'A01':'D03')
 }else b.onclick=()=>entry(branches[id][i]||'BACK')
 })
 }else{
 let [style,html]=detail24(id)
 el.innerHTML='<div class="page scene '+style+'">'+html+'</div>'
 }
 $('#info24').innerHTML='<div class=top><b>'+id+' · '+g+'</b>'+circ('x',"studio.classList.remove('info')",'Đóng thông tin')+'</div><h2>'+h+'</h2><p>'+r+'</p><h3>Đi tiếp</h3>'+actions.map(a=>{let [l,d]=a.split('>');return btn('<span>'+l+'</span><div class=tag>'+d+'</div>',"entry('"+d+"')",'row')}).join('')+'<h3>Điểm vào</h3>'+ids.filter(x=>cards[x].slice(5).some(v=>v.endsWith('>'+id))).map(x=>btn('<div class=tag>'+x+'</div><span>'+cards[x][3]+'</span>',"entry('"+x+"')",'row')).join('')+'<h3>Bản xem thử</h3><small>Các nhánh minh họa dùng số liệu độc lập. Nút kết quả thay cho sự kiện từ thiết bị. Đóng để quay lại phiên hai máy.</small>'
 $('#info24').scrollTop=0
 all('#results button').forEach(e=>e.classList.toggle('chosen',e.dataset.key===id))
}
function norm24(t){return t.normalize('NFD').replace(/[\u0300-\u036f]/g,'').replaceAll('đ','d').toLowerCase()}
function filter24(){
 const q=norm24($('#q24').value),cat=$('#cat24').value
 $('#results').innerHTML=ids.filter(id=>(!cat||cat===cards[id][0])&&norm24(id+' '+cards[id].join(' ')).includes(q)).map(id=>btn('<div class=tag>'+id+'</div><span>'+cards[id][3]+'<small>'+cards[id][1]+'</small></span>',"entry('"+id+"')",'row '+(id===id24?'chosen':'')).replace('<button','<button data-key='+id)).join('')||'Không tìm thấy kết quả'
}
function catalog(){entry(id24);studio.classList.add('index')}
function entry(id){
 if(id==='BACK')return back22()
 if(studio.hidden){if(locked!==null)closePanel();locked=now();studio.hidden=false;trail.length=0;$('main').inert=true;$('#tools').inert=true}
 if(!cards[id])id='H01'
 if(trail.at(-1)!==id)trail.push(id)
 studio.className='';focus24(id)
 anim($('#view24 .page'),[{opacity:.4,translate:'0 8px'},{opacity:1,translate:'0 0'}],225)
}
function exit24(){studio.hidden=true;walkIndex=-1;closePanel();paint(now())}
function back22(){if(trail.length<2)return catalog();trail.pop();entry(trail.at(-1))}
function step24(d){entry(ids[(ids.indexOf(id24)+d+ids.length)%ids.length])}
$('#cat24').innerHTML='<option value="">Tất cả nhóm</option>'+[...new Set(Object.values(cards).map(x=>x[0]))].map(g=>'<option>'+g+'</option>').join('')
filter24()
document.addEventListener('keydown',e=>{if(e.key==='Escape'){if(!studio.hidden){if($('.why25'))return $('.why25').remove();return exit24()};if(['partialEnd','partial24','retry24','sort'].includes(stage)&&locked===null)return;if(locked!==null)closePanel();else if(stage==='home')started=now()-2000;else if(stage==='report')end28();else askCancel()}})
document.addEventListener('click',e=>{if(e.target.matches('.modal'))closePanel();if(studio.hidden&&stage==='home'&&e.target.closest('.home')&&!e.target.closest('button'))started=now()-2000})
let hiddenAt=null
document.addEventListener('visibilitychange',()=>{
 last27=null
 if(document.hidden){hiddenAt=now();save26(true)}
 else if(hiddenAt!==null){if(locked===null&&!paused)started+=now()-hiddenAt;hiddenAt=null}
})
window.addEventListener('pagehide',()=>save26(true))
new ResizeObserver(()=>{
 if(stage==="report")resize30();for(let q of all('main .scroll'))q.onscroll?.()}).observe($("#b"));document.fonts.ready.then(()=>resize30());started=now();render();requestAnimationFrame(loop);if(!location.hash)recover26();else if(location.hash==='#flow')guide24();else if(location.hash==='#report')sample28();else if(['#sort','#ready'].includes(location.hash))demo27(location.hash==='#ready');else if(location.hash==='#atlas')catalog();else if(cards[location.hash.slice(1)])entry(location.hash.slice(1))
