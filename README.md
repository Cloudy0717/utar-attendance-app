# UTAR Attendance App (`utar_attendance_app`)

Standalone, lightweight Flutter Android client focused exclusively on **UTAR attendance** (`CMNTID_UTAR = 78`), compatible with the HiHive backend without community/chat/marketplace bloat.

## Features
- **Live Camera QR Scan & Scan From Gallery**: Supports UTAR `Q01` (Class), `E01` (Event), and `LQR` QR codes (`mobile_scanner` + `image_picker`), with genuine device GPS verification when required (`geolocator`).
- **Weak-Network Offline Queue & Auto-Resubmit**: Automatically queues scans in SQLite when offline or timed out and replays them (`networkMode = 1`) once connectivity returns or via manual **Sync Now**.
- **Local Attendance Receipts (`History`)**: Permanently stores decoded attendance receipts locally with search & filter chips (`All` / `Recorded Success` / `Offline Replayed`) and support for `ROT:*:` redirect confirmation pages.
- **Direct Official Record (`Attendance`)**: Embeds HiHive Store (`HiveStoreURL`) with the full `ReactNativeWebView` JS bridge and auto-opens **QR Class Attendance Record**.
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
