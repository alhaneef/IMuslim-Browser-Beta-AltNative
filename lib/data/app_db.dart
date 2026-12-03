// Edition B app database — one SQLite store (sqflite) for every persistence
// artifact, including the engine VM's durable KV table.
// Bismillah Ar-Rahman Ar-Raheem.
//
// Storage law: everything durable lives here (settings, khatm, azm, todos,
// notes, bookmarks, history, iqamah, salah guard, downloads, adhkar counters,
// mosque profile, engine_kv). No mock data, no in-memory pretense.
import 'package:sqflite/sqflite.dart';

Future<Database>? _dbFuture;

/// Opens the single Edition B database (idempotent; schema owned by onCreate
/// plus defensive CREATE IF NOT EXISTS for databases created by earlier
/// versions of the schema).
Future<Database> openAppDatabase() {
  return _dbFuture ??= () async {
    final String dir = await getDatabasesPath();
    final Database db = await openDatabase(
      '$dir/imuslim_browser.db',
      version: 1,
      onCreate: (Database db, int version) => createAppTables(db),
      onConfigure: (Database db) async {
        await db.execute('PRAGMA journal_mode=WAL');
      },
    );
    await createAppTables(db);
    return db;
  }();
}

/// The dedicated table the engine VM's storage binding uses (lib/engine/
/// host_bindings.dart). One file, one store, honest provenance for every row.
const String engineKvTable = 'engine_kv';

/// Creates every Edition B app table.
Future<void> createAppTables(Database db) async {
  await db.execute('CREATE TABLE IF NOT EXISTS settings ('
      'key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)');
  await db.execute('CREATE TABLE IF NOT EXISTS engine_kv ('
      'key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)');
  await db.execute('CREATE TABLE IF NOT EXISTS khatm_progress ('
      'id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, '
      'kind TEXT NOT NULL, '
      'page INTEGER NOT NULL, '
      'juz INTEGER NOT NULL, '
      'ayah_chapter INTEGER NOT NULL, '
      'ayah_verse INTEGER NOT NULL, '
      'note TEXT NOT NULL DEFAULT \'\', '
      'completed_at INTEGER NOT NULL)');
  await db.execute('CREATE TABLE IF NOT EXISTS azm_state ('
      'id INTEGER PRIMARY KEY CHECK (id = 0), '
      'intent TEXT NOT NULL, '
      'started_at INTEGER NOT NULL, '
      'last_done_day TEXT NOT NULL, '
      'streak INTEGER NOT NULL, '
      'resolved INTEGER NOT NULL)');
  await db.execute('CREATE TABLE IF NOT EXISTS todos ('
      'id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, '
      'title TEXT NOT NULL, '
      'note TEXT NOT NULL DEFAULT \'\', '
      'done INTEGER NOT NULL DEFAULT 0, '
      'priority INTEGER NOT NULL DEFAULT 1, '
      'created_at INTEGER NOT NULL, '
      'done_at INTEGER)');
  await db.execute('CREATE TABLE IF NOT EXISTS notes ('
      'id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, '
      'title TEXT NOT NULL, '
      'body TEXT NOT NULL, '
      'updated_at INTEGER NOT NULL)');
  await db.execute('CREATE TABLE IF NOT EXISTS bookmarks ('
      'id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, '
      'kind TEXT NOT NULL, '
      'ref TEXT NOT NULL, '
      'label TEXT NOT NULL, '
      'detail TEXT NOT NULL DEFAULT \'\', '
      'created_at INTEGER NOT NULL)');
  await db.execute('CREATE TABLE IF NOT EXISTS history ('
      'id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, '
      'kind TEXT NOT NULL, '
      'ref TEXT NOT NULL, '
      'label TEXT NOT NULL, '
      'visited_at INTEGER NOT NULL)');
  await db.execute('CREATE TABLE IF NOT EXISTS iqamah ('
      'prayer TEXT PRIMARY KEY NOT NULL, '
      'minutes_after INTEGER NOT NULL)');
  await db.execute('CREATE TABLE IF NOT EXISTS salah_guard ('
      'prayer TEXT PRIMARY KEY NOT NULL, '
      'locked INTEGER NOT NULL DEFAULT 0)');
  await db.execute('CREATE TABLE IF NOT EXISTS downloads ('
      'id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, '
      'url TEXT NOT NULL, '
      'path TEXT NOT NULL, '
      'bytes INTEGER NOT NULL, '
      'mime TEXT NOT NULL DEFAULT \'\', '
      'status TEXT NOT NULL, '
      'started_at INTEGER NOT NULL, '
      'finished_at INTEGER)');
  await db.execute('CREATE TABLE IF NOT EXISTS adhkar_counters ('
      'set_id TEXT NOT NULL, '
      'item_id TEXT NOT NULL, '
      'count INTEGER NOT NULL, '
      'day TEXT NOT NULL, '
      'PRIMARY KEY (set_id, item_id, day))');
  await db.execute('CREATE TABLE IF NOT EXISTS mosque_profile ('
      'id INTEGER PRIMARY KEY CHECK (id = 0), '
      'name TEXT NOT NULL DEFAULT \'\', '
      'lat REAL NOT NULL DEFAULT 0, '
      'lon REAL NOT NULL DEFAULT 0, '
      'timezone_minutes INTEGER NOT NULL DEFAULT 0)');
}

// ---------------------------------------------------------------------------
// Typed helpers. All app writes/reads go through these (no raw SQL in screens).
// ---------------------------------------------------------------------------

Future<String?> getSetting(String key) async {
  final Database db = await openAppDatabase();
  final List<Map<String, Object?>> rows = await db.query('settings',
      where: 'key = ?', whereArgs: <String>[key], limit: 1);
  if (rows.isEmpty) {
    return null;
  }
  return rows.first['value'] as String?;
}

Future<void> setSetting(String key, String value) async {
  final Database db = await openAppDatabase();
  await db.insert(
    'settings',
    <String, Object?>{'key': key, 'value': value},
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<void> upsertIqamah(String prayer, int minutesAfter) async {
  final Database db = await openAppDatabase();
  await db.insert(
    'iqamah',
    <String, Object?>{'prayer': prayer, 'minutes_after': minutesAfter},
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<Map<String, int>> loadIqamahOffsets() async {
  final Database db = await openAppDatabase();
  final List<Map<String, Object?>> rows = await db.query('iqamah');
  final Map<String, int> out = <String, int>{};
  for (final Map<String, Object?> row in rows) {
    out[row['prayer'] as String] = row['minutes_after'] as int;
  }
  return out;
}

Future<void> setSalahGuardLocked(String prayer, bool locked) async {
  final Database db = await openAppDatabase();
  await db.insert(
    'salah_guard',
    <String, Object?>{'prayer': prayer, 'locked': locked ? 1 : 0},
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<Set<String>> loadSalahGuardLocked() async {
  final Database db = await openAppDatabase();
  final List<Map<String, Object?>> rows = await db.query(
    'salah_guard',
    where: 'locked = 1',
  );
  return rows.map((Map<String, Object?> row) => row['prayer'] as String).toSet();
}

Future<int> addKhatmProgress({
  required String kind,
  required int page,
  required int juz,
  required int ayahChapter,
  required int ayahVerse,
  String note = '',
}) async {
  final Database db = await openAppDatabase();
  return db.insert('khatm_progress', <String, Object?>{
    'kind': kind,
    'page': page,
    'juz': juz,
    'ayah_chapter': ayahChapter,
    'ayah_verse': ayahVerse,
    'note': note,
    'completed_at': DateTime.now().millisecondsSinceEpoch,
  });
}

Future<List<Map<String, Object?>>> loadKhatmProgress() async {
  final Database db = await openAppDatabase();
  return db.query('khatm_progress', orderBy: 'completed_at DESC');
}

Future<void> deleteKhatmRow(int id) async {
  final Database db = await openAppDatabase();
  await db.delete('khatm_progress', where: 'id = ?', whereArgs: <int>[id]);
}

Future<void> clearKhatmProgress() async {
  final Database db = await openAppDatabase();
  await db.delete('khatm_progress');
}

/// Azm Mode state: one row (id = 0). intent "none" means Azm not started.
Future<Map<String, Object?>> loadAzmState() async {
  final Database db = await openAppDatabase();
  final List<Map<String, Object?>> rows =
      await db.query('azm_state', where: 'id = 0', limit: 1);
  if (rows.isEmpty) {
    return <String, Object?>{
      'intent': 'none',
      'started_at': 0,
      'last_done_day': '',
      'streak': 0,
      'resolved': 0,
    };
  }
  return rows.first;
}

Future<void> saveAzmState({
  required String intent,
  required int startedAt,
  required String lastDoneDay,
  required int streak,
  required int resolved,
}) async {
  final Database db = await openAppDatabase();
  await db.insert(
    'azm_state',
    <String, Object?>{
      'id': 0,
      'intent': intent,
      'started_at': startedAt,
      'last_done_day': lastDoneDay,
      'streak': streak,
      'resolved': resolved,
    },
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<int> insertTodo({
  required String title,
  required String note,
  required int priority,
}) async {
  final Database db = await openAppDatabase();
  return db.insert('todos', <String, Object?>{
    'title': title,
    'note': note,
    'done': 0,
    'priority': priority,
    'created_at': DateTime.now().millisecondsSinceEpoch,
    'done_at': null,
  });
}

Future<List<Map<String, Object?>>> loadTodos({bool doneOnly = false}) async {
  final Database db = await openAppDatabase();
  return db.query(
    'todos',
    where: doneOnly ? 'done = 1' : null,
    orderBy: 'done ASC, priority DESC, created_at DESC',
  );
}

Future<void> setTodoDone(int id, bool done) async {
  final Database db = await openAppDatabase();
  await db.update(
    'todos',
    <String, Object?>{
      'done': done ? 1 : 0,
      'done_at': done ? DateTime.now().millisecondsSinceEpoch : null,
    },
    where: 'id = ?',
    whereArgs: <int>[id],
  );
}

Future<void> deleteTodo(int id) async {
  final Database db = await openAppDatabase();
  await db.delete('todos', where: 'id = ?', whereArgs: <int>[id]);
}

Future<int> insertNote({required String title, required String body}) async {
  final Database db = await openAppDatabase();
  return db.insert('notes', <String, Object?>{
    'title': title,
    'body': body,
    'updated_at': DateTime.now().millisecondsSinceEpoch,
  });
}

Future<List<Map<String, Object?>>> loadNotes() async {
  final Database db = await openAppDatabase();
  return db.query('notes', orderBy: 'updated_at DESC');
}

Future<void> updateNote(int id, {required String title, required String body}) async {
  final Database db = await openAppDatabase();
  await db.update(
    'notes',
    <String, Object?>{
      'title': title,
      'body': body,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    },
    where: 'id = ?',
    whereArgs: <int>[id],
  );
}

Future<void> deleteNote(int id) async {
  final Database db = await openAppDatabase();
  await db.delete('notes', where: 'id = ?', whereArgs: <int>[id]);
}

Future<void> addBookmark({
  required String kind,
  required String ref,
  required String label,
  String detail = '',
}) async {
  final Database db = await openAppDatabase();
  await db.insert('bookmarks', <String, Object?>{
    'kind': kind,
    'ref': ref,
    'label': label,
    'detail': detail,
    'created_at': DateTime.now().millisecondsSinceEpoch,
  });
}

Future<List<Map<String, Object?>>> loadBookmarks() async {
  final Database db = await openAppDatabase();
  return db.query('bookmarks', orderBy: 'created_at DESC');
}

Future<void> deleteBookmark(int id) async {
  final Database db = await openAppDatabase();
  await db.delete('bookmarks', where: 'id = ?', whereArgs: <int>[id]);
}

Future<void> addHistory({
  required String kind,
  required String ref,
  required String label,
}) async {
  final Database db = await openAppDatabase();
  await db.insert('history', <String, Object?>{
    'kind': kind,
    'ref': ref,
    'label': label,
    'visited_at': DateTime.now().millisecondsSinceEpoch,
  });
}

Future<List<Map<String, Object?>>> loadHistory({int limit = 200}) async {
  final Database db = await openAppDatabase();
  return db.query('history', orderBy: 'visited_at DESC', limit: limit);
}

Future<void> clearHistory() async {
  final Database db = await openAppDatabase();
  await db.delete('history');
}

Future<int> recordDownloadStart({
  required String url,
  required String path,
}) async {
  final Database db = await openAppDatabase();
  return db.insert('downloads', <String, Object?>{
    'url': url,
    'path': path,
    'bytes': 0,
    'mime': '',
    'status': 'running',
    'started_at': DateTime.now().millisecondsSinceEpoch,
    'finished_at': null,
  });
}

Future<void> recordDownloadFinish(
  int id, {
  required int bytes,
  required String mime,
  required String status,
}) async {
  final Database db = await openAppDatabase();
  await db.update(
    'downloads',
    <String, Object?>{
      'bytes': bytes,
      'mime': mime,
      'status': status,
      'finished_at': DateTime.now().millisecondsSinceEpoch,
    },
    where: 'id = ?',
    whereArgs: <int>[id],
  );
}

Future<List<Map<String, Object?>>> loadDownloads() async {
  final Database db = await openAppDatabase();
  return db.query('downloads', orderBy: 'started_at DESC');
}

Future<void> incrementAdhkarCounter(String setId, String itemId, int delta) async {
  final Database db = await openAppDatabase();
  final String day = DateTime.now().toIso8601String().substring(0, 10);
  final List<Map<String, Object?>> rows = await db.query(
    'adhkar_counters',
    where: 'set_id = ? AND item_id = ? AND day = ?',
    whereArgs: <String>[setId, itemId, day],
    limit: 1,
  );
  final int current = rows.isEmpty ? 0 : rows.first['count'] as int;
  final int next = (current + delta).clamp(0, 1 << 30);
  await db.insert(
    'adhkar_counters',
    <String, Object?>{'set_id': setId, 'item_id': itemId, 'count': next, 'day': day},
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<Map<String, int>> loadAdhkarCounters(String setId) async {
  final Database db = await openAppDatabase();
  final String day = DateTime.now().toIso8601String().substring(0, 10);
  final List<Map<String, Object?>> rows = await db.query(
    'adhkar_counters',
    where: 'set_id = ? AND day = ?',
    whereArgs: <String>[setId, day],
  );
  return <String, int>{
    for (final Map<String, Object?> row in rows)
      row['item_id'] as String: row['count'] as int,
  };
}

Future<void> saveMosqueProfile({
  required String name,
  required double lat,
  required double lon,
  required int timezoneMinutes,
}) async {
  final Database db = await openAppDatabase();
  await db.insert(
    'mosque_profile',
    <String, Object?>{
      'id': 0,
      'name': name,
      'lat': lat,
      'lon': lon,
      'timezone_minutes': timezoneMinutes,
    },
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<Map<String, Object?>?> loadMosqueProfile() async {
  final Database db = await openAppDatabase();
  final List<Map<String, Object?>> rows =
      await db.query('mosque_profile', where: 'id = 0', limit: 1);
  return rows.isEmpty ? null : rows.first;
}
