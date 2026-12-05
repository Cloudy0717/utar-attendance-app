import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:utar_attendance_app/models/attendance_record.dart';
import 'package:utar_attendance_app/models/qr_vault_item.dart';
import 'package:utar_attendance_app/services/storage_service.dart';

void main() {
  setUpAll(() {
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
  });
}
