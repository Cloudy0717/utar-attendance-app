import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:utar_attendance_app/models/attendance_record.dart';
import 'package:utar_attendance_app/models/user_session.dart';
import 'package:utar_attendance_app/screens/history_tab.dart';
import 'package:utar_attendance_app/screens/home_shell.dart';
import 'package:utar_attendance_app/screens/login_screen.dart';
import 'package:utar_attendance_app/screens/offline_queue_screen.dart';
import 'package:utar_attendance_app/screens/result_dialog.dart';
import 'package:utar_attendance_app/screens/scanner_tab.dart';
import 'package:utar_attendance_app/screens/webplugin_screen.dart';
import 'package:utar_attendance_app/services/attendance_service.dart';
import 'package:utar_attendance_app/services/auth_service.dart';
import 'package:utar_attendance_app/services/location_service.dart';
import 'package:utar_attendance_app/services/storage_service.dart';
import 'package:utar_attendance_app/services/webplugin_bridge.dart';
import 'package:utar_attendance_app/widgets/block_location_selector.dart';

void main() {
  testWidgets('LoginScreen displays @1utar.my form and password reset entry',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LoginScreen(onLoggedIn: (_) {}),
      ),
    );

    expect(find.text('UTAR Attendance'), findsOneWidget);
    expect(find.text('UTAR / HiHive Email'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('设置 / 重置密码 (Forgot Password)'), findsOneWidget);

    await tester.tap(find.text('Sign In to UTAR Attendance'));
    await tester.pump();
    expect(find.text('Please enter your @1utar.my email'), findsOneWidget);
  });

  testWidgets('AttendanceResultSheet renders structured Q01 receipt & offline banner',
      (WidgetTester tester) async {
    const receipt = AttendanceReceipt(
      qrType: 'Q01',
      isSuccess: true,
      title: 'Class Attendance Recorded',
      message: 'UCCD2502',
      fields: [
        AttendanceField(label: 'Course Code', value: 'UCCD2502'),
        AttendanceField(label: 'Group', value: 'T1'),
      ],
      rawResponse: 'raw',
      rawQrData: 'Q01raw',
      scannedAtIso: '2026-11-30T10:00:00.000',
      source: AttendanceSource.camera,
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AttendanceResultSheet(receipt: receipt),
        ),
      ),
    );

    expect(find.text('Class Attendance Recorded'), findsOneWidget);
    expect(find.text('UCCD2502'), findsOneWidget);
    expect(find.text('T1'), findsOneWidget);
    expect(find.text('Live Camera'), findsNothing);
    expect(find.textContaining('Q01 · Live Camera'), findsOneWidget);
    expect(find.text('Saved for Offline Resubmit'), findsNothing);

    const queued = OfflineAttendanceItem(
      userEmail: 'alice@1utar.my',
      kind: OfflineKind.scanHiveQr,
      qrType: 'Q01',
      decryptedQrPayload: 'x:*:1:*:Q01',
      gpsCoordinates: '3.04:*:101.79',
      rawQrData: 'Q01raw',
      webPluginType: 0,
      webPluginData: '',
      createdAtIso: '2026-11-30T10:05:00.000',
      source: AttendanceSource.gallery,
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AttendanceResultSheet(queuedOfflineItem: queued),
        ),
      ),
    );

    expect(find.text('Saved for Offline Resubmit'), findsOneWidget);
    expect(find.text('3.04, 101.79'), findsOneWidget);
  });

  testWidgets('BlockLocationSelector switches between live GPS and fixed Blocks',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LocationService.instance.resetForTest();
    await LocationService.instance.ensureLoaded();

    var switchedBackCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: BlockLocationSelector(
              gpsStatusLabel: '使用设备当前真实定位',
              refreshingGps: false,
              onRefreshGps: () {},
              onSwitchToRealGps: () => switchedBackCount++,
              onFetchCurrentCoords: () async => (
                latitude: 4.31652,
                longitude: 101.12467,
                error: null,
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('使用设备当前真实定位'), findsOneWidget);
    expect(find.text('实时定位'), findsOneWidget);
    expect(find.text('H'), findsOneWidget);
    expect(find.text('D'), findsOneWidget);
    expect(find.text('L'), findsOneWidget);
    expect(find.text('N'), findsOneWidget);

    await tester.tap(find.text('H'));
    await tester.pumpAndSettle();
    expect(find.text('固定坐标 · Block H (4.340726, 101.142593)'), findsOneWidget);
    expect(find.text('切回实时'), findsOneWidget);

    await tester.tap(find.text('D'));
    await tester.pumpAndSettle();
    expect(find.text('固定坐标 · Block D (4.337806, 101.143141)'), findsOneWidget);

    await tester.tap(find.text('L'));
    await tester.pumpAndSettle();
    expect(find.text('固定坐标 · Block L (4.341809, 101.14005)'), findsOneWidget);

    await tester.tap(find.text('N'));
    await tester.pumpAndSettle();
    expect(find.text('固定坐标 · Block N (4.338666, 101.136786)'), findsOneWidget);

    await tester.tap(find.text('切回实时'));
    await tester.pumpAndSettle();
    expect(switchedBackCount, 1);
    expect(find.text('使用设备当前真实定位'), findsOneWidget);

    // Add a custom Block coordinate via the dialog
    await tester.tap(find.widgetWithText(ActionChip, '添加'));
    await tester.pumpAndSettle();
    expect(find.text('添加固定 Block 坐标'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Block 名称'), 'F');
    await tester.enterText(
      find.widgetWithText(TextField, '坐标 (纬度, 经度)'),
      '4.339123, 101.138456',
    );
    await tester.tap(find.text('保存并切换'));
    await tester.pumpAndSettle();

    expect(find.text('固定坐标 · F (4.339123, 101.138456)'), findsOneWidget);
    expect(LocationService.instance.selectedPreset?.label, 'F');

    // Delete custom Block via its delete button tooltip
    await tester.tap(find.byTooltip('删除自定义坐标'));
    await tester.pumpAndSettle();
    expect(find.text('删除自定义坐标？'), findsOneWidget);
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    expect(LocationService.instance.isFixedMode, isFalse);
    expect(switchedBackCount, 2);

    // Fill current GPS coordinates via the button next to the coordinates box
    await tester.tap(find.widgetWithText(ActionChip, '添加'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Block 名称'), 'G');
    await tester.tap(find.byTooltip('填写当前坐标'));
    await tester.pumpAndSettle();

    expect(find.text('4.316520, 101.124670'), findsOneWidget);
    await tester.tap(find.text('保存并切换'));
    await tester.pumpAndSettle();
    expect(find.text('固定坐标 · G (4.31652, 101.12467)'), findsOneWidget);
  });

  testWidgets('HistoryTab toggles between HTML-filtered text and raw HTML payload',
      (WidgetTester tester) async {
    const htmlRaw =
        '<style>.a{color:red}</style><div class="msg"><b>Attendance Taken!</b><br/>Course: UCCD2123</div>';
    final receipts = <AttendanceReceipt>[
      const AttendanceReceipt(
        id: 1,
        qrType: 'Q01',
        isSuccess: true,
        title: 'Class Attendance Recorded',
        message: htmlRaw,
        fields: [],
        rawResponse: htmlRaw,
        rawQrData: 'Q01raw',
        scannedAtIso: '2026-12-02T10:00:00.000',
        source: AttendanceSource.camera,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HistoryTab(initialReceipts: receipts),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Default: HTML tags filtered
    expect(find.text('过滤 HTML'), findsOneWidget);
    expect(find.text('Attendance Taken!\nCourse: UCCD2123'), findsOneWidget);
    expect(find.textContaining('<style>'), findsNothing);

    // Toggle to raw HTML view
    await tester.tap(find.text('过滤 HTML'));
    await tester.pumpAndSettle();
    expect(find.text('原始 HTML'), findsOneWidget);
    expect(find.textContaining('<style>.a{color:red}</style>'), findsOneWidget);

    // Tap item to verify AttendanceResultSheet inherits raw mode and can toggle back
    await tester.tap(find.text('Class Attendance Recorded'));
    await tester.pumpAndSettle();
    expect(find.text('返回结果（原始 HTML）'), findsOneWidget);
    expect(find.textContaining('<div class="msg">'), findsWidgets);

    await tester.tap(find.widgetWithText(FilterChip, '原始 HTML'));
    await tester.pumpAndSettle();
    expect(find.text('返回结果（已过滤 HTML）'), findsOneWidget);
    expect(find.text('Attendance Taken!\nCourse: UCCD2123'), findsOneWidget);
  });

  testWidgets('HistoryTab includes Offline Replayed chip, scopes SQLite history to user, and imports legacy records',
      (WidgetTester tester) async {
    sqfliteFfiInit();
    await tester.runAsync(() async {
      await StorageService.instance.resetForTest();
      StorageService.instance.setDatabaseFactoryForTest(
        databaseFactoryFfi,
        inMemoryDatabasePath,
      );
      await StorageService.instance.insertReceipt(
        const AttendanceReceipt(
          userEmail: 'alice@1utar.my',
          qrType: 'Q01',
          isSuccess: true,
          title: 'Alice Receipt',
          message: 'UCCD1001',
          fields: [],
          rawResponse: 'ok',
          rawQrData: 'Q01alice',
          scannedAtIso: '2026-12-04T09:00:00.000',
          source: AttendanceSource.camera,
        ),
      );
      await StorageService.instance.insertReceipt(
        const AttendanceReceipt(
          userEmail: 'alice@1utar.my',
          qrType: 'Q01',
          isSuccess: true,
          title: 'Alice Offline Receipt',
          message: 'UCCD1002',
          fields: [],
          rawResponse: 'ok',
          rawQrData: 'Q01alice_off',
          scannedAtIso: '2026-12-04T09:03:00.000',
          source: AttendanceSource.offlineReplay,
          wasOfflineSubmission: true,
        ),
      );
      await StorageService.instance.insertReceipt(
        const AttendanceReceipt(
          userEmail: 'bob@1utar.my',
          qrType: 'Q01',
          isSuccess: true,
          title: 'Bob Receipt',
          message: 'UCCD2002',
          fields: [],
          rawResponse: 'ok',
          rawQrData: 'Q01bob',
          scannedAtIso: '2026-12-04T09:05:00.000',
          source: AttendanceSource.camera,
        ),
      );
      await StorageService.instance.insertReceipt(
        const AttendanceReceipt(
          userEmail: '',
          qrType: 'Q01',
          isSuccess: true,
          title: 'Legacy Pre-v3 Receipt',
          message: 'UCCD0001',
          fields: [],
          rawResponse: 'ok',
          rawQrData: 'Q01legacy',
          scannedAtIso: '2026-11-10T09:00:00.000',
          source: AttendanceSource.camera,
        ),
      );
    });
    addTearDown(() async {
      AuthService.instance.setSessionForTest(null);
      AttendanceService.instance.resetForTest();
      await tester.runAsync(() => StorageService.instance.resetForTest());
    });

    // When signed out (null session), HistoryTab must not leak unscoped or legacy receipts.
    AuthService.instance.setSessionForTest(null);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: HistoryTab()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Offline Replayed'), findsOneWidget);
    expect(find.text('All (0)'), findsOneWidget);
    expect(find.text('Recorded Success'), findsOneWidget);
    expect(find.text('No Attendance Receipts Yet'), findsOneWidget);
    expect(find.text('Alice Receipt'), findsNothing);
    expect(find.text('Bob Receipt'), findsNothing);
    expect(find.text('Legacy Pre-v3 Receipt'), findsNothing);

    // When signed in as Alice, HistoryTab renders only Alice's receipts and offers legacy import.
    AuthService.instance.setSessionForTest(
      const UserSession(
        sessionId: 'sess_alice',
        email: 'ALICE@1utar.my',
        firstName: 'Alice',
        mobileRegion: '60',
        mobileNumber: '123',
        communityId: 78,
        communityTitle: 'UTAR',
        themeColor: '#1E3A5F',
        isScanHiveBeta: true,
        configList: <String, String>{},
        rawUserJson: <String, dynamic>{},
      ),
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: HistoryTab(key: ValueKey('alice_history'))),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
    }

    expect(find.text('All (2)'), findsOneWidget);
    expect(find.text('Alice Receipt'), findsOneWidget);
    expect(find.text('Alice Offline Receipt'), findsOneWidget);
    expect(find.text('Bob Receipt'), findsNothing);
    expect(find.text('发现 1 条旧版升级前的打卡记录'), findsOneWidget);

    // Filter by Offline Replayed
    await tester.tap(find.widgetWithText(FilterChip, 'Offline Replayed'));
    await tester.pumpAndSettle();
    expect(find.text('Alice Offline Receipt'), findsOneWidget);
    expect(find.text('Alice Receipt'), findsNothing);

    // Switch back to All and import legacy pre-v3 record
    await tester.tap(find.widgetWithText(FilterChip, 'All (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导入当前账号'));
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      if (find.text('All (3)').evaluate().isNotEmpty) break;
    }

    expect(find.text('All (3)'), findsOneWidget);
    expect(find.text('Legacy Pre-v3 Receipt'), findsOneWidget);
    expect(find.text('Bob Receipt'), findsNothing);
  });

  testWidgets('ScannerTab manual camera toggle and tab/lifecycle switching control camera state',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LocationService.instance.resetForTest();
    await LocationService.instance.ensureLoaded();
    await LocationService.instance.selectPreset('h');

    final cameraStates = <bool>[];
    var isTabActive = true;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: Column(
              children: [
                TextButton(
                  onPressed: () => setState(() => isTabActive = !isTabActive),
                  child: const Text('Toggle Tab Active'),
                ),
                Expanded(
                  child: ScannerTab(
                    isTabActive: isTabActive,
                    cameraPermissionOverrideForTest: true,
                    disablePlatformScannerForTest: true,
                    onCameraStateChangedForTest: cameraStates.add,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(cameraStates.last, isTrue);
    expect(find.byTooltip('关闭摄像头'), findsOneWidget);

    // Switching away from Scan tab (e.g. to Attendance) automatically stops camera
    await tester.tap(find.text('Toggle Tab Active'));
    await tester.pumpAndSettle();
    expect(cameraStates.last, isFalse);
    expect(find.text('切离扫码页，摄像头已自动暂停'), findsOneWidget);

    // Switching back to Scan tab automatically resumes camera when manual toggle is ON
    await tester.tap(find.text('Toggle Tab Active'));
    await tester.pumpAndSettle();
    expect(cameraStates.last, isTrue);

    // Manual camera OFF button stops camera, keeps Gallery scan enabled, and stays OFF across tab switches
    await tester.tap(find.byTooltip('关闭摄像头'));
    await tester.pumpAndSettle();
    expect(cameraStates.last, isFalse);
    expect(find.text('摄像头已关闭'), findsOneWidget);

    final galleryBtn = tester.widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text('从相册选图扫码 (Scan From Gallery)'),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ),
    );
    expect(galleryBtn.onPressed, isNotNull);

    // Switching tab away and back keeps manual OFF state
    await tester.tap(find.text('Toggle Tab Active'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Toggle Tab Active'));
    await tester.pumpAndSettle();
    expect(cameraStates.last, isFalse);
    expect(find.text('摄像头已关闭'), findsOneWidget);

    // Clicking 开启摄像头 turns camera back ON
    await tester.tap(find.text('开启摄像头'));
    await tester.pumpAndSettle();
    expect(cameraStates.last, isTrue);

    // App going to background pauses camera; returning to foreground resumes it
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pumpAndSettle();
    expect(cameraStates.last, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(cameraStates.last, isTrue);
  });

  testWidgets('HomeShell shows AppBar Offline Queue badge and opens OfflineQueueScreen while keeping 4 tabs',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LocationService.instance.resetForTest();
    await LocationService.instance.ensureLoaded();
    const permissionChannel = MethodChannel(
      'flutter.baseflow.com/permissions/methods',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(permissionChannel, (call) async {
      if (call.method == 'checkPermissionStatus') return 0;
      if (call.method == 'requestPermissions') return <int, int>{1: 0};
      return null;
    });
    sqfliteFfiInit();
    await tester.runAsync(() async {
      await StorageService.instance.resetForTest();
      StorageService.instance.setDatabaseFactoryForTest(
        databaseFactoryFfi,
        inMemoryDatabasePath,
      );
      await StorageService.instance.enqueueOffline(
        const OfflineAttendanceItem(
          userEmail: 'alice@1utar.my',
          kind: OfflineKind.scanHiveQr,
          qrType: 'Q01',
          decryptedQrPayload: 'Q01:*:0:*:2:*:0:*:9001',
          gpsCoordinates: '0:*:0',
          rawQrData: 'Q01:*:abc',
          webPluginType: 0,
          webPluginData: '',
          createdAtIso: '2026-12-08T10:00:00.000',
          source: AttendanceSource.camera,
          lastError: 'No internet connection (queued automatically)',
        ),
      );
    });

    const session = UserSession(
      sessionId: 'sess_alice',
      email: 'alice@1utar.my',
      firstName: 'Alice',
      mobileRegion: '60',
      mobileNumber: '123',
      communityId: 78,
      communityTitle: 'UTAR',
      themeColor: '#1E3A5F',
      isScanHiveBeta: true,
      configList: <String, String>{},
      rawUserJson: <String, dynamic>{},
    );
    AuthService.instance.setSessionForTest(session);
    AttendanceService.instance.resetForTest();
    AttendanceService.instance.connectivityCheckForTest =
        () async => <ConnectivityResult>[ConnectivityResult.none];
    AttendanceService.instance.connectivityCheckForTest =
        () async => <ConnectivityResult>[ConnectivityResult.none];

    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(permissionChannel, null);
      AuthService.instance.setSessionForTest(null);
      AttendanceService.instance.resetForTest();
      LocationService.instance.resetForTest();
      await tester.runAsync(() => StorageService.instance.resetForTest());
    });

    await tester.pumpWidget(
      MaterialApp(
        home: HomeShell(
          session: session,
          onSessionUpdated: (_) {},
          onLoggedOut: () {},
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      if (find.text('1').evaluate().isNotEmpty) break;
    }

    expect(find.text('Scan'), findsOneWidget);
    expect(find.text('Generator'), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Attendance'), findsOneWidget);
    expect(find.byTooltip('Offline Resubmit Queue'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);

    await tester.tap(find.byTooltip('Offline Resubmit Queue'));
    await tester.pump();
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      if (find.byType(OfflineQueueScreen).evaluate().isNotEmpty &&
          find.byType(CircularProgressIndicator).evaluate().isEmpty) {
        break;
      }
    }

    expect(find.byType(OfflineQueueScreen), findsOneWidget);
    expect(find.text('Offline Resubmit Queue (1)'), findsOneWidget);
  });

  testWidgets(
      'ScannerTab supports zoom buttons, slider, pinch gesture, reset, and hides zoom bar when stopped',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LocationService.instance.resetForTest();
    await LocationService.instance.ensureLoaded();
    await LocationService.instance.selectPreset('h');

    final zoomValues = <double>[];
    var isTabActive = true;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: Column(
              children: [
                TextButton(
                  onPressed: () => setState(() => isTabActive = !isTabActive),
                  child: const Text('Toggle Tab Active'),
                ),
                Expanded(
                  child: ScannerTab(
                    isTabActive: isTabActive,
                    cameraPermissionOverrideForTest: true,
                    disablePlatformScannerForTest: true,
                    onZoomChangedForTest: zoomValues.add,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('0%'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.byTooltip('放大'), findsOneWidget);
    expect(find.byTooltip('缩小'), findsOneWidget);

    await tester.tap(find.byTooltip('放大'));
    await tester.pumpAndSettle();
    expect(zoomValues.last, closeTo(0.1, 1e-6));
    expect(find.text('10%'), findsOneWidget);

    await tester.tap(find.byTooltip('放大'));
    await tester.pumpAndSettle();
    expect(zoomValues.last, closeTo(0.2, 1e-6));
    expect(find.text('20%'), findsOneWidget);

    await tester.tap(find.byTooltip('缩小'));
    await tester.pumpAndSettle();
    expect(zoomValues.last, closeTo(0.1, 1e-6));
    expect(find.text('10%'), findsOneWidget);

    tester.widget<Slider>(find.byType(Slider)).onChanged!(0.5);
    await tester.pumpAndSettle();
    expect(zoomValues.last, closeTo(0.5, 1e-6));
    expect(find.text('50%'), findsOneWidget);

    // Pinch-out gesture on preview increases zoom further
    final previewRect = tester.getRect(find.byType(ClipRRect).first);
    final p1 = await tester.startGesture(
      previewRect.center + const Offset(-20, 0),
    );
    final p2 = await tester.startGesture(
      previewRect.center + const Offset(20, 0),
    );
    await p1.moveBy(const Offset(-40, 0));
    await p2.moveBy(const Offset(40, 0));
    await tester.pump();
    await p1.up();
    await p2.up();
    await tester.pumpAndSettle();
    expect(zoomValues.last, greaterThan(0.5));

    // Reset pill brings zoom back to 0%
    await tester.tap(find.byTooltip('重置缩放'));
    await tester.pumpAndSettle();
    expect(zoomValues.last, closeTo(0.0, 1e-6));
    expect(find.text('0%'), findsOneWidget);

    // Switching away when zoomed resets zoom to 0.0 and hides zoom bar
    await tester.tap(find.byTooltip('放大'));
    await tester.pumpAndSettle();
    expect(zoomValues.last, closeTo(0.1, 1e-6));

    await tester.tap(find.text('Toggle Tab Active'));
    await tester.pumpAndSettle();
    expect(zoomValues.last, closeTo(0.0, 1e-6));
    expect(find.byType(Slider), findsNothing);
  });

  testWidgets(
      'HomeShell keeps Attendance tab label and disables autoOpenQrRecord so Hive Store menu stays open',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LocationService.instance.resetForTest();
    await LocationService.instance.ensureLoaded();
    await LocationService.instance.selectPreset('h');

    const permissionChannel = MethodChannel(
      'flutter.baseflow.com/permissions/methods',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(permissionChannel, (call) async {
      if (call.method == 'checkPermissionStatus') return 0;
      if (call.method == 'requestPermissions') return <int, int>{1: 0};
      return null;
    });
    sqfliteFfiInit();
    await tester.runAsync(() async {
      await StorageService.instance.resetForTest();
      StorageService.instance.setDatabaseFactoryForTest(
        databaseFactoryFfi,
        inMemoryDatabasePath,
      );
      // Warm up sqflite_ffi isolate under real async before FakeAsync pumps widgets.
      await StorageService.instance.getHistory(userEmail: 'alice@1utar.my');
    });

    const session = UserSession(
      sessionId: 'sess_alice',
      email: 'alice@1utar.my',
      firstName: 'Alice',
      mobileRegion: '60',
      mobileNumber: '123',
      communityId: 78,
      communityTitle: 'UTAR',
      themeColor: '#1E3A5F',
      isScanHiveBeta: true,
      configList: <String, String>{},
      rawUserJson: <String, dynamic>{},
    );
    AuthService.instance.setSessionForTest(session);
    AttendanceService.instance.resetForTest();
    AttendanceService.instance.connectivityCheckForTest =
        () async => <ConnectivityResult>[ConnectivityResult.none];

    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(permissionChannel, null);
      AuthService.instance.setSessionForTest(null);
      AttendanceService.instance.resetForTest();
      LocationService.instance.resetForTest();
      await tester.runAsync(() => StorageService.instance.resetForTest());
    });

    await tester.pumpWidget(
      MaterialApp(
        home: HomeShell(
          session: session,
          onSessionUpdated: (_) {},
          onLoggedOut: () {},
          disableAttendanceWebViewForTest: true,
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 15; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }

    expect(find.text('Attendance'), findsOneWidget);
    await tester.tap(find.text('Attendance'));
    await tester.pump();
    for (var i = 0; i < 15; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }

    final portal = tester.widget<WebPlugInPortalView>(
      find.byType(WebPlugInPortalView),
    );
    expect(portal.autoOpenQrRecord, isFalse);
    expect(find.text('UTAR Hive Store (Attendance & Leave)'), findsOneWidget);
    expect(find.text('Attendance'), findsOneWidget);
  });

  test('WebPluginBridge ignores navigation on id 25 goBack config and supplies UTAR profile',
      () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});

    const session = UserSession(
      sessionId: 'sess_1',
      email: 'tucksonquah@1utar.my',
      firstName: 'Tuck Son',
      mobileRegion: '60',
      mobileNumber: '123456789',
      communityId: 78,
      communityTitle: 'UTAR',
      themeColor: '#1E3A5F',
      isScanHiveBeta: true,
      configList: <String, String>{},
      rawUserJson: <String, dynamic>{},
    );

    final executedJs = <String>[];
    var goBackCount = 0;
    final configuredHandlers = <String>[];

    final bridge = WebPluginBridge(
      session: session,
      onRequestQrScan: ({bool specialQr = false}) async => null,
      onGoBack: () => goBackCount++,
      onBackConfigured: configuredHandlers.add,
      runJavaScriptOverride: (js) async => executedJs.add(js),
    );

    // QRAttendanceReport.html?FromHiveStore sends id "25" with "goBack" on init;
    // it must configure the back action without navigating back immediately.
    await bridge.handleJsMessage('{"id": "25", "data": "goBack"}');
    expect(goBackCount, 0);
    expect(configuredHandlers, ['goBack']);

    // Explicit close/back commands must still trigger onGoBack.
    await bridge.handleJsMessage('53');
    await bridge.handleJsMessage('999');
    expect(goBackCount, 2);

    // Profile requests supply email, session, and UTAR communityId 78.
    await bridge.handleJsMessage('1');
    await bridge.handleJsMessage('2');
    await bridge.handleJsMessage('5');
    await bridge.handleJsMessage('20');
    await bridge.handleJsMessage('23');

    expect(
      executedJs,
      containsAll(<String>[
        'if (typeof nativeCallback === "function") { nativeCallback("1", "Tuck Son"); }',
        'if (typeof nativeCallback === "function") { nativeCallback("2", "tucksonquah@1utar.my"); }',
        'if (typeof nativeCallback === "function") { nativeCallback("5", "sess_1"); }',
        'if (typeof nativeCallback === "function") { nativeCallback("20", "2.1.3"); }',
        'if (typeof nativeCallback === "function") { nativeCallback("23", "78"); }',
      ]),
    );
  });
}
