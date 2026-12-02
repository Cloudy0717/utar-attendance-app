# UTAR Attendance App (`utar_attendance_app`)

Standalone, lightweight Flutter Android client focused exclusively on **UTAR attendance** (`CMNTID_UTAR = 78`), compatible with the HiHive backend without community/chat/marketplace bloat.

<p>
  <a href="https://github.com/Cloudy0717/utar-attendance-app/releases/latest/download/utar-attendance-app.apk">
    <img src="https://img.shields.io/badge/Download_APK-v1.0.2-2ea44f?style=for-the-badge&logo=android&logoColor=white" alt="Download APK" />
  </a>
  <a href="https://github.com/Cloudy0717/utar-attendance-app/releases/latest">
    <img src="https://img.shields.io/badge/GitHub-Releases-1E3A5F?style=for-the-badge&logo=github&logoColor=white" alt="GitHub Releases" />
  </a>
</p>

## Download

- **[Download Latest APK (v1.0.2)](https://github.com/Cloudy0717/utar-attendance-app/releases/latest/download/utar-attendance-app.apk)**
- All versions & release notes: **[Releases](https://github.com/Cloudy0717/utar-attendance-app/releases)**

## Features
- **Live Camera QR Scan & Scan From Gallery**: Supports UTAR `Q01` (Class), `E01` (Event), and `LQR` QR codes (`mobile_scanner` + `image_picker`), with genuine device GPS verification when required (`geolocator`).
- **Fixed Campus Block Location Switcher**: One-tap switching between live device GPS (`实时定位`) and fixed UTAR Kampar Block coordinates (`H`, `D`, `L`, `N`) directly on the scanner tab, plus custom Block presets with one-tap current GPS fill (`当前`).
- **Weak-Network Offline Queue & Auto-Resubmit**: Automatically queues scans in SQLite when offline or timed out and replays them (`networkMode = 1`) once connectivity returns or via manual **Sync Now**.
- **Local Attendance Receipts (`History`)**: Permanently stores decoded attendance receipts locally with search, filter chips (`All` / `Recorded Success` / `Offline Replayed`), and an inline **过滤 HTML / 原始 HTML** toggle to inspect clean or raw server responses.
- **Direct Official Record (`Attendance`)**: Embeds HiHive Store (`HiveStoreURL`) with the full `ReactNativeWebView` JS bridge, safe token/cookie refresh sync, and auto-opens **QR Class Attendance Record**.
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
