import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:utar_attendance_app/models/attendance_record.dart';
import 'package:utar_attendance_app/screens/login_screen.dart';
import 'package:utar_attendance_app/screens/result_dialog.dart';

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

    const queued = OfflineAttendanceItem(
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
}
