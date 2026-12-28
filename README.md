# Quét Tài Liệu

Ứng dụng iPhone quét giấy tờ thành PDF. Cần iOS 17 trở lên (iPhone 12 Pro Max dùng được).

## Tính năng

| Yêu cầu | Trong ứng dụng |
| --- | --- |
| Nhận diện mép giấy, cắt | Tự động khi quét bằng camera và khi chọn ảnh có sẵn; kéo lại bốn góc bằng **Cắt lại** |
| Chỉnh màu, tương phản, khử bóng | Tự động; đổi được giữa Màu rõ nét, Xám, Đen trắng, Ảnh gốc |
| Xoá chữ viết tay | Tự xoá bút xanh, đen, đỏ, xanh lá mà giữ chữ in; chỗ còn sót thì tô bằng **Bút xoá**. Ảnh gốc luôn được giữ để lấy lại |
| Trích xuất chữ | Tiếng Việt và các ngôn ngữ iOS hỗ trợ, chạy ngay trên máy, không cần mạng |
| Gộp nhiều ảnh thành PDF | Quét nhiều trang hoặc chọn tối đa 50 ảnh một lần; kéo thả để đổi thứ tự |
| PDF tìm kiếm được | PDF có lớp chữ ẩn, bôi đen và tìm kiếm được |
| Gửi email, Zalo | Nút **Email** đính kèm sẵn PDF; nút **Gửi PDF** mở bảng chia sẻ của iOS để chọn Zalo |

Chưa có: tự động đồng bộ lên đám mây. Muốn lưu lên iCloud Drive, bấm **Gửi PDF** rồi chọn **Lưu vào Tệp**.

### Xoá chữ viết tay

- **Một trang:** mở trang, bấm **Xoá viết tay**. Bút xanh được xoá sẵn; bật thêm **Bút đen**, **Bút đỏ** hoặc **Xanh lá** nếu cần. Chỗ còn sót thì chọn **Bút xoá** rồi tô lên. **Lấy lại** để khôi phục chỗ bị xoá nhầm.
- **Cả tài liệu:** mở tài liệu, bấm **⋯ › Xoá chữ viết tay**.
- **Tự động cho trang mới:** bật **Cài đặt › Tự xoá mực bút xanh**.

Mực màu được nhận theo màu, nên chữ in, logo màu xanh cũng bị xoá theo bút xanh, và con dấu đỏ bị xoá theo bút đỏ. Bút đen và bút chì cùng màu với chữ in nên được nhận theo hình dáng nét, bằng một mạng nơ-ron nhỏ chạy ngay trên máy; cách này có thể nhầm, hãy xem lại trang sau khi xoá. Dùng **Lấy lại** để giữ những chỗ bị xoá nhầm.

## Cài lên iPhone từ máy Windows

App iPhone chỉ build được trên macOS, nên việc build chạy trên máy macOS của GitHub.

### 1. Build file IPA

1. Tạo một repository trống tại <https://github.com/new>.
2. Đẩy thư mục này lên repository đó.
3. Mở tab **Actions**, đợi lượt chạy **Build iOS** xong, tải **QuetTaiLieu-ipa** và giải nén để lấy `QuetTaiLieu.ipa`.

Repository công khai được dùng máy build miễn phí. Repository riêng tư có giới hạn số phút mỗi tháng, và máy macOS trừ phút nhanh hơn máy thường.

### 2. Cài bằng Sideloadly

1. Cài iTunes và iCloud bản tải từ trang của Apple (không dùng bản Microsoft Store), rồi cài [Sideloadly](https://sideloadly.io).
2. Cắm iPhone vào máy tính, mở khoá và chọn **Tin cậy**.
3. Kéo `QuetTaiLieu.ipa` vào Sideloadly, nhập Apple ID, bấm **Start**. Nên dùng một Apple ID phụ, vì Sideloadly là phần mềm của bên thứ ba.
4. Trên iPhone, vào **Cài đặt › Cài đặt chung › VPN & Quản lý thiết bị** và tin cậy Apple ID vừa dùng.
5. Vào **Cài đặt › Quyền riêng tư & Bảo mật › Chế độ nhà phát triển**, bật lên và khởi động lại máy.

Với Apple ID miễn phí, ứng dụng hết hạn sau **7 ngày**. Cắm máy và cài lại bằng đúng Apple ID đó, đừng xoá ứng dụng trước, để giữ nguyên tài liệu. Tài khoản Apple Developer trả phí (99 USD/năm) kéo dài thời hạn lên một năm.

### Nếu có máy Mac

```sh
brew install xcodegen
xcodegen generate
open QuetTaiLieu.xcodeproj
```

Chọn Team trong **Signing & Capabilities**, chọn iPhone rồi bấm Run.

## Không thấy Zalo trong bảng chia sẻ?

Vuốt hàng biểu tượng ứng dụng sang trái, bấm **Thêm** và bật Zalo. Zalo phải được cài và đăng nhập trước.

## Cấu trúc mã

- `App/Imaging`: tìm mép giấy, nắn phẳng, khử bóng, xoá chữ viết tay (`InkEraser` theo màu, `HandwritingFinder` theo hình dáng)
- `App/OCR`: nhận dạng chữ
- `App/PDF`: gộp trang và tạo PDF
- `App/Storage`: lưu tài liệu, cài đặt
- `App/Views`, `App/System`: giao diện, camera, chia sẻ
- `Tests`: kiểm thử, chạy tự động sau mỗi lần đẩy mã
