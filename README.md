# Thông báo eGov (iOS, dùng cá nhân)

App chỉ đọc, theo dõi văn bản đến, văn bản đi và lịch họp trên eGov Lào Cai. Không phải sản phẩm chính thức của eGov.

**Kho này phải để PRIVATE. Không đưa dữ liệu eGov thật vào mã, kiểm thử hay log.**

## Lấy và cài IPA

1. Trên GitHub: **Actions > Build > lượt mới nhất > Artifacts > ThongBaoEGov-ipa**, tải về và giải nén.
2. IPA chưa ký. Cài từ Windows bằng Sideloadly hoặc AltStore với Apple ID của bạn. Apple ID miễn phí phải ký lại sau mỗi 7 ngày.
3. iOS 16 trở lên: bật **Cài đặt > Quyền riêng tư & Bảo mật > Chế độ nhà phát triển** nếu máy yêu cầu.

## Dùng

- Mở app, cho phép thông báo, bấm **Cần đăng nhập eGov**, tự đăng nhập, thấy trang chính thì bấm **Xong**.
- Tab Văn bản đến và Văn bản đi mặc định là toàn bộ văn bản: lần đầu app tải hết các trang của mục "Tất cả" (đã xem và chưa xem), lưu trên máy rồi xếp theo ngày; các lần sau chỉ tải phần mới, mới nhất trước; tìm theo trích yếu, số đi/số đến, số ký hiệu.
- Chạm vào một văn bản để đọc bằng giao diện iOS: tab **Nội dung** (PDF, Word, Excel, PowerPoint, ảnh) và tab **Thông tin**. Chạm vào trang PDF để đọc toàn màn hình; nút ••• có Tìm trong tệp và Mở trang eGov. Nút chia sẻ của iOS gửi tệp đang mở qua Zalo, Mail, Tệp…; app không tự gửi gì.
- Lần đọc đầu chỉ ghi nhớ. Từ lần sau mới báo mục mới.
- Biểu tượng bánh răng: nhật ký chạy nền, số lịch họp đã đặt nhắc, **Xoá dữ liệu**.

## Chạy nền

iOS tự quyết định lúc nào chạy, có thể cách nhau nhiều giờ. Cần bật **Làm mới ứng dụng trong nền**, không vuốt tắt hẳn app. Mỗi lượt chỉ đọc một danh sách, luân phiên. Lời nhắc họp đã đặt sẵn vẫn báo đúng giờ kể cả khi app không chạy.

## Mã nguồn

| Tệp | Việc |
|---|---|
| `project.yml` | Cấu hình XcodeGen, Info.plist |
| `Resources/reader.js` | Đọc nội dung đang hiển thị trên trang |
| `Sources/Reader.swift` | WebView ẩn, chờ kết quả ổn định, phát hiện hết phiên |
| `Sources/AppModel.swift` | Điều phối kiểm tra, lưu, đăng nhập, xoá |
| `Sources/BackgroundRefresh.swift` | BGAppRefreshTask |
| `Sources/Notifier.swift` | Thông báo và nhắc họp |
| `Tests/` | Kiểm thử bằng dữ liệu bịa |
