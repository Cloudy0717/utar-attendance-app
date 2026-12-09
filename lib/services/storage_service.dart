import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/attendance_record.dart';
import '../models/qr_vault_item.dart';

class StorageService {
  StorageService._();
  static final StorageService instance = StorageService._();

  Database? _db;
  Future<Database>? _openingDb;
  DatabaseFactory? _testFactory;
  String? _testDbPath;

  static String normalizeEmail(String email) => email.trim().toLowerCase();

  @visibleForTesting
  void setDatabaseFactoryForTest(DatabaseFactory factory, String path) {
    _testFactory = factory;
    _testDbPath = path;
  }

  @visibleForTesting
  Future<void> resetForTest() async {
    final pending = _openingDb;
    if (pending != null) {
      try {
        await pending;
      } catch (_) {}
      _openingDb = null;
    }
    await _db?.close();
    _db = null;
    _testFactory = null;
    _testDbPath = null;
  }

  Future<Database> get database async {
    if (_db != null) return _db!;
    final existing = _openingDb;
    if (existing != null) return existing;

    final opening = _openDatabaseInternal();
    _openingDb = opening;
    try {
      final db = await opening;
      _db = db;
      return db;
    } finally {
      if (identical(_openingDb, opening)) {
        _openingDb = null;
      }
    }
  }

  Future<Database> _openDatabaseInternal() async {
    final dbPath = _testDbPath ?? p.join(await getDatabasesPath(), 'utar_attendance.db');
    final options = OpenDatabaseOptions(
      version: 4,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE offline_queue (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            user_email TEXT NOT NULL DEFAULT '',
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
            user_email TEXT NOT NULL DEFAULT '',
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

        await _createQrVaultTable(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(
            "ALTER TABLE attendance_history ADD COLUMN redirect_url TEXT NOT NULL DEFAULT ''",
          );
        }
        if (oldVersion < 3) {
          await db.execute(
            "ALTER TABLE attendance_history ADD COLUMN user_email TEXT NOT NULL DEFAULT ''",
          );
          await _createQrVaultTable(db);
        }
        if (oldVersion < 4) {
          await db.execute(
            "ALTER TABLE offline_queue ADD COLUMN user_email TEXT NOT NULL DEFAULT ''",
          );
        }
      },
    );

    if (_testFactory != null) {
      return _testFactory!.openDatabase(dbPath, options: options);
    }
    return openDatabase(
      dbPath,
      version: options.version,
      onCreate: options.onCreate,
      onUpgrade: options.onUpgrade,
    );
  }

  static Future<void> _createQrVaultTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS qr_vault (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_email TEXT NOT NULL,
        qr_key TEXT NOT NULL,
        raw_qr TEXT NOT NULL,
        decrypted_payload TEXT NOT NULL,
        qr_type TEXT NOT NULL,
        serial_id TEXT NOT NULL DEFAULT '',
        course_code TEXT NOT NULL DEFAULT '',
        class_type TEXT NOT NULL DEFAULT '',
        qr_datetime TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        last_used_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_qr_vault_user_key
      ON qr_vault(user_email, qr_key)
    ''');
  }

  /// Adds an offline attendance item with per-user deduplication so accidental
  /// re-scans of the same QR / WebPlugin payload never create duplicate queue rows.
  Future<int> enqueueOffline(OfflineAttendanceItem item) async {
    final db = await database;
    final email = normalizeEmail(item.userEmail);
    final existing = await db.query(
      'offline_queue',
      where:
          'user_email = ? AND kind = ? AND raw_qr_data = ? AND webplugin_type = ? AND webplugin_data = ?',
      whereArgs: [
        email,
        item.kind.name,
        item.rawQrData,
        item.webPluginType,
        item.webPluginData,
      ],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      return (existing.first['id'] as num).toInt();
    }
    final map = item.toDbMap()..['user_email'] = email;
    return db.insert('offline_queue', map);
  }

  /// Mirrors WebView `FIELDTYPE_STORE_ATTENDANCE_RECORD` (Type 14):
  /// stores or replaces a per-user pending WebPlugin offline payload keyed by `webPluginType`.
  Future<void> upsertWebPluginOffline({
    required String userEmail,
    required int webPluginType,
    required String data,
  }) async {
    final db = await database;
    final email = normalizeEmail(userEmail);
    if (email.isEmpty) return;
    await db.delete(
      'offline_queue',
      where: 'user_email = ? AND kind = ? AND webplugin_type = ?',
      whereArgs: [email, OfflineKind.webPlugin.name, webPluginType],
    );
    await db.insert(
      'offline_queue',
      OfflineAttendanceItem(
        userEmail: email,
        kind: OfflineKind.webPlugin,
        qrType: 'WEB_$webPluginType',
        decryptedQrPayload: '',
        gpsCoordinates: '0:*:0',
        rawQrData: data,
        webPluginType: webPluginType,
        webPluginData: data,
        createdAtIso: DateTime.now().toIso8601String(),
        source: AttendanceSource.webPlugin,
      ).toDbMap(),
    );
  }

  /// Mirrors WebView `FIELDTYPE_CLEAR_ATTENDANCE_RECORD` (Type 15).
  Future<void> clearWebPluginOffline({
    required String userEmail,
    required int webPluginType,
  }) async {
    final db = await database;
    final email = normalizeEmail(userEmail);
    if (email.isEmpty) return;
    await db.delete(
      'offline_queue',
      where: 'user_email = ? AND kind = ? AND webplugin_type = ?',
      whereArgs: [email, OfflineKind.webPlugin.name, webPluginType],
    );
  }

  Future<List<OfflineAttendanceItem>> getOfflineQueue({String? userEmail}) async {
    final db = await database;
    if (userEmail == null) {
      final rows = await db.query('offline_queue', orderBy: 'id ASC');
      return rows.map(OfflineAttendanceItem.fromDbMap).toList();
    }
    final normalized = normalizeEmail(userEmail);
    if (normalized.isEmpty) {
      return const <OfflineAttendanceItem>[];
    }
    final rows = await db.query(
      'offline_queue',
      where: 'user_email = ?',
      whereArgs: [normalized],
      orderBy: 'id ASC',
    );
    return rows.map(OfflineAttendanceItem.fromDbMap).toList();
  }

  Future<void> removeOfflineItem(int id, {String? userEmail}) async {
    final db = await database;
    if (userEmail == null) {
      await db.delete('offline_queue', where: 'id = ?', whereArgs: [id]);
    } else {
      await db.delete(
        'offline_queue',
        where: 'id = ? AND user_email = ?',
        whereArgs: [id, normalizeEmail(userEmail)],
      );
    }
  }

  Future<void> markOfflineRetryFailed(int id, String errorMsg) async {
    final db = await database;
    await db.rawUpdate(
      'UPDATE offline_queue SET retry_count = retry_count + 1, last_error = ? WHERE id = ?',
      [errorMsg, id],
    );
  }

  Future<int> countLegacyUnownedOfflineQueue() async {
    final db = await database;
    final rows = await db.rawQuery(
      "SELECT COUNT(*) AS cnt FROM offline_queue WHERE user_email = ''",
    );
    return (rows.first['cnt'] as num?)?.toInt() ?? 0;
  }

  Future<int> claimLegacyOfflineQueue(String userEmail) async {
    final normalized = normalizeEmail(userEmail);
    if (normalized.isEmpty) return 0;
    final db = await database;
    return db.update(
      'offline_queue',
      <String, dynamic>{'user_email': normalized},
      where: "user_email = ''",
    );
  }

  Future<int> insertReceipt(AttendanceReceipt receipt) async {
    final db = await database;
    return db.insert('attendance_history', receipt.toDbMap());
  }

  Future<List<AttendanceReceipt>> getHistory({String? userEmail}) async {
    final db = await database;
    if (userEmail == null) {
      final rows = await db.query('attendance_history', orderBy: 'id DESC');
      return rows.map(AttendanceReceipt.fromDbMap).toList();
    }
    final normalized = normalizeEmail(userEmail);
    if (normalized.isEmpty) {
      return const <AttendanceReceipt>[];
    }
    final rows = await db.query(
      'attendance_history',
      where: 'user_email = ?',
      whereArgs: [normalized],
      orderBy: 'id DESC',
    );
    return rows.map(AttendanceReceipt.fromDbMap).toList();
  }

  Future<void> clearHistory({String? userEmail}) async {
    final db = await database;
    if (userEmail == null) {
      await db.delete('attendance_history');
    } else {
      await db.delete(
        'attendance_history',
        where: 'user_email = ?',
        whereArgs: [normalizeEmail(userEmail)],
      );
    }
  }

  Future<int> countLegacyUnownedHistory() async {
    final db = await database;
    final rows = await db.rawQuery(
      "SELECT COUNT(*) AS cnt FROM attendance_history WHERE user_email = ''",
    );
    return (rows.first['cnt'] as num?)?.toInt() ?? 0;
  }

  Future<int> claimLegacyHistory(String userEmail) async {
    final normalized = normalizeEmail(userEmail);
    if (normalized.isEmpty) return 0;
    final db = await database;
    return db.update(
      'attendance_history',
      <String, dynamic>{'user_email': normalized},
      where: "user_email = ''",
    );
  }

  Future<int> upsertQrVaultItem(QrVaultItem item) async {
    final db = await database;
    final email = normalizeEmail(item.userEmail);
    return db.transaction((txn) async {
      final existing = await txn.query(
        'qr_vault',
        where: 'user_email = ? AND qr_key = ?',
        whereArgs: [email, item.qrKey],
        limit: 1,
      );
      if (existing.isEmpty) {
        final map = item.toDbMap()..['user_email'] = email;
        return txn.insert('qr_vault', map);
      }

      final row = existing.first;
      final id = (row['id'] as num).toInt();
      final oldCourse = (row['course_code'] as String?) ?? '';
      final oldClassType = (row['class_type'] as String?) ?? '';
      final oldDatetime = (row['qr_datetime'] as String?) ?? '';
      const fallbackCourses = <String>{'Event (E01)', 'Location (LQR)'};
      final canUpgradeCourse = item.courseCode.isNotEmpty &&
          (oldCourse.isEmpty ||
              (fallbackCourses.contains(oldCourse) &&
                  !fallbackCourses.contains(item.courseCode)));

      await txn.update(
        'qr_vault',
        <String, dynamic>{
          'raw_qr': item.rawQr,
          'decrypted_payload': item.decryptedPayload,
          if (canUpgradeCourse) 'course_code': item.courseCode,
          if (oldClassType.isEmpty && item.classType.isNotEmpty) 'class_type': item.classType,
          if (oldDatetime.isEmpty && item.qrDatetime.isNotEmpty) 'qr_datetime': item.qrDatetime,
          'last_used_at': item.lastUsedAtIso,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      return id;
    });
  }

  Future<List<QrVaultItem>> getQrVaultItems({
    required String userEmail,
    String? courseCode,
  }) async {
    final db = await database;
    final email = normalizeEmail(userEmail);
    final hasCourseFilter = courseCode != null && courseCode.trim().isNotEmpty;
    final rows = await db.query(
      'qr_vault',
      where: hasCourseFilter ? 'user_email = ? AND course_code = ?' : 'user_email = ?',
      whereArgs: hasCourseFilter ? [email, courseCode.trim()] : [email],
      orderBy: 'last_used_at DESC, id DESC',
    );
    return rows.map(QrVaultItem.fromDbMap).toList();
  }

  Future<List<String>> getDistinctVaultCourses(String userEmail) async {
    final db = await database;
    final email = normalizeEmail(userEmail);
    final rows = await db.rawQuery(
      '''
      SELECT DISTINCT course_code
      FROM qr_vault
      WHERE user_email = ? AND course_code != ''
      ORDER BY course_code ASC
      ''',
      [email],
    );
    return rows
        .map((r) => (r['course_code'] as String?) ?? '')
        .where((c) => c.isNotEmpty)
        .toList();
  }

  Future<void> deleteQrVaultItem({
    required int id,
    required String userEmail,
  }) async {
    final db = await database;
    await db.delete(
      'qr_vault',
      where: 'id = ? AND user_email = ?',
      whereArgs: [id, normalizeEmail(userEmail)],
    );
  }
}
