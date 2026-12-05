import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:utar_attendance_app/models/attendance_record.dart';
import 'package:utar_attendance_app/models/user_session.dart';
import 'package:utar_attendance_app/screens/history_tab.dart';
import 'package:utar_attendance_app/screens/login_screen.dart';
import 'package:utar_attendance_app/screens/result_dialog.dart';
import 'package:utar_attendance_app/services/auth_service.dart';
import 'package:utar_attendance_app/services/location_service.dart';
import 'package:utar_attendance_app/services/storage_service.dart';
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

  testWidgets('AttendanceResultSheet renders structured Q01 receipt',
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

  testWidgets('HistoryTab omits Offline Replayed chip and scopes SQLite history to signed-in user',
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
    });
    addTearDown(() async {
      AuthService.instance.setSessionForTest(null);
      await tester.runAsync(() => StorageService.instance.resetForTest());
    });

    // When signed out (null session), HistoryTab must not leak unscoped receipts.
    AuthService.instance.setSessionForTest(null);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: HistoryTab()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Offline Replayed'), findsNothing);
    expect(find.text('All (0)'), findsOneWidget);
    expect(find.text('Recorded Success'), findsOneWidget);
    expect(find.text('No Attendance Receipts Yet'), findsOneWidget);
    expect(find.text('Alice Receipt'), findsNothing);
    expect(find.text('Bob Receipt'), findsNothing);

    // When signed in as Alice, HistoryTab renders only Alice's receipts.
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

    expect(find.text('All (1)'), findsOneWidget);
    expect(find.text('Alice Receipt'), findsOneWidget);
    expect(find.text('Bob Receipt'), findsNothing);
  });
}
