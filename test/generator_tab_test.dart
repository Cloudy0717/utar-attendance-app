import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:utar_attendance_app/core/default_qr_logo.dart';
import 'package:utar_attendance_app/models/qr_vault_item.dart';
import 'package:utar_attendance_app/models/user_session.dart';
import 'package:utar_attendance_app/screens/generator_tab.dart';
import 'package:utar_attendance_app/screens/home_shell.dart';
import 'package:utar_attendance_app/screens/result_dialog.dart';
import 'package:utar_attendance_app/services/attendance_service.dart';
import 'package:utar_attendance_app/services/auth_service.dart';
import 'package:utar_attendance_app/services/location_service.dart';
import 'package:utar_attendance_app/services/qr_codec.dart';
import 'package:utar_attendance_app/services/storage_service.dart';
import 'package:utar_attendance_app/widgets/qr_vault_panel.dart';

const String _samplePlain1 =
    'Q01:*:1:*:2:*:0:*:9000001:*:DEMO-101:-:Tutorial:-:1:-:2026-11-02 12:00:-:1.0:*:0';
const String _samplePlain2 =
    'Q01:*:1:*:2:*:0:*:9000002:*:UCCD2502:-:Lecture:-:2:-:2026-11-03 10:00:-:2.0:*:0';

UserSession _makeSession(String email) => UserSession(
      sessionId: 'sess_test',
      email: email,
      firstName: 'Student',
      mobileRegion: '60',
      mobileNumber: '123456789',
      communityId: 78,
      communityTitle: 'UTAR',
      themeColor: '#1E3A5F',
      isScanHiveBeta: true,
      configList: const <String, String>{},
      rawUserJson: const <String, dynamic>{},
    );

Widget _wrapWithApp(Widget child) {
  return MaterialApp(
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF1E3A5F),
        secondary: const Color(0xFFD99B00),
      ),
    ),
    home: Scaffold(body: child),
  );
}

Future<void> _pumpUntilLoaded(
  WidgetTester tester, [
  bool Function()? predicate,
]) async {
  await tester.pump();
  for (var i = 0; i < 200; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
    if (predicate != null) {
      if (predicate()) break;
    } else if (i >= 15 &&
        find.byType(CircularProgressIndicator).evaluate().isEmpty &&
        find.byType(LinearProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
}

Future<void> _tapVisible(
  WidgetTester tester,
  Finder finder, {
  bool settle = true,
}) async {
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 50));
  await tester.tap(finder);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
  });

  group('GeneratorTab vault, sequence, probe, and check-in', () {
    testWidgets(
      'displays latest QR, filters dynamically by course, and invokes delete hook',
      (tester) async {
        int? deletedId;
        final items = <QrVaultItem>[
          const QrVaultItem(
            id: 1,
            userEmail: 'student@1utar.my',
            qrKey: 'k1',
            rawQr: 'Q01:*:abc',
            decryptedPayload: _samplePlain1,
            qrType: 'Q01',
            serialId: '9000001',
            courseCode: 'DEMO-101',
            classType: 'Tutorial',
            qrDatetime: '2026-11-02 12:00',
            createdAtIso: '2026-12-01T08:00:00.000',
            lastUsedAtIso: '2026-12-04T08:00:00.000',
          ),
          const QrVaultItem(
            id: 2,
            userEmail: 'student@1utar.my',
            qrKey: 'k2',
            rawQr: 'Q01:*:def',
            decryptedPayload: _samplePlain2,
            qrType: 'Q01',
            serialId: '9000002',
            courseCode: 'UCCD2502',
            classType: 'Lecture',
            qrDatetime: '2026-11-03 10:00',
            createdAtIso: '2026-12-01T09:00:00.000',
            lastUsedAtIso: '2026-12-02T09:00:00.000',
          ),
        ];

        await tester.pumpWidget(
          _wrapWithApp(
            GeneratorTab(
              userEmail: 'student@1utar.my',
              initialVaultItems: items,
              onDeleteVaultItemForTest: (id) async => deletedId = id,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('上一个 QR · ID 9000001'), findsOneWidget);
        expect(find.widgetWithText(FilterChip, 'DEMO-101'), findsOneWidget);
        expect(find.widgetWithText(FilterChip, 'UCCD2502'), findsOneWidget);

        await tester.tap(find.widgetWithText(FilterChip, 'UCCD2502'));
        await tester.pumpAndSettle();
        expect(find.text('上一个 QR · ID 9000002'), findsOneWidget);

        await tester.tap(find.byTooltip('删除此 QR').first);
        await tester.pumpAndSettle();
        expect(deletedId, 2);
      },
    );

    testWidgets(
      'isolates SQLite vault per user and removes empty course chip after delete',
      (tester) async {
        await tester.runAsync(() async {
          await StorageService.instance.resetForTest();
          StorageService.instance.setDatabaseFactoryForTest(
            databaseFactoryFfi,
            inMemoryDatabasePath,
          );
          await StorageService.instance.upsertQrVaultItem(
            QrVaultItem(
              userEmail: 'student@1utar.my',
              qrKey: QrCodec.buildCanonicalQrKey(_samplePlain1, _samplePlain1),
              rawQr: 'Q01:*:${QrCodec.encryptPlaintext(_samplePlain1)}',
              decryptedPayload: _samplePlain1,
              qrType: 'Q01',
              serialId: '9000001',
              courseCode: 'DEMO-101',
              classType: 'Tutorial',
              qrDatetime: '2026-11-02 12:00',
              createdAtIso: '2026-12-01T08:00:00.000',
              lastUsedAtIso: '2026-12-04T08:00:00.000',
            ),
          );
          await StorageService.instance.upsertQrVaultItem(
            QrVaultItem(
              userEmail: 'student@1utar.my',
              qrKey: QrCodec.buildCanonicalQrKey(_samplePlain2, _samplePlain2),
              rawQr: 'Q01:*:${QrCodec.encryptPlaintext(_samplePlain2)}',
              decryptedPayload: _samplePlain2,
              qrType: 'Q01',
              serialId: '9000002',
              courseCode: 'UCCD2502',
              classType: 'Lecture',
              qrDatetime: '2026-11-03 10:00',
              createdAtIso: '2026-12-01T09:00:00.000',
              lastUsedAtIso: '2026-12-02T09:00:00.000',
            ),
          );
          await StorageService.instance.upsertQrVaultItem(
            const QrVaultItem(
              userEmail: 'other@1utar.my',
              qrKey: 'other_key',
              rawQr: 'Q01:*:other',
              decryptedPayload:
                  'Q01:*:0:*:2:*:0:*:9999999:*:OTHER-999:-:Lecture:-:1:-:2026-11-03 10:00:-:1.0:*:0',
              qrType: 'Q01',
              serialId: '9999999',
              courseCode: 'OTHER-999',
              classType: 'Lecture',
              qrDatetime: '2026-11-03 10:00',
              createdAtIso: '2026-12-01T09:00:00.000',
              lastUsedAtIso: '2026-12-04T10:00:00.000',
            ),
          );
        });
        addTearDown(() async {
          await tester.runAsync(() => StorageService.instance.resetForTest());
        });

        await tester.pumpWidget(
          _wrapWithApp(const GeneratorTab(userEmail: 'STUDENT@1utar.my')),
        );
        await _pumpUntilLoaded(tester);

        expect(find.widgetWithText(FilterChip, 'OTHER-999'), findsNothing);
        expect(find.text('上一个 QR · ID 9000001'), findsOneWidget);
        expect(find.widgetWithText(FilterChip, 'DEMO-101'), findsOneWidget);
        expect(find.widgetWithText(FilterChip, 'UCCD2502'), findsOneWidget);

        await tester.tap(find.widgetWithText(FilterChip, 'UCCD2502'));
        await _pumpUntilLoaded(tester);
        expect(find.text('上一个 QR · ID 9000002'), findsOneWidget);

        await tester.tap(find.byTooltip('删除此 QR').first);
        await _pumpUntilLoaded(tester);

        // Deleted course chip disappears and view falls back to remaining course
        expect(find.widgetWithText(FilterChip, 'UCCD2502'), findsNothing);
        expect(find.widgetWithText(FilterChip, 'DEMO-101'), findsOneWidget);
        expect(find.text('上一个 QR · ID 9000001'), findsOneWidget);

        final remainingCourses = await tester.runAsync(
          () => StorageService.instance.getDistinctVaultCourses('student@1utar.my'),
        );
        expect(remainingCourses, <String>['DEMO-101']);
      },
    );

    testWidgets(
      'loads base QR, generates sequence with offset/count/rule, navigates carousel, and toggles logo',
      (tester) async {
        final items = <QrVaultItem>[
          QrVaultItem(
            id: 1,
            userEmail: 'student@1utar.my',
            qrKey: QrCodec.buildCanonicalQrKey(_samplePlain1, _samplePlain1),
            rawQr: 'Q01:*:${QrCodec.encryptPlaintext(_samplePlain1)}',
            decryptedPayload: _samplePlain1,
            qrType: 'Q01',
            serialId: '9000001',
            courseCode: 'DEMO-101',
            classType: 'Tutorial',
            qrDatetime: '2026-11-02 12:00',
            createdAtIso: '2026-12-01T08:00:00.000',
            lastUsedAtIso: '2026-12-04T08:00:00.000',
          ),
        ];

        await tester.pumpWidget(
          _wrapWithApp(
            GeneratorTab(
              userEmail: 'student@1utar.my',
              initialVaultItems: items,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _tapVisible(tester, find.text('设为基准').first);

        expect(find.text('9000001'), findsOneWidget);
        expect(find.text('DEMO-101'), findsWidgets);

        final offsetField = find.widgetWithText(TextField, '起始偏移 Offset');
        await tester.ensureVisible(offsetField);
        await tester.enterText(offsetField, '2');
        final countField = find.widgetWithText(TextField, '生成数量 Count');
        await tester.ensureVisible(countField);
        await tester.enterText(countField, '3');
        await tester.pumpAndSettle();
        expect(find.textContaining('9000004 → 9000005 → 9000006'), findsOneWidget);

        await _tapVisible(tester, find.widgetWithText(ChoiceChip, '基准 + Offset'));
        expect(find.textContaining('9000003 → 9000004 → 9000005'), findsOneWidget);

        await _tapVisible(tester, find.text('生成二维码序列'));

        expect(find.text('1 / 3'), findsOneWidget);
        expect(find.text('ID 9000003 · Offset +2'), findsOneWidget);

        final qrInitial = tester.widget<QrImageView>(find.byType(QrImageView));
        expect(qrInitial.errorCorrectionLevel, QrErrorCorrectLevel.H);
        expect(qrInitial.embeddedImage, isNull);

        await _tapVisible(tester, find.text('嵌入中心 Logo'));
        final qrWithLogo = tester.widget<QrImageView>(find.byType(QrImageView));
        expect(qrWithLogo.embeddedImage, isA<MemoryImage>());
        expect(
          (qrWithLogo.embeddedImage! as MemoryImage).bytes,
          defaultQrLogoBytes,
        );

        await _tapVisible(tester, find.text('下一个'));
        expect(find.text('2 / 3'), findsOneWidget);
        expect(find.text('ID 9000004 · Offset +3'), findsOneWidget);

        await _tapVisible(tester, find.text('上一个'));
        expect(find.text('1 / 3'), findsOneWidget);
        expect(find.text('ID 9000003 · Offset +2'), findsOneWidget);

        // Verify advanced probe params keep uid & token locked empty and read-only
        await _tapVisible(
          tester,
          find.textContaining('校验参数（只读隔离'),
        );
        final uidField = tester.widget<TextField>(
          find.widgetWithText(TextField, 'uid (锁定留空)'),
        );
        final tokenField = tester.widget<TextField>(
          find.widgetWithText(TextField, 'token (锁定留空)'),
        );
        expect(uidField.readOnly, isTrue);
        expect(uidField.controller?.text, isEmpty);
        expect(tokenField.readOnly, isTrue);
        expect(tokenField.controller?.text, isEmpty);
      },
    );

    testWidgets(
      'read-only batch probe auto-saves ok/closed to qr_vault and ignores notfound',
      (tester) async {
        await tester.runAsync(() async {
          await StorageService.instance.resetForTest();
          StorageService.instance.setDatabaseFactoryForTest(
            databaseFactoryFfi,
            inMemoryDatabasePath,
          );
          await StorageService.instance.upsertQrVaultItem(
            QrVaultItem(
              userEmail: 'student@1utar.my',
              qrKey: QrCodec.buildCanonicalQrKey(_samplePlain1, _samplePlain1),
              rawQr: 'Q01:*:${QrCodec.encryptPlaintext(_samplePlain1)}',
              decryptedPayload: _samplePlain1,
              qrType: 'Q01',
              serialId: '9000001',
              courseCode: 'DEMO-101',
              classType: 'Tutorial',
              qrDatetime: '2026-11-02 12:00',
              createdAtIso: '2026-12-01T08:00:00.000',
              lastUsedAtIso: '2026-12-04T08:00:00.000',
            ),
          );
        });
        addTearDown(() async {
          await tester.runAsync(() => StorageService.instance.resetForTest());
        });

        final recordedProbeArgs = <({int serialId, String lat, String lon, String status})>[];

        await tester.pumpWidget(
          _wrapWithApp(
            GeneratorTab(
              userEmail: 'student@1utar.my',
              probePlaintextForTest: ({
                required plaintext,
                required offset,
                required lat,
                required lon,
                required status,
                required timeoutMs,
              }) async {
                final meta = QrCodec.parsePlaintext(plaintext);
                recordedProbeArgs.add((
                  serialId: meta.serialNumber,
                  lat: lat,
                  lon: lon,
                  status: status,
                ));
                final body = switch (meta.serialNumber) {
                  9000002 => 'Q01:*:This version has bug to scan QR code:*:1',
                  9000003 => '',
                  _ => 'Q01:*:Wrong datetime for the class:*:1',
                };
                final enc = QrCodec.encryptPlaintext(
                  QrCodec.appendEnv(plaintext, lat: lat, lon: lon, status: status),
                );
                return QrProbeResult(
                  serialId: meta.serialNumber,
                  offset: offset,
                  courseCode: meta.courseCode,
                  classType: meta.classType,
                  qrDatetime: meta.qrDatetime,
                  plaintext: QrCodec.stripEnv(plaintext),
                  fullPayload: QrCodec.appendEnv(
                    plaintext,
                    lat: lat,
                    lon: lon,
                    status: status,
                  ),
                  encryptedData: enc,
                  ciphertext: QrCodec.formatCiphertext(
                    plaintext,
                    QrCodec.encryptPlaintext(QrCodec.stripEnv(plaintext)),
                  ),
                  requestUrl: 'https://www.hi-hive.com/QR?type=2&uid=&token=&data=...',
                  classification: QrCodec.classifyProbeResponse(body),
                  httpStatus: 200,
                  durationMs: 25,
                  responseBody: body,
                );
              },
            ),
          ),
        );
        await _pumpUntilLoaded(tester);

        await _tapVisible(tester, find.text('设为基准').first);
        final countField = find.widgetWithText(TextField, '生成数量 Count');
        await tester.ensureVisible(countField);
        await tester.enterText(countField, '3');
        await _tapVisible(tester, find.text('生成二维码序列'));
        await _tapVisible(tester, find.text('一键校验本批'), settle: false);
        await _pumpUntilLoaded(
          tester,
          () =>
              find.widgetWithText(FilterChip, '全部 (3)').evaluate().isNotEmpty &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty &&
              find.byType(CircularProgressIndicator).evaluate().isEmpty,
        );

        expect(recordedProbeArgs.length, 3);
        expect(
          recordedProbeArgs.every(
            (a) => a.lat == '0' && a.lon == '0' && a.status == 'ONLINE',
          ),
          isTrue,
        );

        expect(find.widgetWithText(FilterChip, '全部 (3)'), findsOneWidget);
        expect(find.widgetWithText(FilterChip, '可签到 (1)'), findsOneWidget);
        expect(find.widgetWithText(FilterChip, '不在窗口 (1)'), findsOneWidget);
        expect(find.widgetWithText(FilterChip, '其他 (1)'), findsOneWidget);

        await _tapVisible(tester, find.widgetWithText(FilterChip, '可签到 (1)'));
        expect(find.text('有效 · 服务端已放行'), findsOneWidget);
        expect(find.text('ID 9000002 · Offset +1'), findsWidgets);
        expect(find.text('ID 9000003 · Offset +2'), findsNothing);
        expect(find.text('ID 9000004 · Offset +3'), findsNothing);

        final savedVault = await tester.runAsync(
          () => StorageService.instance.getQrVaultItems(userEmail: 'student@1utar.my'),
        );
        final savedIds = savedVault!.map((e) => e.serialId).toSet();
        expect(savedIds, containsAll(<String>['9000001', '9000002', '9000004']));
        expect(savedIds, isNot(contains('9000003')));
      },
    );

    testWidgets(
      'double-confirms on 用当前账号签到 before submitting attendance and showing receipt',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        LocationService.instance.resetForTest();
        await LocationService.instance.ensureLoaded();
        await LocationService.instance.selectPreset('h');

        await tester.runAsync(() async {
          await StorageService.instance.resetForTest();
          StorageService.instance.setDatabaseFactoryForTest(
            databaseFactoryFfi,
            inMemoryDatabasePath,
          );
          await StorageService.instance.database;
        });
        AuthService.instance.setSessionForTest(_makeSession('student@1utar.my'));
        AttendanceService.instance.resetForTest();
        AttendanceService.instance.connectivityCheckForTest =
            () async => <ConnectivityResult>[ConnectivityResult.wifi];
        var submitCount = 0;
        AttendanceService.instance.scanHiveGetForTest = (_) async {
          submitCount++;
          return 'Q01:*:u:*:t:*:d:*:x:*:DEMO-101:-:Tutorial:-:1:-:2026-11-02 12:00:-:1.0:*:0';
        };

        addTearDown(() async {
          AuthService.instance.setSessionForTest(null);
          AttendanceService.instance.resetForTest();
          LocationService.instance.resetForTest();
          await tester.runAsync(() => StorageService.instance.resetForTest());
        });

        final items = <QrVaultItem>[
          QrVaultItem(
            id: 1,
            userEmail: 'student@1utar.my',
            qrKey: QrCodec.buildCanonicalQrKey(_samplePlain1, _samplePlain1),
            rawQr: 'Q01:*:${QrCodec.encryptPlaintext(_samplePlain1)}',
            decryptedPayload: _samplePlain1,
            qrType: 'Q01',
            serialId: '9000001',
            courseCode: 'DEMO-101',
            classType: 'Tutorial',
            qrDatetime: '2026-11-02 12:00',
            createdAtIso: '2026-12-01T08:00:00.000',
            lastUsedAtIso: '2026-12-04T08:00:00.000',
          ),
        ];

        await tester.pumpWidget(
          _wrapWithApp(
            GeneratorTab(
              userEmail: 'student@1utar.my',
              initialVaultItems: items,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _tapVisible(tester, find.text('设为基准').first);
        await _tapVisible(
          tester,
          find.widgetWithText(ChoiceChip, '基准 + Offset'),
        );
        await _tapVisible(tester, find.text('生成二维码序列'));

        // First tap -> cancel
        await _tapVisible(tester, find.text('用当前账号签到'));
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.textContaining('student@1utar.my'), findsOneWidget);
        expect(find.textContaining('DEMO-101'), findsWidgets);
        expect(find.textContaining('9000001'), findsWidgets);
        expect(find.textContaining('Block H'), findsOneWidget);

        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(submitCount, 0);

        // Second tap -> confirm
        await _tapVisible(tester, find.text('用当前账号签到'));
        await tester.tap(find.text('确认签到'));
        await _pumpUntilLoaded(
          tester,
          () =>
              find.byType(AttendanceResultSheet).evaluate().isNotEmpty &&
              find.byType(CircularProgressIndicator).evaluate().isEmpty,
        );
        await tester.pumpAndSettle();

        expect(submitCount, 1);
        expect(find.byType(AttendanceResultSheet), findsOneWidget);
        expect(find.text('Class Attendance Recorded'), findsOneWidget);
      },
    );

    testWidgets('HomeShell replaces Offline with GeneratorTab in tab 2', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      LocationService.instance.resetForTest();
      await LocationService.instance.ensureLoaded();
      await tester.runAsync(() async {
        await StorageService.instance.resetForTest();
        StorageService.instance.setDatabaseFactoryForTest(
          databaseFactoryFfi,
          inMemoryDatabasePath,
        );
      });

      const permissionChannel = MethodChannel(
        'flutter.baseflow.com/permissions/methods',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(permissionChannel, (call) async {
        if (call.method == 'checkPermissionStatus') return 0;
        if (call.method == 'requestPermissions') return <int, int>{1: 0};
        return null;
      });

      final session = _makeSession('student@1utar.my');
      AuthService.instance.setSessionForTest(session);

      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(permissionChannel, null);
        AuthService.instance.setSessionForTest(null);
        LocationService.instance.resetForTest();
        await tester.runAsync(() => StorageService.instance.resetForTest());
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF1E3A5F),
              secondary: const Color(0xFFD99B00),
            ),
          ),
          home: HomeShell(
            session: session,
            onSessionUpdated: (_) {},
            onLoggedOut: () {},
          ),
        ),
      );
      await _pumpUntilLoaded(tester);

      expect(find.text('Offline'), findsNothing);
      expect(find.text('Generator'), findsOneWidget);

      await tester.tap(find.text('Generator'));
      await _pumpUntilLoaded(tester);

      expect(find.byType(GeneratorTab), findsOneWidget);
      expect(find.text('QR 数据库 · 查找上一个 QR'), findsOneWidget);
    });

    testWidgets(
      'external QR import decodes ciphertext and persists to SQLite qr_vault',
      (tester) async {
        await tester.runAsync(() async {
          await StorageService.instance.resetForTest();
          StorageService.instance.setDatabaseFactoryForTest(
            databaseFactoryFfi,
            inMemoryDatabasePath,
          );
          await StorageService.instance.database;
        });
        addTearDown(() async {
          await tester.runAsync(() => StorageService.instance.resetForTest());
        });

        await tester.pumpWidget(
          _wrapWithApp(const GeneratorTab(userEmail: 'student@1utar.my')),
        );
        await _pumpUntilLoaded(tester);

        final cipher = 'Q01:*:${QrCodec.encryptPlaintext(_samplePlain2)}';
        final inputField = find.widgetWithText(TextField, '基准二维码内容');
        await tester.ensureVisible(inputField);
        await tester.enterText(inputField, cipher);
        await _pumpUntilLoaded(
          tester,
          () => find.text('上一个 QR · ID 9000002').evaluate().isNotEmpty,
        );

        expect(find.text('上一个 QR · ID 9000002'), findsOneWidget);
        expect(find.widgetWithText(FilterChip, 'UCCD2502'), findsOneWidget);
        final stored = await tester.runAsync(
          () => StorageService.instance.getQrVaultItems(userEmail: 'student@1utar.my'),
        );
        expect(stored!.map((e) => e.serialId).toList(), <String>['9000002']);
      },
    );

    testWidgets(
      '定位 navigates carousel for zero-padded serial IDs and 清空结果 resets probe filter to all',
      (tester) async {
        const zeroPaddedPlain =
            'Q01:*:1:*:2:*:0:*:009001:*:DEMO-101:-:Tutorial:-:1:-:2026-11-02 12:00:-:1.0:*:0';
        final items = <QrVaultItem>[
          QrVaultItem(
            id: 1,
            userEmail: 'student@1utar.my',
            qrKey: QrCodec.buildCanonicalQrKey(zeroPaddedPlain, zeroPaddedPlain),
            rawQr: 'Q01:*:${QrCodec.encryptPlaintext(zeroPaddedPlain)}',
            decryptedPayload: zeroPaddedPlain,
            qrType: 'Q01',
            serialId: '009001',
            courseCode: 'DEMO-101',
            classType: 'Tutorial',
            qrDatetime: '2026-11-02 12:00',
            createdAtIso: '2026-12-01T08:00:00.000',
            lastUsedAtIso: '2026-12-04T08:00:00.000',
          ),
        ];

        await tester.pumpWidget(
          _wrapWithApp(
            GeneratorTab(
              userEmail: 'student@1utar.my',
              initialVaultItems: items,
              probePlaintextForTest: ({
                required plaintext,
                required offset,
                required lat,
                required lon,
                required status,
                required timeoutMs,
              }) async {
                final meta = QrCodec.parsePlaintext(plaintext);
                final body = offset == 1
                    ? 'Q01:*:This version has bug to scan QR code:*:1'
                    : '';
                return QrProbeResult(
                  serialId: meta.serialNumber,
                  offset: offset,
                  courseCode: meta.courseCode,
                  classType: meta.classType,
                  qrDatetime: meta.qrDatetime,
                  plaintext: QrCodec.stripEnv(plaintext),
                  fullPayload: QrCodec.appendEnv(
                    plaintext,
                    lat: lat,
                    lon: lon,
                    status: status,
                  ),
                  encryptedData: 'enc',
                  ciphertext: 'Q01:*:enc',
                  requestUrl: 'https://www.hi-hive.com/QR',
                  classification: QrCodec.classifyProbeResponse(body),
                  httpStatus: 200,
                  durationMs: 10,
                  responseBody: body,
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _tapVisible(tester, find.text('设为基准').first);
        await _tapVisible(tester, find.widgetWithText(ChoiceChip, '基准 + Offset'));
        final countField = find.widgetWithText(TextField, '生成数量 Count');
        await tester.ensureVisible(countField);
        await tester.enterText(countField, '2');
        await _tapVisible(tester, find.text('生成二维码序列'));
        expect(find.text('ID 009001 · Offset 0'), findsOneWidget);

        await _tapVisible(tester, find.text('一键校验本批'), settle: false);
        await _pumpUntilLoaded(
          tester,
          () => find.widgetWithText(FilterChip, '全部 (2)').evaluate().isNotEmpty,
        );

        await _tapVisible(tester, find.text('定位').last);
        expect(find.text('2 / 2'), findsOneWidget);
        expect(find.text('ID 009002 · Offset +1'), findsOneWidget);

        await _tapVisible(tester, find.widgetWithText(FilterChip, '可签到 (1)'));
        expect(
          tester.widget<FilterChip>(find.widgetWithText(FilterChip, '可签到 (1)')).selected,
          isTrue,
        );

        await _tapVisible(tester, find.text('清空结果'));
        expect(
          tester.widget<FilterChip>(find.widgetWithText(FilterChip, '全部 (0)')).selected,
          isTrue,
        );
        expect(
          find.text('点击「校验当前」或「一键校验本批」后，结果会显示在此。'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'clearing base during _probeBatch disables sequence regen and aborts without RangeError or stale cards',
      (tester) async {
        final firstProbeCompleter = Completer<QrProbeResult>();
        var probeCalls = 0;

        final items = <QrVaultItem>[
          QrVaultItem(
            id: 1,
            userEmail: 'student@1utar.my',
            qrKey: QrCodec.buildCanonicalQrKey(_samplePlain1, _samplePlain1),
            rawQr: 'Q01:*:${QrCodec.encryptPlaintext(_samplePlain1)}',
            decryptedPayload: _samplePlain1,
            qrType: 'Q01',
            serialId: '9000001',
            courseCode: 'DEMO-101',
            classType: 'Tutorial',
            qrDatetime: '2026-11-02 12:00',
            createdAtIso: '2026-12-01T08:00:00.000',
            lastUsedAtIso: '2026-12-04T08:00:00.000',
          ),
        ];

        await tester.pumpWidget(
          _wrapWithApp(
            GeneratorTab(
              userEmail: 'student@1utar.my',
              initialVaultItems: items,
              probePlaintextForTest: ({
                required plaintext,
                required offset,
                required lat,
                required lon,
                required status,
                required timeoutMs,
              }) async {
                probeCalls++;
                if (probeCalls == 1) {
                  return firstProbeCompleter.future;
                }
                final meta = QrCodec.parsePlaintext(plaintext);
                return QrProbeResult(
                  serialId: meta.serialNumber,
                  offset: offset,
                  courseCode: meta.courseCode,
                  classType: meta.classType,
                  qrDatetime: meta.qrDatetime,
                  plaintext: QrCodec.stripEnv(plaintext),
                  fullPayload: QrCodec.appendEnv(
                    plaintext,
                    lat: lat,
                    lon: lon,
                    status: status,
                  ),
                  encryptedData: 'enc',
                  ciphertext: 'Q01:*:enc',
                  requestUrl: 'https://www.hi-hive.com/QR',
                  classification: QrCodec.classifyProbeResponse(''),
                  httpStatus: 200,
                  durationMs: 5,
                  responseBody: '',
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _tapVisible(tester, find.text('设为基准').first);
        final countField = find.widgetWithText(TextField, '生成数量 Count');
        await tester.ensureVisible(countField);
        await tester.enterText(countField, '3');
        await _tapVisible(tester, find.text('生成二维码序列'));

        await _tapVisible(tester, find.text('一键校验本批'), settle: false);
        await tester.pump();

        // While batch probing is active, 生成二维码序列 button must be disabled.
        final genButton = tester.widget<ButtonStyleButton>(
          find.ancestor(
            of: find.text('生成二维码序列'),
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
          ),
        );
        expect(genButton.onPressed, isNull);

        // Clear base mid-flight while probe 1 is pending.
        await _tapVisible(tester, find.text('清空'), settle: false);
        await tester.pump();

        firstProbeCompleter.complete(
          const QrProbeResult(
            serialId: 9000002,
            offset: 1,
            courseCode: 'DEMO-101',
            classType: 'Tutorial',
            qrDatetime: '2026-11-02 12:00',
            plaintext: _samplePlain1,
            fullPayload: _samplePlain1,
            encryptedData: 'enc',
            ciphertext: 'Q01:*:enc',
            requestUrl: 'https://www.hi-hive.com/QR',
            classification: QrProbeClassification(
              verdict: QrProbeVerdict.notfound,
              label: '查无此记录',
              note: 'empty',
            ),
            httpStatus: 200,
            durationMs: 10,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(probeCalls, 1);

        // Re-apply base with a different offset and generate sequence: no stale probe cards leaked.
        await _tapVisible(tester, find.text('设为基准').first);
        final offsetField = find.widgetWithText(TextField, '起始偏移 Offset');
        await tester.ensureVisible(offsetField);
        await tester.enterText(offsetField, '10');
        await _tapVisible(tester, find.text('生成二维码序列'));
        expect(find.widgetWithText(FilterChip, '全部 (0)'), findsOneWidget);
        expect(find.text('查无此记录'), findsNothing);
        expect(find.text('ID 9000002 · Offset +1'), findsNothing);
      },
    );

    testWidgets(
      'renders QrVaultPanel at 320px narrow width with zero overflow errors',
      (tester) async {
        await tester.pumpWidget(
          _wrapWithApp(
            Center(
              child: SizedBox(
                width: 320,
                child: QrVaultPanel(
                  items: const <QrVaultItem>[
                    QrVaultItem(
                      id: 1,
                      userEmail: 'student@1utar.my',
                      qrKey: 'k1',
                      rawQr: 'Q01:*:abc',
                      decryptedPayload: _samplePlain1,
                      qrType: 'Q01',
                      serialId: '900000123456',
                      courseCode: 'UCCD-VERY-LONG-COURSE-CODE-101',
                      classType: 'Tutorial',
                      qrDatetime: '2026-11-02 12:00',
                      createdAtIso: '2026-12-01T08:00:00.000',
                      lastUsedAtIso: '2026-12-04T08:00:00.000',
                    ),
                  ],
                  courses: const <String>['UCCD-VERY-LONG-COURSE-CODE-101'],
                  selectedCourse: null,
                  onCourseSelected: (_) {},
                  onSelectAsBase: (_) {},
                  onDeleteItem: (_) async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('设为基准'), findsOneWidget);
      },
    );
  });
}
