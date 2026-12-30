# eGov (iOS và Android, dùng cá nhân)

App chỉ đọc, theo dõi văn bản đến, văn bản đi và lịch họp trên eGov Lào Cai. Không phải sản phẩm chính thức của eGov.

**Kho này công khai. Tuyệt đối không đưa dữ liệu eGov thật vào mã, kiểm thử hay log.**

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

- **Mặc định:** iOS tự quyết định lúc nào chạy, có thể cách nhau nhiều giờ. Cần bật **Làm mới ứng dụng trong nền**. Mỗi lượt đọc văn bản đến và đi trước, còn thời gian thì đọc lịch họp.
- **Luôn chạy ngầm** (bánh răng, mặc định tắt): app phát âm thanh câm để không bị tạm dừng và tự kiểm tra khoảng 15 phút một lần. Tốn pin hơn.
- **Phím tắt** (ít tốn pin): trong ứng dụng Phím tắt của iOS, tạo Tự động hoá theo giờ, chọn Chạy ngay và lệnh **Kiểm tra eGov**. App đọc ở nền khoảng 25 giây rồi ngủ tiếp.
- Vuốt tắt hẳn app thì cả hai cách đều ngừng. Lời nhắc họp đã đặt sẵn vẫn báo đúng giờ.

## Bản Android

- Mã trong `android/` (Kotlin, Jetpack Compose), dùng chung `Resources/reader.js` với bản iOS. Android 8 trở lên.
- Lấy APK: **Actions > Android > lượt mới nhất > Artifacts > eGov-apk**.
- Khoá ký nằm ở `android/keystore/` trên máy của chủ kho (không đưa lên Git) và trong Secrets `EGOV_KEY_P12`, `EGOV_KEY_PASSWORD`. Mất khoá thì bản sau không cài đè được.
- Chạy nền: Android tự gọi khoảng 15 phút một lần; **Luôn chạy ngầm** dùng thông báo cố định để không bị dừng.
- `.docx`, `.xlsx` xem nhanh trong app (chữ và bảng); tệp Office khác mở bằng ứng dụng khác.

## Mã nguồn

| Tệp | Việc |
|---|---|
| `project.yml` | Cấu hình XcodeGen, Info.plist |
| `Resources/reader.js` | Đọc nội dung đang hiển thị trên trang |
| `Sources/Reader.swift` | WebView ẩn, chờ kết quả ổn định, phát hiện hết phiên |
| `Sources/AppModel.swift` | Điều phối kiểm tra, lưu, đăng nhập, xoá |
| `Sources/BackgroundRefresh.swift` | Lượt nền do iOS cho chạy |
| `Sources/KeepAlive.swift` | Công tắc Luôn chạy ngầm |
| `Sources/Notifier.swift` | Thông báo và nhắc họp |
| `Tests/` | Kiểm thử bằng dữ liệu bịa |
