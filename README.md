# UTAR Attendance App (`utar_attendance_app`)

Standalone, lightweight Flutter Android client focused exclusively on **UTAR attendance** (`CMNTID_UTAR = 78`), compatible with the HiHive backend without community/chat/marketplace bloat.

<p>
  <a href="https://github.com/Cloudy0717/utar-attendance-app/releases/latest/download/utar-attendance-app.apk">
    <img src="assets/download-button.svg" width="380" height="96" alt="Download the latest APK">
  </a>
</p>

[Download the latest APK](https://github.com/Cloudy0717/utar-attendance-app/releases/latest/download/utar-attendance-app.apk) ·
[All releases](https://github.com/Cloudy0717/utar-attendance-app/releases)

## Features
- **Live Camera QR Scan & Scan From Gallery**: Supports UTAR `Q01` (Class), `E01` (Event), and `LQR` QR codes (`mobile_scanner` + `image_picker`), with genuine device GPS verification when required (`geolocator`), pinch-to-zoom & on-screen zoom slider (`-` / slider / `+` / reset) plus tap-to-focus, manual camera on/off toggle (Gallery scan remains available when camera is off), and automatic camera stop when switching away to other tabs or backgrounding the app.
- **QR Generator & Per-User SQLite QR Vault (`Generator`)**: Imports `Q01:*:<base64>`, `Q01<base64>`, or plaintext QR payloads, generates offset/count sequences with carousel preview and optional center logo, runs isolated cookie-free read-only `/QR` probing (`uid=""`, `token=""`), stores per-account QR vaults in SQLite, and supports double-confirmed check-in handoff.
- **Fixed Campus Block Location Switcher**: One-tap switching between live device GPS (`实时定位`) and fixed UTAR Kampar Block coordinates (`H`, `D`, `L`, `N`) directly on the scanner tab, plus custom Block presets with one-tap current GPS fill (`当前`).
- **Per-User Weak-Network Offline Queue & Auto-Resubmit**: Automatically queues scans per account in SQLite when offline or timed out, replays them (`networkMode = 1`) once connectivity returns, and exposes the queue & manual **Sync Now** via the AppBar badge button.
- **Local Attendance Receipts (`History`)**: Permanently stores per-account decoded attendance receipts locally with search, filter chips (`All` / `Recorded Success` / `Offline Replayed`), an inline **过滤 HTML / 原始 HTML** toggle, and one-tap import for legacy pre-v3 unowned receipts.
- **Direct Hive Store Portal (`Attendance`)**: Embeds HiHive Store (`HiveStoreURL`) with the full `ReactNativeWebView` JS bridge and safe token/cookie refresh sync, staying on the Hive Store main menu by default so both **QR Class Attendance Record** and **Apply Leave** / other store services stay directly accessible.
- **Account Login & Password Setup**: Official `/preLogin/login` (`PBEWithMD5AndDES`), `/preLogin/forgotPassword` email setup/reset, `/postLogin/getUserProfile`, and UTAR `@1utar.my` community binding verification (`/postLogin/onboardViaEmail`).

## Build & Verify
```powershell
$env:FLUTTER_ROOT = "C:\flutter-bin"
flutter pub get
flutter analyze
flutter test -r expanded
flutter build apk --release
```

Output APK: `build/app/outputs/flutter-apk/app-release.apk`
