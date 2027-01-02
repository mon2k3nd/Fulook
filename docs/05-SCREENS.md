# Danh mục màn hình và tuyến kiểm thử

Các mã này là trạng thái kiểm thử. Những hộp thoại do hệ điều hành quản lý và bước tự động không phải màn cần bấm tiếp trong app. Ưu tiên bảng xử lý quyền và báo cáo V31 khi mô tả mẫu rút gọn.

## Luồng

### 1 · Chuyển qua Wi-Fi

H01 → U01 → P19 → H02 → U02 → H03 → K03 → K07 → S01 → D01 → D07 → D08 → D09 → A01 → A02 → T01 → T11 → R02 → R05

### 2 · Chuyển qua cáp

H01 → U01 → H02 → U02 → K10 → K11 → K06 → K07 → S01 → D01 → D07 → D08 → D09 → T02 → T11 → R01 → R02 → R05

### 3 · Máy nhận chưa cài app

H04 → U02 → P01 → P02 → H03 → K03 → K07

### 4 · Máy gửi khó thao tác

F02 → U01 → H02 → K03 → K07 → S02 → S01 → D01

### 5 · Khác hệ điều hành

B01 → B03 → U02 → P05 → H03 → K03 → K07 → S01 → D01 → D07 → D08

### 6 · Từ chối camera

U02 → P01 → P02 → P03 → P01 → P02 → H03

### 7 · Chọn từng ảnh

D01 → D03 → L01 → L02 → L04 → L02 → D03 → D07

### 8 · Xử lý thiếu chỗ

D07 → D10 → D11 → D07 → D08 → D09

### 9 · Cần xác nhận

D09 → A01 → A02 → A03 → A01 → A02 → U09 → T01

### 10 · Dừng và nối lại

T01 → T03 → T05 → T06 → T03 → T01 → T11 → R02 → R05

### 11 · Thử lại mục lỗi

T11 → R02 → R04 → G07 → R07 → R05

### 12 · Mở từ thông báo

N03 → T05 → T06 → T01 → T11 → R02 → R05

### 13 · Xem báo cáo

R05 → R06 → G09 → G10 → R06 → R05

### 14 · Quyền riêng tư

F01 → F03 → F05 → X05 → F08 → F11 → F05

### 15 · Thử lại quyền máy gửi

H01 → U01 → P10 → P11 → U04 → U01 → P19 → H02

### 16 · Mục không tương thích

D01 → D03 → U05 → U08 → D03 → D07 → D08 → D09

### 17 · Tài khoản trên máy gửi

D03 → U07 → D07 → D08 → D09 → A01 → A02 → U09 → T01

### H01 · Chuyển dữ liệu

Cả hai · Bắt đầu

Kiểm tra quyền theo vai trò trước khi ghép.

- Gửi → U01  
- Nhận → U02  
- Trợ giúp → F01

### H02 · Gửi

Gửi · Bắt đầu

Để máy nhận quét mã này.

- Đã quét → K03  
- Dùng cáp USB → K10  
- Mã hết hạn → K04

### H03 · Quét mã QR

Nhận · Bắt đầu

Đặt mã trên máy gửi vào khung.

- Quét thành công → K03  
- Mã không hợp lệ → K05  
- Dùng cáp USB → K10

### H04 · Mở bằng MoveLook

Nhận · Bắt đầu

Cài ứng dụng rồi quét lại nếu phiên đã hết hạn.

- Đã cài ứng dụng → P01  
- Không mở được cửa hàng → H05

### H05 · Chưa thể cài ứng dụng

Nhận · Bắt đầu

Kiểm tra mạng để tải MoveLook từ cửa hàng chính thức.

- Thử lại → H04  
- Đóng → H01

### H06 · Tiếp tục phiên trước?

Cả hai · Bắt đầu

Đã kiểm tra 5,2 GB. Mở MoveLook trên máy còn lại.

- Kết nối lại → T06  
- Bỏ phiên → T09  
- Hết hạn → B08

### H07 · Hai máy cùng chọn gửi

Cả hai · Bắt đầu

Đổi một máy sang Nhận để quét mã.

- Chuyển sang Nhận → P01  
- Giữ vai trò gửi → H02

### H08 · Phiên bản chưa tương thích

Cả hai · Bắt đầu

Cập nhật MoveLook trên máy có phiên bản cũ hơn.

- Đã cập nhật → H01  
- Kết thúc → H01

### P01 · Quét mã bằng camera

Nhận · Quyền truy cập

Camera chỉ dùng để đọc mã ghép máy.

- Tiếp tục → P02  
- Dùng cáp USB → K10

### P02 · Camera

Nhận · Hệ thống · Quyền truy cập

Hệ điều hành hỏi quyền dùng camera. Không lưu hình ảnh.

- Cho phép → H03  
- Từ chối → P03  
- Không hỏi lại → P04

### P03 · Không thể quét mã

Nhận · Quyền truy cập

Cần camera để quét mã QR.

- Thử lại → P02  
- Mở Cài đặt → P04  
- Dùng cáp USB → K10

### P04 · Bật camera trong Cài đặt

Nhận · Quyền truy cập

Mở quyền của MoveLook rồi bật Camera.

- Đã bật, quét mã → H03  
- Vẫn tắt → P03

### P05 · Mạng cục bộ

iOS · Hệ thống · Quyền truy cập

Tìm máy đã ghép trên cùng mạng để gửi trực tiếp.

- Cho phép → K07  
- Từ chối → P06

### P06 · Không thấy máy còn lại

iOS · Quyền truy cập

Bật Mạng cục bộ cho MoveLook trong Cài đặt.

- Đã bật → K07  
- Đổi cách kết nối → K10

### P07 · Thiết bị ở gần

Android · Hệ thống · Quyền truy cập

Cấp quyền cho kết nối trực tiếp khi thiết bị yêu cầu.

- Cho phép → K07  
- Từ chối → K08

### P08 · Vị trí khi dùng ứng dụng

Android · Hệ thống · Quyền truy cập

Thiết bị này cần quyền vị trí để tìm máy qua Wi-Fi Direct.

- Cho phép → K07  
- Dùng mạng chung → K08

### P09 · Chuẩn bị gửi

Gửi · Quyền truy cập

Hệ thống sẽ hỏi quyền cần thiết.

- Tiếp theo → P10  
- Hủy → H01

### P10 · Quyền thư viện

Gửi · Hệ thống · Quyền truy cập

Cần quyền đọc thư viện để rà soát ảnh và video được phép.

- Cho phép → P19  
- Giới hạn → P11  
- Từ chối → U03

### P11 · Thư viện bị giới hạn

Gửi · Quyền truy cập

Chỉ đọc được một phần. Mở quyền thư viện trước khi tiếp tục.

- Thử lại → P10  
- Mở Cài đặt → U04

### P12 · Tệp và thư mục

Gửi · Hệ thống · Quyền truy cập

Chỉ chọn tệp hoặc thư mục hệ thống cho phép.

- Đã chọn → P19  
- Hủy → P09  
- Mất quyền → P17

### P13 · Quyền đọc dữ liệu

Gửi · Quyền truy cập

Kiểm tra quyền còn thiếu.

- Danh bạ → P14  
- Lịch → P15  
- Kiểm tra lại → U01

### P14 · Cho phép đọc danh bạ?

Gửi · Hệ thống · Quyền truy cập

Tên và số điện thoại chỉ được chia sẻ với máy đã ghép.

- Cho phép → P19  
- Chỉ một số liên hệ → P16  
- Từ chối → P18

### P15 · Cho phép đọc lịch?

Gửi · Hệ thống · Quyền truy cập

Chỉ đọc sự kiện thuộc lịch bạn chọn.

- Cho phép → P19  
- Từ chối → P18

### P16 · Chỉ một số liên hệ

Gửi · Quyền truy cập

Chưa đủ quyền để đọc toàn bộ liên hệ có thể chia sẻ.

- Thử lại → P14  
- Cài đặt → U04

### P17 · Quyền truy cập đã thay đổi

Cả hai · Quyền truy cập

Tạm dừng nhóm bị ảnh hưởng. Kiểm tra lại trước khi tiếp tục.

- Chọn lại → P09  
- Loại nhóm này → D08

### P18 · Chưa thể đọc ảnh

Gửi · Quyền truy cập

Cho phép MoveLook đọc ảnh để chuyển sang máy nhận.

- Thử lại → P10  
- Mở Cài đặt → U04

### P19 · Đã có quyền

Gửi · Quyền truy cập

Tự động chuyển sang mã QR.

- Tiếp theo → H02

### P20 · Thêm vào thư viện ảnh

Nhận · Hệ thống · Quyền truy cập

Chỉ cần quyền thêm nếu hệ thống hỗ trợ.

- Cho phép → U02  
- Từ chối → U03

### P21 · Lưu liên hệ

Nhận · Hệ thống · Quyền truy cập

Cần quyền ghi để thêm liên hệ đã chọn.

- Cho phép → U02  
- Từ chối → U03

### P22 · Không thể lưu vào Ảnh

Nhận · Quyền truy cập

Bạn có thể lưu bản gốc dưới dạng tệp.

- Cho phép → U02  
- Từ chối → U03

### P23 · Chọn thư mục đích

Nhận · Hệ thống · Quyền truy cập

Vị trí ban đầu không thể ghi. Chọn nơi lưu cho nhóm bị ảnh hưởng.

- Cho phép → U02  
- Từ chối → U03

### P24 · Thêm sự kiện vào lịch

Nhận · Hệ thống · Quyền truy cập

Dùng quyền chỉ ghi nếu không cần đối chiếu lịch.

- Cho phép → U02  
- Từ chối → U03

### P25 · Nhận thông báo?

Cả hai · Quyền truy cập

Có thể theo dõi trong app nếu không bật thông báo.

- Bật thông báo → P26  
- Để sau → P27

### P26 · Thông báo

Cả hai · Hệ thống · Quyền truy cập

Cho phép theo dõi phiên và các sự cố.

- Cho phép → U02  
- Từ chối → P27

### P27 · Thông báo đang tắt

Cả hai · Quyền truy cập

Bạn vẫn có thể theo dõi trong app.

- Thử lại → P26  
- Để sau → U02

### P28 · Thiết bị bị quản lý

Cả hai · Quyền truy cập

Quản trị viên đã chặn quyền này.

- Xem mục bị chặn → D08

### P29 · Nhạc và ghi âm

Gửi · Hệ thống · Quyền truy cập

Chọn tệp âm thanh có sẵn. Không cần quyền micro để đọc bản ghi.

- Chọn tệp → P12  
- Bỏ qua → P09

### K03 · Đang kết nối

Cả hai · Kết nối

Galaxy S24 · iPhone 15

- Cùng mạng → K07  
- iOS cần quyền → P05  
- Android cần quyền → P07

### K04 · Mã đã hết hạn

Gửi · Kết nối

Mã trước không còn dùng được.

- Tạo mã mới → H02  
- Đóng → H01

### K05 · Mã không hợp lệ

Nhận · Kết nối

Quét mã MoveLook đang hiển thị trên máy gửi.

- Quét lại → H03  
- Trợ giúp → F01

### K06 · Đúng hai máy này?

Cả hai · Kết nối

Chỉ tiếp tục khi cả hai màn hình cùng hiển thị 428 163.

- Trùng khớp → K07  
- Không khớp → K15

### K07 · Đã kết nối

Cả hai · Kết nối

Máy nhận tự rà soát. Máy gửi chỉ chờ.

- Máy nhận → S01  
- Máy gửi → S02

### K08 · Dùng cùng một mạng

Cả hai · Kết nối

Kết nối hai máy với cùng mạng Wi-Fi rồi thử lại.

- Tìm lại → K03  
- Không thấy máy → K09  
- Dùng cáp → K10

### K09 · Không tìm thấy máy

Cả hai · Kết nối

Mạng khách có thể chặn liên lạc giữa hai thiết bị.

- Đổi mạng → K08  
- Quét lại → H03

### K10 · Nối cáp dữ liệu

Cả hai · Kết nối

Mở khóa hai điện thoại. Cắm cáp vào cả hai máy.

- Phát hiện thiết bị → K11  
- Chỉ sạc → K12  
- Dùng mã QR → H01

### K11 · Cho phép kết nối USB?

Android · Hệ thống · Kết nối

Kiểm tra tên thiết bị trước khi đồng ý.

- Có kênh hỗ trợ → K06  
- Từ chối → K10  
- Không hỗ trợ → K13

### K12 · Cáp chỉ đang sạc

Cả hai · Kết nối

Thử cáp có truyền dữ liệu và kiểm tra lại đầu nối.

- Thử lại → K10  
- Dùng mã QR → H01

### K13 · Chưa hỗ trợ cáp trên hai máy này

Cả hai · Kết nối

Chuyển sang kết nối không dây.

- Dùng mã QR → H01  
- Trợ giúp → F01

### K14 · Đang có một máy nhận

Gửi · Kết nối

Ngắt phiên hiện tại trước khi ghép máy khác.

- Giữ phiên → S02  
- Ngắt phiên → T09

### K15 · Đã ngắt để bảo vệ dữ liệu

Cả hai · Kết nối

Tạo mã mới và chỉ cho người nhận quét.

- Ghép lại → H01

### S01 · Đang tìm dữ liệu

Nhận · Rà soát

Ảnh · 914 / 1.480

- Đã rà xong → D01  
- Tạm dừng → S03  
- Mất quyền → P17

### S02 · Đã kết nối với iPhone 15

Gửi · Rà soát

Chọn dữ liệu trên máy nhận.

- Tạm dừng → S03  
- Hủy → T09

### S03 · Đã dừng rà soát

Cả hai · Rà soát

Các mục đã kiểm tra được giữ trong phiên này.

- Tiếp tục → S01  
- Hủy → T09

### S04 · Đang đếm tệp

Nhận · Rà soát

Đã tìm thấy 316 mục. Đang kiểm tra thư mục tiếp theo.

- Đã có tổng → S01  
- Không có dữ liệu → S06  
- Dừng → S03

### S05 · 12 ảnh chưa tải về

Gửi · Rà soát

Cần Internet để lấy bản gốc từ thư viện đám mây.

- Tải qua Wi-Fi → P11  
- Bỏ qua → D08

### S06 · Chưa có mục nào

Nhận · Rà soát

Kiểm tra phạm vi đã chọn trên máy gửi.

- Chọn lại trên máy gửi → P09  
- Kết thúc → H01

### S07 · 3 tệp không đọc được

Nhận · Rà soát

Các tệp này có thể đã đổi tên hoặc bị xóa.

- Rà soát lại → S04  
- Xem phần còn lại → D08

### D01 · Chọn dữ liệu

Nhận · Chọn và xác nhận

2.367 mục · 12,66 GB · khoảng 7 phút

- Chuyển hết → D07  
- Cơ bản → D02  
- Tùy chọn → D03

### D02 · Cơ bản

Nhận · Chọn và xác nhận

Ảnh, danh bạ và tài liệu đã được cấp quyền.

- Tiếp tục → D07  
- Chỉnh lựa chọn → D03

### D03 · Tùy chọn

Nhận · Chọn và xác nhận

Chọn nhóm để xem từng mục.

- Ảnh → L01  
- Video → L05  
- Danh bạ → L07  
- Tài liệu → L09  
- Ứng dụng → L15  
- Nhạc → L12  
- Lịch → L13  
- Ghi chú → L14  
- Hình nền → L18  
- Xong → D07  
- Giới hạn → U05  
- Tài khoản → U07

### D04 · Ảnh và video

Nhận · Chọn và xác nhận

24 mục đã chọn · 3 album

- Giữ lựa chọn → D03  
- Bỏ chọn hết → D06  
- Không có kết quả → D15

### D05 · Ứng dụng đã đối chiếu

Nhận · Chọn và xác nhận

4 tình trạng cài lại từ danh sách đã chia sẻ. Dữ liệu riêng không đi kèm.

- Xem giới hạn → D08  
- Bỏ nhóm này → D03

### D06 · Chưa chọn mục nào

Nhận · Chọn và xác nhận

Chọn một nhóm hoặc quay về gói Cơ bản.

- Chọn lại → D03  
- Cơ bản → D02

### D07 · Kiểm tra trước khi nhận

Nhận · Chọn và xác nhận

2.367 mục · 12,66 GB · 22 mục không tương thích

- Xem giới hạn → D08  
- Thiếu dung lượng → D10  
- Có bản trùng → D12  
- Trùng tên → D13  
- Nguồn thay đổi → D16

### D08 · Không thể chuyển

Nhận · Chọn và xác nhận

Nhấn ! để xem lý do. Các mục này không tính vào tổng.

- Đã hiểu → D09  
- Chọn lại → D03

### D09 · Sẵn sàng nhận

Nhận · Chọn và xác nhận

Chỉ chuyển các mục đã chọn và được phép. Bản gốc được giữ nguyên.

- Có tài khoản → A01  
- Không có tài khoản → T01  
- Chọn lại → D03

### D10 · Thiếu 1,4 GB

Nhận · Chọn và xác nhận

Cần thêm dung lượng cho tệp và vùng lưu tạm.

- Xem gợi ý → D11  
- Kiểm tra lại → D07  
- Tùy chọn → D03

### D11 · Bỏ 3 video lớn?

Nhận · Chọn và xác nhận

Giảm 1,8 GB trong lần chuyển này. Không xóa bản gốc.

- Áp dụng → D07  
- Giữ lựa chọn → D10

### D12 · 36 bản trùng khớp

Nhận · Chọn và xác nhận

Nội dung đã có trong đích được phép đọc.

- Bỏ qua bản trùng → D07  
- Giữ cả hai → D07

### D13 · Tệp trùng tên

Nhận · Chọn và xác nhận

Nội dung khác nhau. Đổi tên bản nhận để giữ cả hai.

- Tự đổi tên → D07  
- Bỏ qua → D08

### D14 · Khác hệ điều hành

Nhận · Chọn và xác nhận

Có thể chuyển ảnh nền dưới dạng ảnh. Vị trí biểu tượng và widget không được sao chép.

- Quay lại → D08

### D15 · Không tìm thấy mục phù hợp

Nhận · Chọn và xác nhận

Thử tên ngắn hơn hoặc bỏ bộ lọc.

- Xóa bộ lọc → D04

### D16 · Danh sách đã thay đổi

Nhận · Chọn và xác nhận

Có 2 mục không còn khả dụng. Hãy kiểm tra lại trước khi nhận.

- Xem lại → D07  
- Rà soát lại → S04

### A01 · Chờ máy gửi xác nhận

Nhận · Xác minh

Chưa bắt đầu truyền dữ liệu.

- Xem máy gửi → A02  
- Hết thời gian → A04  
- Hủy → T09

### A02 · Xác nhận yêu cầu

Gửi · Xác minh

Xác nhận với MoveLook trước khi chuyển. Đăng nhập thật do nhà cung cấp xử lý.

- Xác nhận → T01  
- Còn tài khoản → U09  
- Từ chối → A03

### A03 · Chưa được xác nhận

Nhận · Xác minh

Không chuyển dữ liệu cần xác minh.

- Thử lại → A01  
- Bỏ phần này → D08

### A04 · Yêu cầu đã hết hạn

Nhận · Xác minh

Máy gửi chưa phản hồi. Yêu cầu cũ đã đóng.

- Gửi lại → A01  
- Quay lại → D03

### A05 · Đăng nhập trên máy này

Nhận · Xác minh

Việc đăng nhập được thực hiện trong ứng dụng hoặc cài đặt của nhà cung cấp.

- Đã hiểu → R06  
- Để sau → R05

### T01 · Đang nhận

Nhận · Truyền và phục hồi

Video · 8 / 42 · 5,2 / 12,66 GB

- Đã nhận đủ → T11  
- Tạm dừng → T03  
- Mất kết nối → T05

### T02 · Đang gửi

Gửi · Truyền và phục hồi

Video · 8 / 42 · 5,2 / 12,66 GB

- Tạm dừng → T03  
- Hủy chuyển → T09  
- Đã kiểm tra → R01

### T03 · Đã tạm dừng

Cả hai · Truyền và phục hồi

Giữ mốc đã xác minh trên cả hai máy.

- Tiếp tục → T01  
- Hủy chuyển → T09  
- Mất kết nối → T05

### T04 · Cáp đã rút

Cả hai · Truyền và phục hồi

Đã giữ phần nhận được kiểm tra thành công.

- Cắm lại → T06  
- Đổi sang Wi-Fi → T07  
- Hủy → T09

### T05 · Mất kết nối

Cả hai · Truyền và phục hồi

Giữ hai máy ở gần. Đã lưu tiến độ.

- Kết nối lại → T06  
- Đổi đường truyền → T07  
- Hủy → T09

### T06 · Đang nối lại

Cả hai · Truyền và phục hồi

Đối chiếu máy và dữ liệu đã nhận.

- Đúng phiên → T01  
- Trước đó đã dừng → T03  
- Sai phiên → K15

### T07 · Đổi đường truyền?

Cả hai · Truyền và phục hồi

Tiếp tục với cùng máy sau khi kiểm tra lại kết nối.

- Đổi kết nối → T06  
- Giữ kết nối cũ → T05

### T08 · Hết dung lượng khi nhận

Nhận · Truyền và phục hồi

Giải phóng dung lượng rồi kiểm tra lại. Phần đã nhận vẫn được giữ.

- Kiểm tra lại → T06  
- Hủy → T09

### T09 · Hủy phiên này?

Cả hai · Truyền và phục hồi

Dừng trên cả hai máy. Bản gốc và các mục đã lưu vẫn còn.

- Tiếp tục phiên → BACK  
- Hủy phiên → T10

### T10 · Đã hủy

Cả hai · Truyền và phục hồi

Phiên đã đóng. Tệp tạm của phiên đã được dọn.

- Xong → H01

### T11 · Đang kiểm tra dữ liệu

Nhận · Truyền và phục hồi

2.340 / 2.367 mục đã xác minh. Chưa ngắt kết nối.

- Đã kiểm tra → R02  
- Sai nội dung → T12  
- Tạm dừng → T14

### T12 · 2 tệp cần gửi lại

Nhận · Truyền và phục hồi

Nội dung nhận được chưa khớp bản gốc.

- Chỉ gửi lại 2 tệp → T11  
- Cần máy gửi → G08

### T13 · Thiết bị quá nóng

Cả hai · Truyền và phục hồi

Đã giảm tốc độ. Để máy nguội rồi tiếp tục.

- Đã ổn định → T01  
- Tạm dừng → T03

### T14 · Đã dừng kiểm tra

Cả hai · Truyền và phục hồi

Giữ hai máy kết nối để hoàn tất đối chiếu.

- Tiếp tục → T11  
- Hủy → T09

### T15 · Pin còn 8%

Cả hai · Truyền và phục hồi

Nên cắm sạc trước khi tiếp tục.

- Đã cắm sạc → T01  
- Tạm dừng → T03

### T16 · Mở lại MoveLook

Cả hai · Truyền và phục hồi

Hệ thống đã tạm ngưng phiên khi ứng dụng chạy nền.

- Kiểm tra phiên → T06  
- Hủy → T09

### T17 · Đang đo tốc độ

Cả hai · Truyền và phục hồi

Đã nhận 268 MB. Thời gian còn lại sẽ hiện khi tốc độ ổn định.

- Đã đủ mẫu → T01  
- Tạm dừng → T03

### R01 · Đã gửi xong

Gửi · Sắp xếp và kết quả

Máy nhận đã xác minh dữ liệu. Bạn có thể ngắt kết nối.

- Xong → H01

### R02 · Đang sắp xếp

Nhận · Sắp xếp và kết quả

Đã lưu 1.799 / 2.367 mục · Danh bạ

- Hoàn tất → R05  
- Có mục lỗi → R04  
- Chạy nền → N06

### R03 · Cài ứng dụng

Nhận · Sắp xếp và kết quả

Mở cửa hàng để cài bản tương thích. MoveLook chỉ tính khi có kết quả cài.

- Mở cửa hàng → R09  
- Xem kết quả → R05

### R04 · Còn 2 mục chưa lưu

Nhận · Sắp xếp và kết quả

2.365 mục đã lưu. Kiểm tra lý do trước khi kết thúc.

- Thử lại → R07  
- Xem lỗi → G07  
- Kết thúc → R10

### R05 · Đã nhận dữ liệu

Nhận · Sắp xếp và kết quả

Xem dữ liệu đã lưu và những việc cần làm.

- Việc cần làm → R11  
- Chi tiết → R06  
- Đóng → H01

### R06 · Chi tiết phiên

Nhận · Sắp xếp và kết quả

Ảnh và video 1.522 · Liên hệ 800 · Tài liệu 45

- Bản trùng → G05  
- Bỏ qua → G06  
- Xuất báo cáo → G09  
- Tổng kết → R05

### R07 · Đang lưu lại

Nhận · Sắp xếp và kết quả

Chỉ xử lý 2 mục còn thiếu từ bộ nhớ tạm.

- Đã lưu → R05  
- Cần máy gửi → T06  
- Vẫn lỗi → R08

### R08 · Không thể ghi 2 tệp

Nhận · Sắp xếp và kết quả

Quyền ghi thư mục đã hết hạn.

- Đã cấp lại quyền → R07  
- Đóng → R04

### R09 · Cửa hàng ứng dụng

Nhận · Hệ thống · Sắp xếp và kết quả

Kiểm tra nhà phát hành rồi cài ứng dụng từ cửa hàng chính thức.

- Quay về MoveLook → R03

### R10 · Kết thúc khi còn thiếu 2 mục?

Nhận · Sắp xếp và kết quả

Để lấy lại các mục chưa lưu sau khi dọn tệp tạm, bạn cần máy gửi.

- Thử lại → R07  
- Kết thúc → R12

### R11 · Việc cần làm

Nhận · Sắp xếp và kết quả

Một số thao tác chỉ bạn mới thực hiện được trên máy nhận.

- Đăng nhập → A05  
- Đặt hình nền → L18  
- Xếp biểu tượng → U08  
- Quay lại → R05

### R12 · Đã kết thúc một phần

Nhận · Sắp xếp và kết quả

2.365 mục đã lưu · 2 mục chưa chuyển.

- Xong → H01

### N01 · Đang nhận · 41%

Android · Thông báo · Thông báo

Còn khoảng 4 phút

- Mở → T01  
- Tạm dừng → T03

### N02 · Đã tạm dừng

Cả hai · Thông báo · Thông báo

Mở MoveLook để tiếp tục.

- Mở → T03

### N03 · Mất kết nối

Cả hai · Thông báo · Thông báo

Đã giữ tiến độ. Mở ứng dụng để kết nối lại.

- Mở → T05

### N04 · Cần thêm dung lượng

Nhận · Thông báo · Thông báo

Phiên nhận đã tạm dừng.

- Kiểm tra → T08

### N05 · Đã gửi xong

Gửi · Thông báo · Thông báo

Bạn có thể ngắt kết nối.

- Mở → R01

### N06 · Đang sắp xếp · 76%

Nhận · Thông báo · Thông báo

Đang lưu dữ liệu trên thiết bị này.

- Mở → R02

### N07 · Đã nhận dữ liệu

Nhận · Thông báo · Thông báo

Mở MoveLook để xem kết quả.

- Xem kết quả → R05

### N08 · Cần kiểm tra

Nhận · Thông báo · Thông báo

Một số mục chưa được lưu.

- Xem chi tiết → R04

### N09 · MoveLook đang hoạt động

Khóa màn hình · Thông báo · Thông báo

Mở khóa để xem chi tiết.

- Đã mở khóa → T01

### N10 · Phiên đã đóng

Cả hai · Thông báo · Thông báo

Thông báo này không còn hiệu lực.

- Về trang chính → H01

### N11 · Mở MoveLook để tiếp tục

iOS · Thông báo · Thông báo

Phiên cần được kiểm tra lại.

- Mở → T16

### N12 · Cần bạn xác nhận

Gửi · Thông báo · Thông báo

Mở MoveLook để kiểm tra yêu cầu.

- Mở → A02

### F01 · Trợ giúp

Cả hai · Trợ giúp và riêng tư

Chọn vấn đề bạn đang gặp.

- Máy gửi khó chạm → F02  
- Chẩn đoán → X09  
- Phản hồi → X10  
- Cài đặt → F03

### F02 · Máy gửi khó thao tác

Gửi · Trợ giúp và riêng tư

Mở Gửi và cấp quyền cần thiết. Sau đó chọn dữ liệu trên máy nhận. Nếu không mở khóa được, dùng bản sao lưu chính thức.

- Bắt đầu → U01  
- Quay lại → F01

### F03 · Cài đặt

Cả hai · Trợ giúp và riêng tư

Quyền và thông báo do hệ điều hành quản lý.

- Thông báo → X04  
- Hiển thị → X01  
- Quyền riêng tư → F05  
- Lịch sử → F06  
- Về MoveLook → X07

### F04 · Thông báo MoveLook

Cả hai · Hệ thống · Trợ giúp và riêng tư

Kiểm tra quyền thông báo, âm thanh và hiển thị khi khóa màn hình.

- Quay lại → F03

### F05 · Dữ liệu của bạn

Cả hai · Trợ giúp và riêng tư

Bản gốc được giữ nguyên. Mã ghép chỉ dùng cho một phiên. Bạn có thể thu hồi quyền trong Cài đặt.

- Quản lý quyền → F10  
- Bộ nhớ tạm → X05  
- Lưu báo cáo → X06  
- Quay lại → F03

### F06 · Phiên gần đây

Cả hai · Trợ giúp và riêng tư

Hôm nay · 12,66 GB · Đã nhận dữ liệu

- Xem báo cáo → R06  
- Xóa lịch sử → F07  
- Quay lại → F03

### F07 · Xóa lịch sử trên máy này?

Cả hai · Trợ giúp và riêng tư

Chỉ xóa báo cáo. Tệp đã nhận vẫn còn.

- Giữ lại → F06  
- Xóa lịch sử → F09

### F08 · Dọn 84 MB tệp tạm?

Cả hai · Trợ giúp và riêng tư

Chỉ dọn phần dư của các phiên đã đóng.

- Dọn tệp tạm → F11  
- Quay lại → F05

### F09 · Chưa có lịch sử

Cả hai · Trợ giúp và riêng tư

Báo cáo mới sẽ xuất hiện tại đây.

- Về trang chính → H01

### F10 · Quyền của MoveLook

Cả hai · Hệ thống · Trợ giúp và riêng tư

Kiểm tra từng quyền trong Cài đặt hệ thống.

- Quay lại → F05

### F11 · Đã dọn 84 MB

Cả hai · Trợ giúp và riêng tư

Các phiên đang chuyển được giữ nguyên.

- Xong → F05

### L01 · Album ảnh

Nhận · Chọn theo nội dung

Chọn từng album hoặc mở để xem ảnh.

- Camera → L02  
- Ảnh chụp màn hình → L03  
- Đã chọn → D03

### L02 · Camera

Nhận · Chọn theo nội dung

Chọn ảnh cần chuyển.

- Xem ảnh → L04  
- Album khác → L01  
- Xong → D03

### L03 · Ảnh chụp màn hình

Nhận · Chọn theo nội dung

Kiểm tra nội dung riêng tư trước khi chia sẻ.

- Xem ảnh → L04  
- Quay lại → L01

### L04 · Thông tin ảnh

Nhận · Chọn theo nội dung

IMG_0205.HEIC · 3,8 MB · Ảnh gốc

- Giữ lựa chọn → L02  
- Ảnh chưa tải về → S05

### L05 · Video

Nhận · Chọn theo nội dung

Chọn video theo kích thước.

- Chi tiết video → L06  
- Bộ lọc → L17  
- Xong → D03

### L06 · Thông tin video

Nhận · Chọn theo nội dung

VID_0072.MOV · 842 MB · 04:12

- Quay lại → L05  
- Định dạng không hỗ trợ → L19

### L07 · Danh bạ

Nhận · Chọn theo nội dung

Chọn liên hệ cần thêm vào máy nhận.

- Kiểm tra liên hệ trùng → L08  
- Xong → D03

### L08 · Liên hệ có thể trùng

Nhận · Chọn theo nội dung

Cùng tên nhưng khác số. Không tự gộp hai liên hệ.

- Giữ cả hai → L07  
- Bỏ bản nhận → L07

### L09 · Tài liệu

Nhận · Chọn theo nội dung

Thư mục tương đối được giữ khi có quyền ghi.

- Mở thư mục → L10  
- Tìm tệp → L16  
- Xong → D03

### L10 · Documents

Nhận · Chọn theo nội dung

Các tệp trong thư mục đã chia sẻ.

- Chi tiết tệp → L11  
- Quay lại → L09

### L11 · Thông tin tệp

Nhận · Chọn theo nội dung

Lịch trình.pdf · 2,4 MB · Documents

- Trở về thư mục → L10  
- Tên đã tồn tại → D13

### L12 · Nhạc và bản ghi

Nhận · Chọn theo nội dung

Chỉ tệp âm thanh được phép xuất.

- Quản lý quyền → P29  
- Xong → D03

### L13 · Lịch

Nhận · Chọn theo nội dung

Giữ múi giờ và quy tắc lặp khi định dạng hỗ trợ.

- Quyền ghi lịch → P24  
- Xong → D03

### L14 · Ghi chú đã xuất

Nhận · Chọn theo nội dung

Chọn tệp đã xuất từ ứng dụng ghi chú.

- Chọn nguồn → P12  
- Xong → D03

### L15 · Chọn ứng dụng

Nhận · Chọn theo nội dung

Gợi ý cài lại, không gồm tài khoản và dữ liệu riêng.

- Chi tiết tương thích → L20  
- Xong → D03

### L16 · Tìm trong dữ liệu

Nhận · Chọn theo nội dung

Tìm theo tên trong danh sách đã được phép chia sẻ.

- Bộ lọc → L17  
- Quay lại → D03

### L17 · Lọc và sắp xếp

Nhận · Chọn theo nội dung

Chọn tiêu chí cho danh sách hiện tại.

- Áp dụng → L16  
- Bỏ bộ lọc → L16

### L18 · Hình nền

Nhận · Chọn theo nội dung

Lưu ảnh gốc nếu có. Cài đặt hình nền cần thao tác trên máy nhận.

- Giữ ảnh → D03  
- Xem giới hạn → D14

### L19 · Không phát được bản gốc

Nhận · Chọn theo nội dung

Có thể lưu tệp gốc mà không chuyển đổi.

- Giữ bản gốc → D07  
- Bỏ qua → D08

### L20 · Đối chiếu ứng dụng

Nhận · Chọn theo nội dung

Kiểm tra nhà phát hành trước khi mở cửa hàng.

- Quay lại → L15  
- Bỏ ứng dụng này → D03

### B01 · Máy gửi dùng hệ nào?

Nhận · Thiết bị và kết nối nâng cao

Chọn khi không nhận diện được tự động.

- Android → B02  
- iPhone → B03  
- Quay lại → H01

### B02 · Từ Android

Nhận · Thiết bị và kết nối nâng cao

Mở MoveLook trên máy gửi và chọn Gửi.

- Quét mã → U02  
- Thử cáp → K10  
- Chưa có app → H04

### B03 · Từ iPhone

Nhận · Thiết bị và kết nối nâng cao

Mở MoveLook trên iPhone và chọn Gửi.

- Quét mã → U02  
- Chưa có app → H04  
- Dữ liệu iCloud → B04

### B04 · Ảnh đang ở iCloud

Gửi · Thiết bị và kết nối nâng cao

Chọn ảnh trong thư viện. Hệ thống tải bản gốc khi có mạng.

- Chọn ảnh → P10  
- Chưa có mạng → B05

### B05 · Đang chờ mạng

Gửi · Thiết bị và kết nối nâng cao

Các bản gốc chưa tải sẽ không được tính là đã gửi.

- Thử lại → B04  
- Chỉ dùng tệp có sẵn → P19

### B06 · Đang chọn đường truyền

Cả hai · Thiết bị và kết nối nâng cao

Đối chiếu khả năng kết nối trên cả hai máy.

- Có mạng chung → K07  
- Android trực tiếp → P07  
- Không có tuyến → K08

### B07 · Cần mở khóa thiết bị

Cả hai · Thiết bị và kết nối nâng cao

Mở khóa bằng phương thức của hệ điều hành.

- Đã mở khóa → T06  
- Cần hỗ trợ → F02

### B08 · Phiên khôi phục đã hết hạn

Cả hai · Thiết bị và kết nối nâng cao

Cần ghép lại để tiếp tục với cùng thiết bị.

- Ghép lại → H01  
- Dọn bản tạm → F08

### B09 · Liên kết không còn hiệu lực

Nhận · Thiết bị và kết nối nâng cao

Yêu cầu máy gửi mở mã mới.

- Quét lại → H03  
- Trợ giúp → F01

### B10 · Đổi sang cáp?

Cả hai · Thiết bị và kết nối nâng cao

Chỉ đổi sau khi xác minh đúng máy đang chuyển.

- Xác minh lại → T06  
- Giữ kết nối → T01

### G01 · Ảnh đã lưu

Nhận · Đối soát sau chuyển

Kiểm tra tên và số lượng ảnh đã nhập.

- Xem thông tin → L04  
- Báo cáo → R05

### G02 · Video đã lưu

Nhận · Đối soát sau chuyển

Đối chiếu video theo kích thước.

- Xem thông tin → L06  
- Báo cáo → R05

### G03 · Liên hệ đã thêm

Nhận · Đối soát sau chuyển

Kiểm tra các liên hệ đã được ghi.

- Báo cáo → R05

### G04 · Tệp đã lưu

Nhận · Đối soát sau chuyển

Các tệp đã được ghi thành công.

- Chi tiết tệp → L11  
- Báo cáo → R05

### G05 · Đã giữ bản có sẵn

Nhận · Đối soát sau chuyển

Các bản có nội dung giống nhau được bỏ qua theo lựa chọn.

- Báo cáo → R06

### G06 · Mục bị bỏ qua

Nhận · Đối soát sau chuyển

Các mục này ở ngoài phạm vi chuyển.

- Xem giới hạn → D14  
- Báo cáo → R06

### G07 · Lỗi theo từng mục

Nhận · Đối soát sau chuyển

Chỉ thử lại các mục chưa hoàn tất.

- Thử lại → R07  
- Cần quyền ghi → R08  
- Báo cáo → R04

### G08 · Cần máy gửi để thử lại

Nhận · Đối soát sau chuyển

Dữ liệu tạm không còn trên máy nhận.

- Ghép lại → T06  
- Kết thúc → R10

### G09 · Xuất báo cáo

Nhận · Đối soát sau chuyển

Chỉ gồm tổng số và trạng thái, không có tên tệp hay tài khoản.

- Lưu bản tóm tắt → G10  
- Hủy → R06

### G10 · Đã tạo bản tóm tắt

Nhận · Đối soát sau chuyển

Bản xem thử không ghi tệp ra thiết bị.

- Báo cáo → R06  
- Xong → H01

### X01 · Hiển thị và thao tác

Cả hai · Cá nhân hóa và hỗ trợ

Tùy chỉnh cách xem tiến độ.

- Chuyển động → X02  
- Trợ năng → X03  
- Cài đặt → F03

### X02 · Chuyển động

Cả hai · Cá nhân hóa và hỗ trợ

Thiết lập giảm chuyển động của hệ thống luôn được ưu tiên.

- Quay lại → X01

### X03 · Hỗ trợ thao tác

Cả hai · Cá nhân hóa và hỗ trợ

Dùng cỡ chữ và trình đọc của hệ thống.

- Máy gửi khó chạm → F02  
- Quay lại → X01

### X04 · Loại thông báo

Cả hai · Cá nhân hóa và hỗ trợ

Quyền hệ thống quyết định thông báo có hiển thị hay không.

- Mở Cài đặt → F04  
- Quay lại → F03

### X05 · Dữ liệu tạm

Cả hai · Cá nhân hóa và hỗ trợ

Không dọn dữ liệu của phiên đang hoạt động.

- Dọn phần còn dư → F08  
- Quay lại → F05

### X06 · Lưu báo cáo trên máy

Cả hai · Cá nhân hóa và hỗ trợ

Chỉ lưu thông tin tóm tắt. Có thể xóa lịch sử bất cứ lúc nào.

- Xem lịch sử → F06  
- Quay lại → F05

### X07 · Về MoveLook

Cả hai · Cá nhân hóa và hỗ trợ

Bản thiết kế V24 · Dữ liệu thử nghiệm.

- Khả năng chuyển → X08  
- Trợ giúp → F01

### X08 · Có thể chuyển gì?

Cả hai · Cá nhân hóa và hỗ trợ

Bảng minh họa phụ thuộc quyền và hệ điều hành.

- Khác hệ điều hành → D14  
- Quay lại → X07

### X09 · Chẩn đoán kết nối

Cả hai · Cá nhân hóa và hỗ trợ

Kiểm tra điện thoại, đường truyền và quyền truy cập.

- Xem hướng dẫn → K09  
- Quay lại → F01

### X10 · Gửi phản hồi

Cả hai · Cá nhân hóa và hỗ trợ

Bản mẫu không gửi báo cáo hoặc thông tin cá nhân ra ngoài.

- Kiểm tra nội dung → X09  
- Hủy → F01

### U01 · Chuẩn bị gửi

Gửi · Quyền và giới hạn

Quyền đọc trước khi hiện mã.

- Đã cấp đủ → P19  
- Từ chối → U03

### U02 · Chuẩn bị nhận

Nhận · Quyền và giới hạn

Quyền lưu và ghép máy.

- Đã cấp đủ → H03  
- Từ chối → U03

### U03 · Thiếu quyền truy cập

Cả hai · Quyền và giới hạn

Chỉ hiện Thử lại nếu hệ thống còn cho phép yêu cầu.

- Thử lại → P10  
- Mở Cài đặt → U04  
- Hủy → H01

### U04 · Bật lại trong Cài đặt

Cả hai · Hệ thống · Quyền và giới hạn

Mở quyền của MoveLook và kiểm tra khi quay về.

- Đã bật → U10  
- Vẫn tắt → U03

### U05 · Cần lưu ý

Nhận · Quyền và giới hạn

Chạm dấu ! để xem lý do.

- Quay lại → D03

### U06 · Có thể chuyển

Nhận · Quyền và giới hạn

Chỉ gồm nhóm có định dạng hoặc cách xuất phù hợp.

- Quay lại → D03

### U07 · Tài khoản

Nhận · Quyền và giới hạn

Google · Gmail và Microsoft · Outlook là ví dụ. Máy gửi xác nhận từng yêu cầu.

- Tiếp tục → D07  
- Quay lại → D03

### U08 · Màn hình chính

Nhận · Quyền và giới hạn

Không áp dụng bố cục giữa hai hệ điều hành. Có thể giữ ảnh chụp bố cục để tham khảo.

- Đã hiểu → D03

### U09 · Xác nhận tiếp theo

Gửi · Quyền và giới hạn

Microsoft · Outlook. Chưa truyền dữ liệu trước khi đủ xác nhận.

- Xác nhận → T01  
- Từ chối → A03

### U10 · Kiểm tra quyền

Cả hai · Quyền và giới hạn

Ứng dụng tự kiểm tra khi bạn quay lại.

- Đã cấp → H02  
- Vẫn bị chặn → U04