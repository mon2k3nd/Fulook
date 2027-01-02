package com.movelook.core.model

/**
 * Exact 14 platform boundaries and manual transfer guides from docs/06-MANUAL.md and contracts/resources.json,
 * dynamically adapted for the sender/receiver OS pair (compat26).
 */
object LimitationsCatalog {
    fun buildForPair(
        senderPlatform: PlatformKind,
        receiverPlatform: PlatformKind,
    ): List<LimitationNotice> {
        val sameOs = senderPlatform == receiverPlatform
        val dstAndroid = receiverPlatform == PlatformKind.Android
        return listOf(
            LimitationNotice(
                index = 0,
                title = "Màn hình chính",
                iconName = "phone",
                shortWhy = if (sameOs) "Cần công cụ hệ thống" else "Cần tự sắp xếp",
                detailedReason = if (sameOs) {
                    "Cùng hệ điều hành chưa đủ để MoveLook áp dụng bố cục. Cần quy trình khôi phục của hệ thống hoặc launcher hỗ trợ."
                } else {
                    "MoveLook không đọc được vị trí từng biểu tượng trên máy gửi."
                },
                actionGuidance = "Giữ một ảnh chụp màn hình để sắp xếp lại.",
                manualSteps = listOf(
                    "Chụp từng trang màn hình chính trên máy gửi.",
                    "Trên máy nhận, nhấn giữ và kéo từng biểu tượng đến vị trí tương ứng.",
                ),
            ),
            LimitationNotice(
                index = 1,
                title = "Widget",
                iconName = "phone",
                shortWhy = "Không tương thích",
                detailedReason = "Widget phụ thuộc ứng dụng và trình khởi chạy trên máy nhận.",
                actionGuidance = "Cài lại ứng dụng rồi thêm widget trên máy nhận.",
                manualSteps = listOf(
                    "Cài ứng dụng đi kèm tiện ích.",
                    "Nhấn giữ vùng trống trên màn hình chính, tìm mục thêm tiện ích.",
                    "Chọn kích thước và đặt vào vị trí mong muốn.",
                ),
            ),
            LimitationNotice(
                index = 2,
                title = "Cài đặt hệ thống",
                iconName = "file",
                shortWhy = "Hệ thống quản lý",
                detailedReason = "MoveLook không được ghi toàn bộ tùy chỉnh hệ thống của điện thoại khác.",
                actionGuidance = "Kiểm tra công cụ chuyển máy chính thức khi thiết lập thiết bị.",
                manualSteps = listOf(
                    "Trên máy gửi, ghi lại cỡ chữ, âm thanh, chế độ tập trung và giao diện đang dùng.",
                    "Mở Cài đặt trên máy nhận, tìm từng mục để áp dụng lại.",
                ),
            ),
            LimitationNotice(
                index = 3,
                title = "Mạng và mật khẩu Wi-Fi",
                iconName = "wifi",
                shortWhy = "Dữ liệu được bảo vệ",
                detailedReason = "MoveLook không đọc hay xuất mật khẩu đã lưu.",
                actionGuidance = "Dùng tính năng chia sẻ Wi-Fi của thiết bị nếu có.",
                manualSteps = listOf(
                    "Mở thông tin mạng trên máy đã kết nối.",
                    "Nếu có nút Chia sẻ, dùng tính năng đó với máy nhận. Nếu không, nhập mật khẩu trực tiếp trên máy nhận.",
                ),
            ),
            LimitationNotice(
                index = 4,
                title = "Tin nhắn SMS",
                iconName = "file",
                shortWhy = if (dstAndroid) "Cần luồng nhập hợp lệ" else "Thiếu hỗ trợ hệ thống",
                detailedReason = if (dstAndroid) {
                    "Không có quyền nhập SMS trong phiên này. Kiểm tra công cụ thiết lập Android."
                } else {
                    "Cặp thiết bị này không có luồng nhập tin nhắn được cấp phép."
                },
                actionGuidance = "Kiểm tra công cụ chuyển máy tích hợp của hệ điều hành.",
                manualSteps = listOf(
                    "Kiểm tra công cụ chuyển dữ liệu chính thức khi thiết lập máy nhận.",
                    "Nếu máy đã thiết lập xong, kiểm tra lựa chọn đồng bộ của nhà cung cấp. Không xóa máy chỉ để thử lại.",
                ),
            ),
            LimitationNotice(
                index = 5,
                title = "Nhật ký cuộc gọi",
                iconName = "phone",
                shortWhy = "Quyền hệ thống",
                detailedReason = "Phiên này không có quyền nhập lịch sử cuộc gọi vào máy nhận.",
                actionGuidance = "Dùng tính năng khôi phục của thiết bị nếu được hỗ trợ.",
                manualSteps = listOf(
                    "Kiểm tra bản sao lưu do hệ điều hành hỗ trợ.",
                    "Nếu không có tùy chọn nhập, giữ lại lịch sử trên máy gửi.",
                ),
            ),
            LimitationNotice(
                index = 6,
                title = "Dữ liệu trong ứng dụng",
                iconName = "file",
                shortWhy = "Vùng lưu trữ riêng",
                detailedReason = "Ứng dụng khác quản lý nội dung, phiên đăng nhập và bản sao lưu của họ.",
                actionGuidance = "Dùng tính năng đồng bộ hoặc xuất dữ liệu trong ứng dụng đó.",
                manualSteps = listOf(
                    "Mở ứng dụng trên máy gửi. Tìm Sao lưu, Đồng bộ hoặc Chuyển thiết bị.",
                    "Làm theo hướng dẫn riêng của ứng dụng. Kiểm tra nội dung trên máy nhận trước khi đăng xuất ở máy gửi.",
                ),
            ),
            LimitationNotice(
                index = 7,
                title = "Thư mục bảo mật",
                iconName = "file",
                shortWhy = "Vùng lưu trữ riêng",
                detailedReason = "Không thể rà soát nội dung bảo mật của máy gửi từ phiên này.",
                actionGuidance = "Kiểm tra phương thức xuất được hệ thống hỗ trợ trên máy gửi.",
                manualSteps = listOf(
                    "Mở vùng bảo mật bằng phương thức xác thực của thiết bị.",
                    "Chỉ dùng công cụ sao lưu hoặc chuyển được nhà sản xuất hỗ trợ. Không đưa tệp riêng tư vào thư mục công khai.",
                ),
            ),
            LimitationNotice(
                index = 8,
                title = "Thiết bị Bluetooth",
                iconName = "wifi",
                shortWhy = "Cần ghép lại",
                detailedReason = "Khóa ghép nối không chuyển qua phiên này.",
                actionGuidance = "Kết nối lại phụ kiện trên máy nhận.",
                manualSteps = listOf(
                    "Đưa phụ kiện vào chế độ ghép đôi.",
                    "Mở Bluetooth trên máy nhận, chọn đúng phụ kiện rồi xác nhận.",
                ),
            ),
            LimitationNotice(
                index = 9,
                title = "Báo thức",
                iconName = "file",
                shortWhy = if (dstAndroid) "Thiết lập có xác nhận" else "Không có đích ghi",
                detailedReason = if (dstAndroid) {
                    "Có thể đề nghị đặt lại báo thức nếu có dữ liệu nguồn và ứng dụng Đồng hồ hỗ trợ. Phiên này chưa có dữ liệu báo thức có thể đọc."
                } else {
                    "Không thể ghi trực tiếp vào ứng dụng đồng hồ của máy nhận."
                },
                actionGuidance = "Tạo lại các báo thức cần dùng trên máy nhận.",
                manualSteps = listOf(
                    "Ghi lại giờ, các ngày lặp và âm báo.",
                    "Mở Đồng hồ trên máy nhận, tạo báo thức rồi kiểm tra lần đổ chuông tiếp theo.",
                ),
            ),
            LimitationNotice(
                index = 10,
                title = "eSIM",
                iconName = "phone",
                shortWhy = "Nhà mạng quản lý",
                detailedReason = "Hồ sơ eSIM không phải là tệp có thể sao chép.",
                actionGuidance = "Sử dụng quy trình chuyển eSIM của nhà mạng hoặc thiết bị.",
                manualSteps = listOf(
                    "Kiểm tra nhà mạng có hỗ trợ chuyển eSIM trên cặp máy này không.",
                    "Dùng mục thêm eSIM hoặc liên hệ nhà mạng. Kiểm tra nghe gọi trước khi gỡ cấu hình cũ.",
                ),
            ),
            LimitationNotice(
                index = 11,
                title = "Mật khẩu và khóa đăng nhập",
                iconName = "user",
                shortWhy = "Dữ liệu được bảo vệ",
                detailedReason = "Không đọc mật khẩu, mã xác thực hay phiên đăng nhập.",
                actionGuidance = "Dùng trình quản lý mật khẩu và xác minh trên máy nhận.",
                manualSteps = listOf(
                    "Mở trình quản lý mật khẩu bạn đang sử dụng.",
                    "Đăng nhập trên máy nhận và xác thực bằng phương thức chính thức. Không gửi mật khẩu hoặc mã xác nhận qua MoveLook.",
                ),
            ),
            LimitationNotice(
                index = 12,
                title = "Ứng dụng không có bản phù hợp",
                iconName = "phone",
                shortWhy = if (sameOs) "Chưa có bản tương thích" else "Không tương thích",
                detailedReason = if (sameOs) {
                    "Một gói ứng dụng không phù hợp phiên bản hệ điều hành hoặc kiến trúc phần cứng của máy nhận."
                } else {
                    "Không tìm được bản cài tương thích trên cửa hàng của máy nhận."
                },
                actionGuidance = "Kiểm tra cửa hàng ứng dụng chính thức.",
                manualSteps = listOf(
                    "Kiểm tra tên ứng dụng và nhà phát hành trong cửa hàng chính thức.",
                    "Nếu chưa hỗ trợ, tìm bản web chính thức hoặc xuất nội dung trên máy gửi.",
                ),
            ),
            LimitationNotice(
                index = 13,
                title = "Video được bảo vệ",
                iconName = "video",
                shortWhy = "Nội dung có bản quyền",
                detailedReason = "Tệp ngoại tuyến bị giới hạn bởi giấy phép DRM của ứng dụng phát video.",
                actionGuidance = "Mở dịch vụ trên máy nhận để tải lại nếu giấy phép cho phép.",
                manualSteps = listOf(
                    "Mở dịch vụ đã cung cấp video.",
                    "Đăng nhập đúng tài khoản và kiểm tra nút tải xuống. Một số nội dung chỉ cho xem trực tuyến.",
                ),
            ),
        )
    }
}
