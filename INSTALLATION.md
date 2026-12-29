# Cài đặt

Yêu cầu: macOS 14+, iOS 17+, hai máy cùng mạng Wi-Fi, Xcode để cài lên iPhone.

## 1. Mac

```bash
xcodebuild -scheme DeckLinkMac -configuration Release -derivedDataPath build.noindex/rel build
```

```bash
ditto "build.noindex/rel/Build/Products/Release/DeckLink Pro.app" "/Applications/DeckLink Pro.app"
```

Mở DeckLink Pro từ Applications, rồi làm ba việc:

1. **Tường lửa.** Nếu macOS hỏi có cho nhận kết nối đến không, chọn **Cho phép**. Nếu lỡ từ chối: Cài đặt hệ thống → Mạng → Tường lửa → Tuỳ chọn, thêm DeckLink Pro và cho phép.
2. **Accessibility.** Trong DeckLink Pro, mục Tổng quan, bấm **Cấp quyền…** và bật DeckLink Pro. Thiếu quyền này thì phím tắt, gõ chữ và bấm menu không chạy.
3. **Tự khởi động** (tuỳ ý): bật "Tự khởi động cùng macOS".

Khi mở khoá, ngủ hay điều khiển ứng dụng khác lần đầu, macOS có thể hỏi thêm quyền Tự động hoá.

## 2. iPhone

1. Cắm cáp, mở khoá, bấm **Tin cậy**. Bật Cài đặt → Quyền riêng tư & Bảo mật → **Chế độ nhà phát triển**, máy sẽ khởi động lại.
2. Mở `DeckLinkPro.xcodeproj`, chọn scheme **DeckLink**, chọn iPhone, bấm Run.
3. Lần đầu: Cài đặt → Cài đặt chung → VPN & Quản lý thiết bị → tin cậy nhà phát triển.
4. Khi app hỏi **Mạng cục bộ**, chọn Cho phép.

Tài khoản Apple miễn phí chỉ ký app trong **7 ngày** và tối đa 3 app trên một máy. Hết hạn thì cắm cáp và bấm Run lại; cấu hình không mất vì bản chính nằm trên Mac.

## 3. Ghép đôi

Trên Mac chọn **Ghép thiết bị mới…**. Trên iPhone chọn Mac trong danh sách và nhập 6 số. Mã hết hạn sau 3 phút hoặc 5 lần nhập sai. Nếu không thấy Mac, chọn **Nhập địa chỉ IP** (cổng 47800, IP xem ở mục Tổng quan).

## Gỡ bỏ

Thoát app, xoá `/Applications/DeckLink Pro.app`. Cấu hình nằm ở `~/Library/Application Support/DeckLinkPro`.
