// 字幕歌词磁盘缓存存储：按 cid + lan 存到应用支持目录 lyrics/subtitle_cache/，
// 内存 LRU（16 条）+ 临时文件原子写入 + 14 天 TTL，避免重复拉字幕正文。
import 'dart:collection';
import 'dart:io';

import 'package:PiliPlus/models/common/lyrics/lyric_line.dart';
import 'package:PiliPlus/utils/lyrics/subtitle_cache_codec.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:path/path.dart' as path;

abstract final class SubtitleCacheStore {
  static const int _memoryLimit = 16;
  static const int _fileLimit = 100;

  static final LinkedHashMap<String, List<LyricLine>> _memory =
      LinkedHashMap<String, List<LyricLine>>();
  static int _writeCounter = 0;

  static String _cacheDir() =>
      path.join(appSupportDirPath, 'lyrics', 'subtitle_cache');

  static String _key(int cid, String lan) => '$cid|$lan';

  // 纯稳定哈希，避免 lan 里的特殊字符污染文件名或出现简单替换碰撞。
  static String _hash(String value) {
    var h = 0x811c9dc5;
    for (final b in value.codeUnits) {
      h ^= b & 0xff;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }

  static File _fileFor(int cid, String lan) {
    final safeLan = lan.replaceAll(RegExp('[^A-Za-z0-9._-]'), '_');
    return File(
      path.join(_cacheDir(), '${cid}_${safeLan}_${_hash('$cid|$lan')}.json'),
    );
  }

  static List<LyricLine>? _memoryGet(String key) {
    final value = _memory[key];
    if (value == null) return null;
    // 命中移到末尾（LRU）
    _memory.remove(key);
    _memory[key] = value;
    return value;
  }

  static void _memoryPut(String key, List<LyricLine> lines) {
    _memory.remove(key);
    _memory[key] = lines;
    while (_memory.length > _memoryLimit) {
      _memory.remove(_memory.keys.first);
    }
  }

  static Future<List<LyricLine>?> read(int cid, String lan) async {
    if (cid <= 0 || lan.isEmpty) return null;
    final key = _key(cid, lan);
    final hot = _memoryGet(key);
    if (hot != null) return hot;
    try {
      final file = _fileFor(cid, lan);
      if (!file.existsSync()) return null;
      final raw = await file.readAsString();
      if (!SubtitleCacheCodec.isFresh(
        raw,
        DateTime.now().millisecondsSinceEpoch,
      )) {
        return null;
      }
      final lines = SubtitleCacheCodec.decodeLines(raw);
      if (lines != null && lines.isNotEmpty) {
        _memoryPut(key, lines);
      }
      return lines;
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(int cid, String lan, List<LyricLine> lines) async {
    if (cid <= 0 || lan.isEmpty || lines.isEmpty) return;
    _memoryPut(_key(cid, lan), lines);
    File? tmp;
    try {
      final dir = Directory(_cacheDir());
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
      final target = _fileFor(cid, lan);
      tmp = File(
        path.join(
          dir.path,
          '.cache_${DateTime.now().microsecondsSinceEpoch}.tmp',
        ),
      );
      final payload = SubtitleCacheCodec.encode(
        lines,
        DateTime.now().millisecondsSinceEpoch,
      );
      await tmp.writeAsString(payload, flush: true);
      if (target.existsSync()) {
        await target.delete();
      }
      await tmp.rename(target.path);
      _writeCounter++;
      if (_writeCounter % 16 == 0) {
        _pruneOldFiles();
      }
    } catch (_) {
      try {
        if (tmp != null && tmp.existsSync()) await tmp.delete();
      } catch (_) {}
    }
  }

  static void _pruneOldFiles() {
    try {
      final dir = Directory(_cacheDir());
      if (!dir.existsSync()) return;
      final files = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList();
      if (files.length <= _fileLimit) return;
      files.sort((a, b) {
        final ma = a.statSync().modified;
        final mb = b.statSync().modified;
        return ma.compareTo(mb);
      });
      final removeCount = files.length - _fileLimit;
      for (var i = 0; i < removeCount; i++) {
        try {
          files[i].deleteSync();
        } catch (_) {}
      }
    } catch (_) {}
  }
}
