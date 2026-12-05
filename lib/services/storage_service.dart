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
      version: 3,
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
