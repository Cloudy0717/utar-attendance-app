import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:utar_attendance_app/models/attendance_record.dart';
import 'package:utar_attendance_app/models/qr_vault_item.dart';
import 'package:utar_attendance_app/models/user_session.dart';
import 'package:utar_attendance_app/services/attendance_service.dart';
import 'package:utar_attendance_app/services/auth_service.dart';
import 'package:utar_attendance_app/services/qr_codec.dart';
import 'package:utar_attendance_app/services/storage_service.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
  });

  setUp(() async {
    await StorageService.instance.resetForTest();
    StorageService.instance.setDatabaseFactoryForTest(
      databaseFactoryFfi,
      inMemoryDatabasePath,
    );
  });

  tearDown(() async {
    await StorageService.instance.resetForTest();
  });

  group('StorageService v3 per-user qr_vault and attendance_history', () {
    test('isolates attendance_history and qr_vault strictly by user_email', () async {
      await StorageService.instance.insertReceipt(
        const AttendanceReceipt(
          userEmail: 'alice@1utar.my',
          qrType: 'Q01',
          isSuccess: true,
          title: 'Alice Class',
          message: 'UCCD1001',
          fields: [],
          rawResponse: 'ok',
          rawQrData: 'Q01a',
          scannedAtIso: '2026-12-04T09:00:00.000',
          source: AttendanceSource.camera,
        ),
      );
      await StorageService.instance.insertReceipt(
        const AttendanceReceipt(
          userEmail: 'bob@1utar.my',
          qrType: 'Q01',
          isSuccess: true,
          title: 'Bob Class',
          message: 'UCCD2002',
          fields: [],
          rawResponse: 'ok',
          rawQrData: 'Q01b',
          scannedAtIso: '2026-12-04T09:05:00.000',
          source: AttendanceSource.camera,
        ),
      );

      final aliceHist = await StorageService.instance.getHistory(userEmail: 'ALICE@1utar.my ');
      final bobHist = await StorageService.instance.getHistory(userEmail: 'bob@1utar.my');
      expect(aliceHist.map((r) => r.title).toList(), ['Alice Class']);
      expect(bobHist.map((r) => r.title).toList(), ['Bob Class']);

      await StorageService.instance.upsertQrVaultItem(
        const QrVaultItem(
          userEmail: 'ALICE@1utar.my ',
          qrKey: 'shared_key',
          rawQr: 'Q01:*:alice',
          decryptedPayload: 'Q01:*:alice_plain',
          qrType: 'Q01',
          serialId: '1001',
          courseCode: 'UCCD1001',
          classType: 'Lecture',
          qrDatetime: '2026-12-01 09:00',
          createdAtIso: '2026-12-01T09:00:00.000',
          lastUsedAtIso: '2026-12-01T09:00:00.000',
        ),
      );
      await StorageService.instance.upsertQrVaultItem(
        const QrVaultItem(
          userEmail: 'bob@1utar.my',
          qrKey: 'shared_key',
          rawQr: 'Q01:*:bob',
          decryptedPayload: 'Q01:*:bob_plain',
          qrType: 'Q01',
          serialId: '2002',
          courseCode: 'UCCD2002',
          classType: 'Tutorial',
          qrDatetime: '2026-12-02 10:00',
          createdAtIso: '2026-12-02T10:00:00.000',
          lastUsedAtIso: '2026-12-02T10:00:00.000',
        ),
      );

      final aliceVault = await StorageService.instance.getQrVaultItems(userEmail: 'alice@1utar.my');
      final bobVault = await StorageService.instance.getQrVaultItems(userEmail: 'BOB@1utar.my');
      expect(aliceVault.map((v) => v.serialId).toList(), ['1001']);
      expect(bobVault.map((v) => v.serialId).toList(), ['2002']);

      // Deleting Alice's item using Bob's email must not delete Alice's row.
      await StorageService.instance.deleteQrVaultItem(
        id: aliceVault.first.id!,
        userEmail: 'bob@1utar.my',
      );
      expect(
        (await StorageService.instance.getQrVaultItems(userEmail: 'alice@1utar.my')).length,
        1,
      );

      // Clearing history for Alice must not delete Bob's history.
      await StorageService.instance.clearHistory(userEmail: 'alice@1utar.my');
      expect(await StorageService.instance.getHistory(userEmail: 'alice@1utar.my'), isEmpty);
      expect((await StorageService.instance.getHistory(userEmail: 'bob@1utar.my')).length, 1);
    });

    test('deduplicates qr_vault per user, lists newest first, filters by course, and deletes', () async {
      await StorageService.instance.upsertQrVaultItem(
        const QrVaultItem(
          userEmail: 'alice@1utar.my',
          qrKey: 'key_1001',
          rawQr: 'Q01:*:aaa',
          decryptedPayload: 'Q01:*:1:*:2:*:0:*:1001:*:UCCD1001:-:Lecture:-:1:-:2026-12-01 09:00:-:1.0:*:0',
          qrType: 'Q01',
          serialId: '1001',
          courseCode: 'UCCD1001',
          classType: 'Lecture',
          qrDatetime: '2026-12-01 09:00',
          createdAtIso: '2026-12-01T09:00:00.000',
          lastUsedAtIso: '2026-12-01T09:00:00.000',
        ),
      );
      await StorageService.instance.upsertQrVaultItem(
        const QrVaultItem(
          userEmail: 'alice@1utar.my',
          qrKey: 'key_2002',
          rawQr: 'Q01:*:bbb',
          decryptedPayload: 'Q01:*:1:*:2:*:0:*:2002:*:UCCD2002:-:Tutorial:-:1:-:2026-12-02 10:00:-:1.0:*:0',
          qrType: 'Q01',
          serialId: '2002',
          courseCode: 'UCCD2002',
          classType: 'Tutorial',
          qrDatetime: '2026-12-02 10:00',
          createdAtIso: '2026-12-02T10:00:00.000',
          lastUsedAtIso: '2026-12-02T10:00:00.000',
        ),
      );

      // Re-upsert key_1001 with newer timestamp -> must update in-place, not duplicate
      await StorageService.instance.upsertQrVaultItem(
        const QrVaultItem(
          userEmail: 'alice@1utar.my',
          qrKey: 'key_1001',
          rawQr: 'Q01:*:aaa',
          decryptedPayload: 'Q01:*:1:*:2:*:0:*:1001:*:UCCD1001:-:Lecture:-:1:-:2026-12-01 09:00:-:1.0:*:0',
          qrType: 'Q01',
          serialId: '1001',
          courseCode: 'UCCD1001',
          classType: 'Lecture',
          qrDatetime: '2026-12-01 09:00',
          createdAtIso: '2026-12-03T08:00:00.000',
          lastUsedAtIso: '2026-12-03T08:00:00.000',
        ),
      );

      final all = await StorageService.instance.getQrVaultItems(userEmail: 'alice@1utar.my');
      expect(all.length, 2);
      expect(all.first.serialId, '1001'); // newest last_used_at first

      final courses = await StorageService.instance.getDistinctVaultCourses('alice@1utar.my');
      expect(courses, ['UCCD1001', 'UCCD2002']);

      final filtered = await StorageService.instance.getQrVaultItems(
        userEmail: 'alice@1utar.my',
        courseCode: 'UCCD2002',
      );
      expect(filtered.length, 1);
      expect(filtered.first.serialId, '2002');

      // Delete UCCD2002 entry -> UCCD2002 disappears from distinct course list
      await StorageService.instance.deleteQrVaultItem(
        id: filtered.first.id!,
        userEmail: 'alice@1utar.my',
      );
      final coursesAfterDelete = await StorageService.instance.getDistinctVaultCourses('alice@1utar.my');
      expect(coursesAfterDelete, ['UCCD1001']);
    });

    test('upgrades v2 database to v3 preserving legacy history and creating qr_vault', () async {
      final tempDir = await Directory.systemTemp.createTemp('utar_storage_v2_upgrade_');
      addTearDown(() async {
        await StorageService.instance.resetForTest();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final dbFilePath = p.join(tempDir.path, 'legacy_v2.db');
      final v2Db = await databaseFactoryFfi.openDatabase(
        dbFilePath,
        options: OpenDatabaseOptions(
          version: 2,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE offline_queue (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                kind TEXT NOT NULL,
                qr_type TEXT NOT NULL,
                decrypted_qr TEXT NOT NULL,
                gps_coords TEXT NOT NULL,
                raw_qr_data TEXT NOT NULL,
                webplugin_type INTEGER NOT NULL,
                webplugin_data TEXT NOT NULL,
                created_at TEXT NOT NULL,
                source TEXT NOT NULL,
                retry_count INTEGER NOT NULL DEFAULT 0,
                last_error TEXT NOT NULL DEFAULT ''
              )
            ''');
            await db.execute('''
              CREATE TABLE attendance_history (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                qr_type TEXT NOT NULL,
                is_success INTEGER NOT NULL,
                title TEXT NOT NULL,
                message TEXT NOT NULL,
                fields_json TEXT NOT NULL,
                raw_response TEXT NOT NULL,
                raw_qr_data TEXT NOT NULL,
                scanned_at TEXT NOT NULL,
                source TEXT NOT NULL,
                latitude REAL,
                longitude REAL,
                was_offline INTEGER NOT NULL DEFAULT 0,
                redirect_url TEXT NOT NULL DEFAULT ''
              )
            ''');
          },
        ),
      );

      await v2Db.insert('attendance_history', <String, dynamic>{
        'qr_type': 'Q01',
        'is_success': 1,
        'title': 'Legacy v2 Record',
        'message': 'UCCD1001',
        'fields_json': '[]',
        'raw_response': 'ok',
        'raw_qr_data': 'Q01legacy',
        'scanned_at': '2026-11-01T08:00:00.000',
        'source': 'camera',
        'was_offline': 0,
        'redirect_url': '',
      });
      await v2Db.close();

      await StorageService.instance.resetForTest();
      StorageService.instance.setDatabaseFactoryForTest(
        databaseFactoryFfi,
        dbFilePath,
      );

      final allHistory = await StorageService.instance.getHistory();
      expect(allHistory.length, 1);
      expect(allHistory.first.title, 'Legacy v2 Record');
      expect(allHistory.first.userEmail, '');

      // New scoped history & qr_vault work after migration.
      await StorageService.instance.insertReceipt(
        const AttendanceReceipt(
          userEmail: 'alice@1utar.my',
          qrType: 'Q01',
          isSuccess: true,
          title: 'Migrated v3 Record',
          message: 'UCCD3003',
          fields: [],
          rawResponse: 'ok',
          rawQrData: 'Q01v3',
          scannedAtIso: '2026-12-04T10:00:00.000',
          source: AttendanceSource.camera,
        ),
      );
      final aliceHistory = await StorageService.instance.getHistory(userEmail: 'alice@1utar.my');
      expect(aliceHistory.map((r) => r.title).toList(), ['Migrated v3 Record']);

      final id = await StorageService.instance.upsertQrVaultItem(
        const QrVaultItem(
          userEmail: 'alice@1utar.my',
          qrKey: 'migrated_key',
          rawQr: 'Q01:*:mig',
          decryptedPayload: 'Q01:*:mig_plain',
          qrType: 'Q01',
          serialId: '3003',
          courseCode: 'UCCD3003',
          classType: 'Practical',
          qrDatetime: '2026-12-04 10:00',
          createdAtIso: '2026-12-04T10:00:00.000',
          lastUsedAtIso: '2026-12-04T10:00:00.000',
        ),
      );
      expect(id, greaterThan(0));
      final vaultItems = await StorageService.instance.getQrVaultItems(userEmail: 'alice@1utar.my');
      expect(vaultItems.map((e) => e.serialId).toList(), ['3003']);
    });

    test('getHistory(userEmail: "") returns [] and clearHistory(userEmail: "") preserves other users', () async {
      await StorageService.instance.insertReceipt(
        const AttendanceReceipt(
          userEmail: 'alice@1utar.my',
          qrType: 'Q01',
          isSuccess: true,
          title: 'Alice Record',
          message: 'UCCD1001',
          fields: [],
          rawResponse: 'ok',
          rawQrData: 'Q01a',
          scannedAtIso: '2026-12-04T09:00:00.000',
          source: AttendanceSource.camera,
        ),
      );
      await StorageService.instance.insertReceipt(
        const AttendanceReceipt(
          userEmail: '',
          qrType: 'Q01',
          isSuccess: true,
          title: 'Unowned Legacy Record',
          message: 'UCCD0000',
          fields: [],
          rawResponse: 'ok',
          rawQrData: 'Q01empty',
          scannedAtIso: '2026-12-04T08:00:00.000',
          source: AttendanceSource.camera,
        ),
      );

      expect(await StorageService.instance.getHistory(userEmail: ''), isEmpty);
      expect(await StorageService.instance.getHistory(userEmail: '   '), isEmpty);
      expect((await StorageService.instance.getHistory()).length, 2);

      await StorageService.instance.clearHistory(userEmail: '');
      final aliceHist = await StorageService.instance.getHistory(userEmail: 'alice@1utar.my');
      expect(aliceHist.map((r) => r.title).toList(), ['Alice Record']);
      expect((await StorageService.instance.getHistory()).length, 1);
    });

    test('concurrent database init and concurrent upsertQrVaultItem calls succeed cleanly', () async {
      final dbs = await Future.wait([
        StorageService.instance.database,
        StorageService.instance.database,
        StorageService.instance.database,
      ]);
      expect(identical(dbs[0], dbs[1]), isTrue);
      expect(identical(dbs[1], dbs[2]), isTrue);

      await Future.wait([
        for (var i = 0; i < 6; i++)
          StorageService.instance.upsertQrVaultItem(
            QrVaultItem(
              userEmail: 'alice@1utar.my',
              qrKey: 'concurrent_key',
              rawQr: 'Q01:*:c$i',
              decryptedPayload: 'Q01:*:1:*:2:*:0:*:9001:*:UCCD1001:-:Lecture:-:1:-:2026-12-04 09:00:-:1.0:*:0',
              qrType: 'Q01',
              serialId: '9001',
              courseCode: 'UCCD1001',
              classType: 'Lecture',
              qrDatetime: '2026-12-04 09:00',
              createdAtIso: '2026-12-04T09:00:0$i.000',
              lastUsedAtIso: '2026-12-04T09:00:0$i.000',
            ),
          ),
      ]);

      final vault = await StorageService.instance.getQrVaultItems(userEmail: 'alice@1utar.my');
      expect(vault.length, 1);
      expect(vault.first.serialId, '9001');
    });
  });

  group('AttendanceService.processQrCode vault sync, offline queue, and legacy claim', () {
    const aliceSession = UserSession(
      sessionId: 'sess_alice',
      email: 'Alice@1utar.my ',
      firstName: 'Alice',
      mobileRegion: '60',
      mobileNumber: '123456',
      communityId: 78,
      communityTitle: 'UTAR',
      themeColor: '#1E3A5F',
      isScanHiveBeta: true,
      configList: <String, String>{},
      rawUserJson: <String, dynamic>{},
    );
    const bobSession = UserSession(
      sessionId: 'sess_bob',
      email: 'bob@1utar.my',
      firstName: 'Bob',
      mobileRegion: '60',
      mobileNumber: '654321',
      communityId: 78,
      communityTitle: 'UTAR',
      themeColor: '#1E3A5F',
      isScanHiveBeta: true,
      configList: <String, String>{},
      rawUserJson: <String, dynamic>{},
    );

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      AuthService.instance.setSessionForTest(aliceSession);
      AttendanceService.instance.resetForTest();
    });

    tearDown(() {
      AuthService.instance.setSessionForTest(null);
      AttendanceService.instance.resetForTest();
    });

    test('decrypts both Q01:*:<b64> and Q01<b64>, saves deduplicated vault entry, enriches courseCode, and inserts user-scoped receipt', () async {
      const q01PlainNoCourse = 'Q01:*:0:*:2:*:0:*:9001234';
      final b64 = QrCodec.encryptPlaintext(q01PlainNoCourse);

      AttendanceService.instance.connectivityCheckForTest =
          () async => <ConnectivityResult>[ConnectivityResult.wifi];
      AttendanceService.instance.scanHiveGetForTest = (_) async =>
          'Q01:*:u:*:t:*:d:*:x:*:UCCD2502:-:Lecture:-:L1:-:30 Nov 2026 10:00AM:-:2.0:*:0';

      final first = await AttendanceService.instance.processQrCode(
        rawQr: 'Q01:*:$b64',
        source: AttendanceSource.camera,
      );
      expect(first.isOfflineQueued, isFalse);
      expect(first.receipt!.userEmail, 'alice@1utar.my');
      expect(first.receipt!.isSuccess, isTrue);

      final second = await AttendanceService.instance.processQrCode(
        rawQr: 'Q01$b64',
        source: AttendanceSource.gallery,
      );
      expect(second.isOfflineQueued, isFalse);
      expect(second.receipt!.userEmail, 'alice@1utar.my');

      final aliceVault =
          await StorageService.instance.getQrVaultItems(userEmail: 'alice@1utar.my');
      expect(aliceVault.length, 1);
      expect(aliceVault.first.serialId, '9001234');
      expect(aliceVault.first.courseCode, 'UCCD2502');
      expect(aliceVault.first.rawQr, 'Q01$b64');

      final aliceHist =
          await StorageService.instance.getHistory(userEmail: 'alice@1utar.my');
      expect(aliceHist.length, 2);
      expect(
        await StorageService.instance.getHistory(userEmail: 'bob@1utar.my'),
        isEmpty,
      );

      // E01 event fallback ('Event (E01)') is enriched to actual Event title from receipt.
      const e01Plain = 'E01:*:0:*:1:*:0:*:770011';
      final e01B64 = QrCodec.encryptPlaintext(e01Plain);
      AttendanceService.instance.scanHiveGetForTest = (_) async =>
          'E01:*:u:*:t:*:d:*:x:*:FYP Talk:-:09:00 AM:-:11:00 AM:-:DK1:*:0';

      await AttendanceService.instance.processQrCode(
        rawQr: 'E01$e01B64',
        source: AttendanceSource.camera,
      );

      final vaultAfterEvent =
          await StorageService.instance.getQrVaultItems(userEmail: 'alice@1utar.my');
      final eventItem =
          vaultAfterEvent.firstWhere((item) => item.qrType == 'E01');
      expect(eventItem.courseCode, 'FYP Talk');
    });

    test('queues offline per user on no internet or Dio timeout, isolates users, and replays on syncOfflineQueue', () async {
      const alicePlain =
          'Q01:*:0:*:2:*:0:*:9005555:*:UCCD3003:-:Tutorial:-:1:-:2026-12-04 11:00:-:1.0:*:0';
      final aliceB64 = QrCodec.encryptPlaintext(alicePlain);
      const bobPlain =
          'Q01:*:0:*:2:*:0:*:9006666:*:UCCD4004:-:Lecture:-:1:-:2026-12-04 12:00:-:1.0:*:0';
      final bobB64 = QrCodec.encryptPlaintext(bobPlain);

      AttendanceService.instance.connectivityCheckForTest =
          () async => <ConnectivityResult>[ConnectivityResult.none];

      final queued1 = await AttendanceService.instance.processQrCode(
        rawQr: 'Q01:*:$aliceB64',
        source: AttendanceSource.camera,
      );
      expect(queued1.isOfflineQueued, isTrue);
      expect(queued1.queuedItem?.userEmail, 'alice@1utar.my');
      expect(AttendanceService.instance.pendingCount, 1);

      final vault =
          await StorageService.instance.getQrVaultItems(userEmail: 'alice@1utar.my');
      expect(vault.length, 1);
      expect(vault.first.serialId, '9005555');
      expect(vault.first.courseCode, 'UCCD3003');

      // Dio timeout also queues without creating duplicate row for identical payload
      AttendanceService.instance.connectivityCheckForTest =
          () async => <ConnectivityResult>[ConnectivityResult.wifi];
      AttendanceService.instance.scanHiveGetForTest = (url) async {
        throw DioException(
          requestOptions: RequestOptions(path: url),
          type: DioExceptionType.receiveTimeout,
        );
      };

      final queued2 = await AttendanceService.instance.processQrCode(
        rawQr: 'Q01:*:$aliceB64',
        source: AttendanceSource.gallery,
      );
      expect(queued2.isOfflineQueued, isTrue);
      expect(AttendanceService.instance.pendingCount, 1);

      // Queue an item for Bob -> isolated from Alice
      AuthService.instance.setSessionForTest(bobSession);
      AttendanceService.instance.connectivityCheckForTest =
          () async => <ConnectivityResult>[ConnectivityResult.none];
      final bobQueued = await AttendanceService.instance.processQrCode(
        rawQr: 'Q01$bobB64',
        source: AttendanceSource.camera,
      );
      expect(bobQueued.isOfflineQueued, isTrue);
      expect(AttendanceService.instance.pendingCount, 1);

      // Switch back to Alice and replay online -> only Alice's queue is replayed
      AuthService.instance.setSessionForTest(aliceSession);
      await AttendanceService.instance.refreshPendingCount();
      expect(AttendanceService.instance.pendingCount, 1);

      AttendanceService.instance.connectivityCheckForTest =
          () async => <ConnectivityResult>[ConnectivityResult.wifi];
      AttendanceService.instance.scanHiveGetForTest = (_) async =>
          'Q01:*:u:*:t:*:d:*:x:*:UCCD3003:-:Tutorial:-:1:-:2026-12-04 11:00:-:1.0:*:0';

      final summary = await AttendanceService.instance.syncOfflineQueue();
      expect(summary.attempted, 1);
      expect(summary.succeeded, 1);
      expect(summary.failed, 0);
      expect(AttendanceService.instance.pendingCount, 0);

      final aliceHist =
          await StorageService.instance.getHistory(userEmail: 'alice@1utar.my');
      expect(aliceHist.length, 1);
      expect(aliceHist.first.wasOfflineSubmission, isTrue);
      expect(aliceHist.first.source, AttendanceSource.offlineReplay);

      // Bob's queued item remains untouched
      final bobQueue =
          await StorageService.instance.getOfflineQueue(userEmail: 'bob@1utar.my');
      expect(bobQueue.length, 1);
      expect(bobQueue.first.rawQrData, 'Q01$bobB64');
      expect(
        await StorageService.instance.getHistory(userEmail: 'bob@1utar.my'),
        isEmpty,
      );
    });

    test('claimLegacyHistory and claimLegacyOfflineQueue migrate empty-email records without affecting other users', () async {
      await StorageService.instance.insertReceipt(
        const AttendanceReceipt(
          userEmail: '',
          qrType: 'Q01',
          isSuccess: true,
          title: 'Legacy Pre-v3 Receipt',
          message: 'UCCD1001',
          fields: [],
          rawResponse: 'ok',
          rawQrData: 'Q01old',
          scannedAtIso: '2026-11-10T09:00:00.000',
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
          scannedAtIso: '2026-12-01T09:00:00.000',
          source: AttendanceSource.camera,
        ),
      );
      await StorageService.instance.enqueueOffline(
        const OfflineAttendanceItem(
          userEmail: '',
          kind: OfflineKind.scanHiveQr,
          qrType: '2',
          decryptedQrPayload: 'Q01:*:0:*:2',
          gpsCoordinates: '0:*:0',
          rawQrData: 'Q01oldqueue',
          webPluginType: 0,
          webPluginData: '',
          createdAtIso: '2026-11-10T09:00:00.000',
          source: AttendanceSource.camera,
        ),
      );

      expect(await StorageService.instance.countLegacyUnownedHistory(), 1);
      expect(await StorageService.instance.countLegacyUnownedOfflineQueue(), 1);

      final claimedHist =
          await StorageService.instance.claimLegacyHistory('alice@1utar.my');
      final claimedQueue =
          await StorageService.instance.claimLegacyOfflineQueue('alice@1utar.my');
      expect(claimedHist, 1);
      expect(claimedQueue, 1);

      expect(await StorageService.instance.countLegacyUnownedHistory(), 0);
      expect(await StorageService.instance.countLegacyUnownedOfflineQueue(), 0);

      final aliceHist =
          await StorageService.instance.getHistory(userEmail: 'alice@1utar.my');
      final bobHist =
          await StorageService.instance.getHistory(userEmail: 'bob@1utar.my');
      expect(aliceHist.map((e) => e.title).toList(), ['Legacy Pre-v3 Receipt']);
      expect(bobHist.map((e) => e.title).toList(), ['Bob Receipt']);
      expect(
        (await StorageService.instance.getOfflineQueue(userEmail: 'alice@1utar.my'))
            .length,
        1,
      );
    });
  });
}
