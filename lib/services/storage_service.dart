import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/attendance_record.dart';

class StorageService {
  StorageService._();
  static final StorageService instance = StorageService._();

  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dbDir = await getDatabasesPath();
    final dbPath = p.join(dbDir, 'utar_attendance.db');
    _db = await openDatabase(
      dbPath,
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
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(
            "ALTER TABLE attendance_history ADD COLUMN redirect_url TEXT NOT NULL DEFAULT ''",
          );
        }
      },
    );
    return _db!;
  }

  /// Adds an offline attendance item with deduplication so accidental re-scans
  /// of the same QR / WebPlugin payload never create duplicate queue rows.
  Future<int> enqueueOffline(OfflineAttendanceItem item) async {
    final db = await database;
    final existing = await db.query(
      'offline_queue',
      where: 'kind = ? AND raw_qr_data = ? AND webplugin_type = ? AND webplugin_data = ?',
      whereArgs: [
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
    return db.insert('offline_queue', item.toDbMap());
  }

  /// Mirrors WebView `FIELDTYPE_STORE_ATTENDANCE_RECORD` (Type 14):
  /// stores or replaces a pending WebPlugin offline payload keyed by `webPluginType`.
  Future<void> upsertWebPluginOffline({
    required int webPluginType,
    required String data,
  }) async {
    final db = await database;
    await db.delete(
      'offline_queue',
      where: 'kind = ? AND webplugin_type = ?',
      whereArgs: [OfflineKind.webPlugin.name, webPluginType],
    );
    await db.insert(
      'offline_queue',
      OfflineAttendanceItem(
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
  Future<void> clearWebPluginOffline(int webPluginType) async {
    final db = await database;
    await db.delete(
      'offline_queue',
      where: 'kind = ? AND webplugin_type = ?',
      whereArgs: [OfflineKind.webPlugin.name, webPluginType],
    );
  }

  Future<List<OfflineAttendanceItem>> getOfflineQueue() async {
    final db = await database;
    final rows = await db.query('offline_queue', orderBy: 'id ASC');
    return rows.map(OfflineAttendanceItem.fromDbMap).toList();
  }

  Future<void> removeOfflineItem(int id) async {
    final db = await database;
    await db.delete('offline_queue', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> markOfflineRetryFailed(int id, String errorMsg) async {
    final db = await database;
    await db.rawUpdate(
      'UPDATE offline_queue SET retry_count = retry_count + 1, last_error = ? WHERE id = ?',
      [errorMsg, id],
    );
  }

  Future<int> insertReceipt(AttendanceReceipt receipt) async {
    final db = await database;
    return db.insert('attendance_history', receipt.toDbMap());
  }

  Future<List<AttendanceReceipt>> getHistory() async {
    final db = await database;
    final rows = await db.query('attendance_history', orderBy: 'id DESC');
    return rows.map(AttendanceReceipt.fromDbMap).toList();
  }

  Future<void> clearHistory() async {
    final db = await database;
    await db.delete('attendance_history');
  }
}
