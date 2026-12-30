// 本地 LRC 文件与按分 P 歌词偏好的持久化。
// 文件存放在应用支持目录 lyrics/<cid>.lrc；偏好放 localCache（不随设置导出/重置清空）。
import 'dart:io';

import 'package:PiliPlus/models/common/lyrics/lyric_source.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:path/path.dart' as path;

abstract final class LrcStorage {
  static const String _metaPrefix = 'lyricsMeta_';

  static String _metaKey(int cid) => '$_metaPrefix$cid';
  static String _dirPath() => path.join(appSupportDirPath, 'lyrics');
  static String _filePath(int cid) => path.join(_dirPath(), '$cid.lrc');

  static File fileForCid(int cid) => File(_filePath(cid));

  static bool hasLrc(int cid) => cid > 0 && fileForCid(cid).existsSync();

  static Future<List<int>?> readLrc(int cid) async {
    try {
      final file = fileForCid(cid);
      if (!file.existsSync()) return null;
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  /// 先写临时文件再改名，避免中断留下半截 LRC。
  static Future<bool> saveLrc(int cid, List<int> bytes) async {
    if (cid <= 0) return false;
    File? tmp;
    try {
      final dir = Directory(_dirPath());
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
      final target = File(_filePath(cid));
      tmp = File(
        path.join(
          _dirPath(),
          '.$cid-${DateTime.now().microsecondsSinceEpoch}.tmp',
        ),
      );
      await tmp.writeAsBytes(bytes, flush: true);
      if (target.existsSync()) {
        await target.delete();
      }
      await tmp.rename(target.path);
      return true;
    } catch (_) {
      try {
        if (tmp != null && tmp.existsSync()) {
          await tmp.delete();
        }
      } catch (_) {}
      return false;
    }
  }

  static Future<void> deleteLrc(int cid) async {
    try {
      final file = fileForCid(cid);
      if (file.existsSync()) {
        await file.delete();
      }
    } catch (_) {}
  }

  static LyricsPreferences? readPreferences(int cid) {
    try {
      final raw = GStorage.localCache.get(_metaKey(cid));
      if (raw is String) return LyricsPreferences.tryDecode(raw);
    } catch (_) {}
    return null;
  }

  static Future<void> savePreferences(int cid, LyricsPreferences prefs) async {
    if (cid <= 0) return;
    try {
      await GStorage.localCache.put(
        _metaKey(cid),
        LyricsPreferences.encode(prefs),
      );
    } catch (_) {}
  }

  // 字幕轨等非 LRC 来源的独立偏移：按 cid + sourceKey 存于 localCache，不覆盖 LRC 偏移。
  static int readTrackOffset(int cid, String sourceKey) {
    if (cid <= 0 || sourceKey.isEmpty) return 0;
    try {
      final raw = GStorage.localCache.get(
        'lyricsOffset_${cid}_$sourceKey',
      );
      if (raw is num) return raw.toInt();
    } catch (_) {}
    return 0;
  }

  static Future<void> saveTrackOffset(
    int cid,
    String sourceKey,
    int offsetMs,
  ) async {
    if (cid <= 0 || sourceKey.isEmpty) return;
    try {
      await GStorage.localCache.put(
        'lyricsOffset_${cid}_$sourceKey',
        offsetMs,
      );
    } catch (_) {}
  }
}
