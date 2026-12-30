// 在线歌词本地存储：
// 1) 按分 P 持久化用户选中的在线歌词（lyrics/<cid>_online.json），重启后仍可直接切回；
// 2) 按候选身份缓存歌词正文（lyrics/online_cache/<hash>.json，30 天 TTL），换视频搜到同一首歌不重复拉取。
import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/models/common/lyrics/lyric_line.dart';
import 'package:PiliPlus/models/common/lyrics/online_lyric_models.dart';
import 'package:PiliPlus/utils/lyrics/online_lyric_parser.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:path/path.dart' as path;

abstract final class OnlineLyricStore {
  static const Duration candidateCacheTtl = Duration(days: 30);
  static const String _metaKeyPrefix = 'lyricsOnlineMeta_';

  static String _dirPath() => path.join(appSupportDirPath, 'lyrics');

  static String _candidateDir() => path.join(_dirPath(), 'online_cache');

  static File _fileForCid(int cid) =>
      File(path.join(_dirPath(), '${cid}_online.json'));

  static String _hash(String value) {
    var h = 0x811c9dc5;
    for (final b in value.codeUnits) {
      h ^= b & 0xff;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }

  static File _fileForCandidate(String identityKey) =>
      File(path.join(_candidateDir(), '${_hash(identityKey)}.json'));

  static bool hasForCid(int cid) => cid > 0 && _fileForCid(cid).existsSync();

  /// 从 localCache 同步读取展示标签（在线来源名 + 曲名），无需读整个歌词文件。
  static String readLabelForCid(int cid) {
    if (cid <= 0) return '';
    try {
      final raw = GStorage.localCache.get('$_metaKeyPrefix$cid');
      if (raw is String && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final c = OnlineLyricCandidate.fromJson(
            Map<String, dynamic>.from(decoded),
          );
          return '${c.provider.label} · ${c.title}';
        }
      }
    } catch (_) {}
    return '';
  }

  static Future<SavedOnlineLyric?> readForCid(int cid) async {
    if (cid <= 0) return null;
    try {
      final file = _fileForCid(cid);
      if (!file.existsSync()) return null;
      final raw = await file.readAsString();
      return OnlineLyricParser.decodeDocument(raw);
    } catch (_) {
      return null;
    }
  }

  static Future<bool> saveForCid(
    int cid,
    OnlineLyricCandidate candidate,
    List<LyricLine> lines,
  ) async {
    if (cid <= 0 || lines.isEmpty) return false;
    final ok = await _writeAtomic(
      _fileForCid(cid),
      OnlineLyricParser.encodeDocument(
        candidate,
        lines,
        DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (ok) {
      try {
        await GStorage.localCache.put(
          '$_metaKeyPrefix$cid',
          jsonEncode(candidate.toJson()),
        );
      } catch (_) {}
      unawaited(saveForCandidate(candidate, lines));
    }
    return ok;
  }

  static Future<void> saveForCandidate(
    OnlineLyricCandidate candidate,
    List<LyricLine> lines,
  ) async {
    if (lines.isEmpty) return;
    try {
      await _writeAtomic(
        _fileForCandidate(candidate.identityKey),
        OnlineLyricParser.encodeDocument(
          candidate,
          lines,
          DateTime.now().millisecondsSinceEpoch,
        ),
      );
    } catch (_) {}
  }

  static Future<List<LyricLine>?> readForCandidate(
    OnlineLyricCandidate candidate,
  ) async {
    try {
      final file = _fileForCandidate(candidate.identityKey);
      if (!file.existsSync()) return null;
      final raw = await file.readAsString();
      final decoded = OnlineLyricParser.decodeDocument(
        raw,
        nowMs: DateTime.now().millisecondsSinceEpoch,
        maxAgeMs: candidateCacheTtl.inMilliseconds,
      );
      return decoded?.lines;
    } catch (_) {
      return null;
    }
  }

  static Future<void> deleteForCid(int cid) async {
    if (cid <= 0) return;
    try {
      final file = _fileForCid(cid);
      if (file.existsSync()) await file.delete();
    } catch (_) {}
    try {
      await GStorage.localCache.delete('$_metaKeyPrefix$cid');
    } catch (_) {}
  }

  static Future<bool> _writeAtomic(File target, String content) async {
    File? tmp;
    try {
      final parent = target.parent;
      if (!parent.existsSync()) {
        await parent.create(recursive: true);
      }
      tmp = File(
        '${target.path}.tmp.${DateTime.now().microsecondsSinceEpoch}',
      );
      await tmp.writeAsString(content, flush: true);
      if (target.existsSync()) {
        await target.delete();
      }
      await tmp.rename(target.path);
      return true;
    } catch (_) {
      try {
        if (tmp != null && tmp.existsSync()) await tmp.delete();
      } catch (_) {}
      return false;
    }
  }
}
