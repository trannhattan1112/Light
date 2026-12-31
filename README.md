<div align="center">
  <img src="docs/icon.png" width="120" alt="Light">
  <h1>Light</h1>
  <p>Brightness control for external displays on your Mac.</p>
  <p>
    <a href="../../releases/latest/download/Light.zip"><b>Download for macOS</b></a>
    &nbsp;·&nbsp;
    <a href="#english">English</a>
    &nbsp;·&nbsp;
    <a href="#tiếng-việt">Tiếng Việt</a>
  </p>
  <p>
    <img src="docs/hud.png" width="330" alt="Light brightness indicator">
  </p>
</div>

<br>

## English

Light is a small menu bar app that sets the real brightness of your external display, the same as pressing the buttons on the monitor, with a slider or with your keyboard.

### Features

- A brightness slider in the menu bar, one for each display
- Hardware brightness for external monitors over DDC/CI (Dell, LG and others), and for Apple displays
- Software dimming for displays that do not support DDC
- F1 and F2, the brightness keys of Apple and third-party keyboards, and ⌃⌥↑ / ⌃⌥↓
- A Liquid Glass brightness indicator in the top-right corner, measured to match the macOS volume indicator
- Quick levels from 0 to 100%, a Dark Mode switch, and open at login

### Requirements

macOS 13 or later. Built and tested on Apple silicon (Mac Studio with a Dell U3223QE).

### Installation

**Using Terminal (recommended)**

Open the Terminal app, paste the line below and press Return. It downloads Light from this page, places it in Applications and opens it.

```bash
curl -L https://github.com/trannhattan1112/Light/releases/latest/download/Light.zip -o /tmp/Light.zip && ditto -x -k /tmp/Light.zip /Applications && open /Applications/Light.app
```

**Manual download**

1. Download [Light.zip](../../releases/latest/download/Light.zip) and unzip it.
2. Move Light to your Applications folder and open it.
3. Light is not yet notarized by Apple, so macOS will ask for confirmation the first time. Choose **Done**, then go to **System Settings → Privacy & Security** and select **Open Anyway**.

**First launch**

1. Click the sun icon in the menu bar and drag the slider.
2. To use F1 and F2, choose the permission item in the menu and turn on Light under **Input Monitoring**.
3. Quit Light from its menu and open it again.

### Privacy and safety

Light uses Input Monitoring only to know when a brightness key or F1 / F2 is pressed. It does not record, store or transmit what you type.

| | |
|---|---|
| Network access | None. Light never connects to the internet. |
| SHA-256 (version 1.10) | `f7f6c18147c60d736e5ed0273d8f858a4d2db41891d7836f480b9a6744242c46` |

### Build from source

Light is open source. You need macOS 13 or later and the Xcode Command Line Tools (`xcode-select --install`); the full Xcode app is not required.

```bash
git clone https://github.com/trannhattan1112/Light.git
cd Light
zsh build.sh
```

`build.sh` compiles `main.swift`, signs the app ad hoc and installs it to `/Applications/Light.app`. Each new build has a new signature, so macOS turns Input Monitoring off for it: remove Light from the list, add it again with **+**, then reopen Light.

| File | What it is |
|---|---|
| `main.swift` | The whole app: menu, DDC/CI brightness, keyboard keys, brightness indicator, About window |
| `build.sh` | Builds and installs `Light.app` |
| `VERSION`, `CHANGELOG.md` | Version number and update history |
| `icon/` | App icon and the script that draws it from `source.jpg` |

Issues and pull requests are welcome.

### License

[MIT](LICENSE) © 2026 Tran Nhat Tan

<br>

## Tiếng Việt

Light là một ứng dụng nhỏ trên thanh menu, chỉnh độ sáng thật của màn hình rời, giống như bấm nút trên màn hình, bằng thanh kéo hoặc bằng bàn phím.

### Tính năng

- Thanh kéo độ sáng trên thanh menu, mỗi màn hình một thanh
- Chỉnh độ sáng phần cứng cho màn hình rời qua DDC/CI (Dell, LG…) và cho màn hình Apple
- Làm tối bằng phần mềm cho màn hình không hỗ trợ DDC
- Phím F1, F2, phím độ sáng của bàn phím Apple và bàn phím rời, và ⌃⌥↑ / ⌃⌥↓
- Bảng độ sáng kiểu Liquid Glass ở góc trên bên phải, đo theo đúng bảng âm lượng của macOS
- Mức sáng nhanh từ 0 đến 100%, bật tắt Dark Mode, mở cùng lúc đăng nhập

### Yêu cầu

macOS 13 trở lên. Được xây dựng và chạy thử trên máy Apple silicon (Mac Studio với màn hình Dell U3223QE).

### Cài đặt

**Dùng Terminal (khuyên dùng)**

Mở ứng dụng Terminal, dán dòng dưới đây rồi nhấn Return. Lệnh này tải Light từ chính trang này, đặt vào Applications và mở ứng dụng.

```bash
curl -L https://github.com/trannhattan1112/Light/releases/latest/download/Light.zip -o /tmp/Light.zip && ditto -x -k /tmp/Light.zip /Applications && open /Applications/Light.app
```

**Tải thủ công**

1. Tải [Light.zip](../../releases/latest/download/Light.zip) rồi giải nén.
2. Chuyển Light vào thư mục Applications và mở ứng dụng.
3. Light chưa được Apple xác nhận, nên macOS sẽ hỏi lại ở lần mở đầu tiên. Chọn **Done**, sau đó vào **System Settings → Privacy & Security** và chọn **Open Anyway**.

**Lần mở đầu tiên**

1. Bấm biểu tượng mặt trời trên thanh menu và kéo thanh độ sáng.
2. Để dùng F1, F2: chọn mục cấp quyền trong menu và bật Light trong **Input Monitoring**.
3. Thoát Light từ menu của ứng dụng rồi mở lại.

### Quyền riêng tư và an toàn

Light dùng quyền Input Monitoring chỉ để biết khi nào phím độ sáng hoặc F1, F2 được nhấn. Ứng dụng không ghi lại, không lưu trữ và không truyền đi nội dung bạn gõ.

| | |
|---|---|
| Truy cập mạng | Không có. Light không bao giờ kết nối internet. |
| SHA-256 (phiên bản 1.10) | `f7f6c18147c60d736e5ed0273d8f858a4d2db41891d7836f480b9a6744242c46` |

### Tự build từ mã nguồn

Light là phần mềm mã nguồn mở. Bạn cần macOS 13 trở lên và Xcode Command Line Tools (`xcode-select --install`), không cần cài cả ứng dụng Xcode.

```bash
git clone https://github.com/trannhattan1112/Light.git
cd Light
zsh build.sh
```

`build.sh` biên dịch `main.swift`, ký ứng dụng và cài vào `/Applications/Light.app`. Mỗi lần build lại, macOS coi Light là ứng dụng mới và tắt quyền Input Monitoring: xoá Light khỏi danh sách, thêm lại bằng nút **+**, rồi mở lại Light.

| Tệp | Nội dung |
|---|---|
| `main.swift` | Toàn bộ ứng dụng: menu, chỉnh độ sáng qua DDC/CI, phím bàn phím, bảng độ sáng, cửa sổ Giới thiệu |
| `build.sh` | Build và cài `Light.app` |
| `VERSION`, `CHANGELOG.md` | Số phiên bản và lịch sử cập nhật |
| `icon/` | Icon ứng dụng và đoạn mã vẽ icon từ `source.jpg` |

Mọi góp ý (issue) và đóng góp mã (pull request) đều được hoan nghênh.

### Giấy phép

[MIT](LICENSE) © 2026 Tran Nhat Tan

<br>

---

<div align="center">
  <img src="docs/about.png" width="300" alt="About Light">
  <p>Designed by Tran Nhat Tan<br>Light™ · © 2026</p>
  <p><sub>Light is free and open source under the MIT License.</sub></p>
</div>
