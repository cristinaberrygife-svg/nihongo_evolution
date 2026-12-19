import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

/// 全局数据库实例的 Riverpod Provider
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  return AppDatabase.instance;
});

/// 双 SQLite 数据库管理器
/// 1. nihongo_content.db: 词库与学习内容库（未来可随版本整体覆盖更新）
/// 2. nihongo_user_progress.db: 用户记忆曲线与打卡记录（永久保留，绝不覆盖）
class AppDatabase {
  AppDatabase._internal();
  static final AppDatabase instance = AppDatabase._internal();

  static const String _contentDbName = 'nihongo_content.db';
  static const String _userDbName = 'nihongo_user_progress.db';

  Database? _contentDb;
  Database? _userDb;

  /// 获取内容数据库
  Future<Database> get contentDb async {
    if (_contentDb != null) return _contentDb!;
    _contentDb = await _initContentDb();
    return _contentDb!;
  }

  /// 获取用户进度数据库
  Future<Database> get userDb async {
    if (_userDb != null) return _userDb!;
    _userDb = await _initUserDb();
    return _userDb!;
  }

  /// 一次性初始化两个数据库（在 App 启动时调用）
  Future<void> init() async {
    await Future.wait([contentDb, userDb]);
  }

  Future<Database> _initContentDb() async {
    final dir = await getApplicationDocumentsDirectory();
    final dbPath = p.join(dir.path, _contentDbName);

    return openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE vocab (
            id INTEGER PRIMARY KEY,
            word TEXT NOT NULL,
            reading TEXT NOT NULL,
            meaning TEXT NOT NULL,
            jlpt_level TEXT NOT NULL,
            example_jp TEXT,
            example_cn TEXT
          )
        ''');

        // 写入 3 条测试种子词条，方便后续验证读取与复习流程
        await _seedSampleVocab(db);
      },
    );
  }

  Future<Database> _initUserDb() async {
    final dir = await getApplicationDocumentsDirectory();
    final dbPath = p.join(dir.path, _userDbName);

    return openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, version) async {
        // 单词记忆曲线表（支持 SRS 间隔重复算法）
        await db.execute('''
          CREATE TABLE vocab_progress (
            vocab_id INTEGER PRIMARY KEY,
            status INTEGER NOT NULL DEFAULT 0,
            interval_days REAL NOT NULL DEFAULT 0,
            ease_factor REAL NOT NULL DEFAULT 2.5,
            repetitions INTEGER NOT NULL DEFAULT 0,
            next_review_at INTEGER,
            updated_at INTEGER NOT NULL
          )
        ''');

        // 每日学习打卡记录表
        await db.execute('''
          CREATE TABLE study_logs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            study_date TEXT NOT NULL UNIQUE,
            new_words_count INTEGER NOT NULL DEFAULT 0,
            review_count INTEGER NOT NULL DEFAULT 0
          )
        ''');
      },
    );
  }

  Future<void> _seedSampleVocab(Database db) async {
    final samples = [
      {
        'id': 1,
        'word': '食べる',
        'reading': 'たべる',
        'meaning': '吃',
        'jlpt_level': 'N5',
        'example_jp': '朝ごはんを食べる。',
        'example_cn': '吃早饭。',
      },
      {
        'id': 2,
        'word': '進化',
        'reading': 'しんか',
        'meaning': '进化',
        'jlpt_level': 'N2',
        'example_jp': '毎日少しずつ進化する。',
        'example_cn': '每天进步一点点。',
      },
      {
        'id': 3,
        'word': '習慣',
        'reading': 'しゅうかん',
        'meaning': '习惯',
        'jlpt_level': 'N4',
        'example_jp': '日本語を勉強する習慣をつける。',
        'example_cn': '养成学习日语的习惯。',
      },
    ];

    final batch = db.batch();
    for (final item in samples) {
      batch.insert(
        'vocab',
        item,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  /// 关闭数据库连接
  Future<void> close() async {
    await _contentDb?.close();
    await _userDb?.close();
    _contentDb = null;
    _userDb = null;
  }
}