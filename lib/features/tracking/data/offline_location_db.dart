import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../domain/models/location_point.dart';

class OfflineLocationDb {
  static final OfflineLocationDb instance = OfflineLocationDb._init();
  static Database? _database;

  OfflineLocationDb._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('family_location_offline.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, filePath);

    return await openDatabase(
      path,
      version: 1,
      onCreate: _createDB,
      onOpen: (db) async {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS dismissed_sos_alerts (
            alert_id TEXT PRIMARY KEY,
            dismissed_at TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS virtual_location_override (
            id INTEGER PRIMARY KEY CHECK (id = 1),
            lat REAL NOT NULL,
            lng REAL NOT NULL,
            label TEXT NOT NULL,
            activated_at TEXT NOT NULL
          )
        ''');
      },
    );
  }

  Future<void> _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE offline_locations (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id TEXT NOT NULL,
        lat REAL NOT NULL,
        lng REAL NOT NULL,
        speed REAL NOT NULL,
        heading REAL NOT NULL,
        accuracy REAL NOT NULL,
        recorded_at TEXT NOT NULL,
        is_history INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE INDEX idx_offline_recorded ON offline_locations (recorded_at ASC)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS dismissed_sos_alerts (
        alert_id TEXT PRIMARY KEY,
        dismissed_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS virtual_location_override (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        lat REAL NOT NULL,
        lng REAL NOT NULL,
        label TEXT NOT NULL,
        activated_at TEXT NOT NULL
      )
    ''');
  }

  Future<int> insertLocation(LocationPoint point) async {
    try {
      final db = await database;
      return await db.insert(
        'offline_locations',
        point.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (e) {
      debugPrint('Error storing offline location point: $e');
      return -1;
    }
  }

  Future<List<LocationPoint>> getPendingLocations({int limit = 50}) async {
    try {
      final db = await database;
      final maps = await db.query(
        'offline_locations',
        orderBy: 'recorded_at ASC',
        limit: limit,
      );
      return maps.map((m) => LocationPoint.fromMap(m)).toList();
    } catch (e) {
      debugPrint('Error reading offline locations: $e');
      return [];
    }
  }

  Future<int> deleteLocations(List<int> ids) async {
    if (ids.isEmpty) return 0;
    try {
      final db = await database;
      final placeholders = List.filled(ids.length, '?').join(',');
      return await db.delete(
        'offline_locations',
        where: 'id IN ($placeholders)',
        whereArgs: ids,
      );
    } catch (e) {
      debugPrint('Error deleting synced offline points: $e');
      return 0;
    }
  }

  Future<int> getPendingCount() async {
    try {
      final db = await database;
      final count = Sqflite.firstIntValue(
        await db.rawQuery('SELECT COUNT(*) FROM offline_locations'),
      );
      return count ?? 0;
    } catch (e) {
      return 0;
    }
  }

  Future<void> clearAll() async {
    final db = await database;
    await db.delete('offline_locations');
    await db.delete('dismissed_sos_alerts');
    await db.delete('virtual_location_override');
  }

  Future<void> saveVirtualLocationOverride({
    required double lat,
    required double lng,
    required String label,
  }) async {
    final db = await database;
    await db.insert(
      'virtual_location_override',
      {
        'id': 1,
        'lat': lat,
        'lng': lng,
        'label': label.trim(),
        'activated_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, dynamic>?> getVirtualLocationOverride() async {
    try {
      final db = await database;
      final rows = await db.query(
        'virtual_location_override',
        where: 'id = 1',
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return Map<String, dynamic>.from(rows.first);
    } catch (_) {
      return null;
    }
  }

  Future<void> clearVirtualLocationOverride() async {
    try {
      final db = await database;
      await db.delete('virtual_location_override');
    } catch (_) {}
  }

  Future<void> markSosAlertDismissed(String alertId) async {
    try {
      final db = await database;
      await db.insert(
        'dismissed_sos_alerts',
        {
          'alert_id': alertId,
          'dismissed_at': DateTime.now().toUtc().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (e) {
      debugPrint('Error marking SOS alert dismissed: $e');
    }
  }

  Future<bool> isSosAlertDismissed(String alertId) async {
    try {
      final db = await database;
      final rows = await db.query(
        'dismissed_sos_alerts',
        where: 'alert_id = ?',
        whereArgs: [alertId],
        limit: 1,
      );
      return rows.isNotEmpty;
    } catch (_) {
      return false;
    }
  }
}

