// 在线歌词解析、YRC 转增强 LRC、翻译/罗马音时间轴合并与缓存编解码（纯 Dart，便于单测）。
// 解析规则参考 BiliPai LyricsNetworkProviders.kt 与 LyricsParser.kt。
import 'dart:convert';
import 'dart:math' as math;

import 'package:PiliPlus/models/common/lyrics/lyric_line.dart';
import 'package:PiliPlus/models/common/lyrics/online_lyric_models.dart';
import 'package:PiliPlus/utils/lyrics/lyric_parser.dart';

abstract final class OnlineLyricParser {
  static final RegExp _yrcLinePattern = RegExp(r'^\[(\d+),(\d+)\](.*)$');
  static final RegExp _yrcWordPattern = RegExp(r'\((\d+),(\d+),\d+\)([^()]*)');
  static final RegExp _kanaRegExp = RegExp(r'[぀-ヿ]');
  static final RegExp _punctNoiseRegExp = RegExp(
    r'''[\s，。？！、,.?!"'“”‘’·…—～~（）()\[\]【】<>《》\-]''',
  );

  /// 从视频标题生成默认搜索词：去掉开头/结尾的宣传方括号标签，保留核心曲名文本。
  static String defaultKeyword(String rawTitle) {
    var t = rawTitle.replaceAll('\n', ' ').trim();
    t = t.replaceAll(RegExp(r'^(?:【[^】]*】|\[[^\]]*\])+\s*'), '').trim();
    // 去掉结尾方括号宣传标签（如 [4K]【无损音质】）
    t = t.replaceAll(RegExp(r'\s*(?:【[^】]*】|\[[^\]]*\])+\s*$'), '').trim();
    // 常见 "xxx - 纯音乐" / "xxx（Cover）" 不在默认词里硬删，留给用户自己调整
    return t.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }

  static String decodeHtmlEntities(String value) => value
      .replaceAll('&#58;', ':')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll('&amp;', '&');

  /// 网易 YRC（`[start,dur](start,dur,type)字...`）转增强 LRC（`[mm:ss.xxx]<...>字...`）。
  static String convertYrcToLrc(String content) {
    if (!_yrcWordPattern.hasMatch(content)) return content;
    final out = <String>[];
    for (final rawLine in content.split(RegExp(r'\r\n|\r|\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final lineMatch = _yrcLinePattern.firstMatch(line);
      if (lineMatch == null) {
        out.add(line);
        continue;
      }
      final body = lineMatch.group(3) ?? '';
      final words = _yrcWordPattern.allMatches(body).toList(growable: false);
      if (words.isEmpty) continue;
      final buf = StringBuffer()
        ..write(_formatBracketMs(int.parse(lineMatch.group(1)!)));
      for (var i = 0; i < words.length; i++) {
        final w = words[i];
        final start = int.parse(w.group(1)!);
        final dur = int.parse(w.group(2)!);
        buf
          ..write(_formatAngleMs(start))
          ..write(w.group(3) ?? '');
        // 行尾结束标签用最后词的结束时间
        if (i == words.length - 1) {
          buf.write(_formatAngleMs(start + dur));
        }
      }
      out.add(buf.toString());
    }
    return out.join('\n');
  }

  static String _formatBracketMs(int ms) {
    final m = ms ~/ 60000;
    final s = (ms ~/ 1000) % 60;
    final milli = ms % 1000;
    return '[${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}.${milli.toString().padLeft(3, '0')}]';
  }

  static String _formatAngleMs(int ms) {
    return '<${_formatBracketMs(ms).substring(1, _formatBracketMs(ms).length - 1)}>';
  }

  // ---------------- 三家提供方 JSON 解析 ----------------

  static List<OnlineLyricCandidate> parseNeteaseCandidates(String body) {
    final root = _asMap(jsonDecode(body));
    final result = root == null ? null : _asMap(root['result']);
    final songs = result == null ? null : _asList(result['songs']);
    if (songs == null) return const [];
    final out = <OnlineLyricCandidate>[];
    for (final item in songs) {
      final song = _asMap(item);
      if (song == null || song['id'] == null || song['name'] == null) continue;
      final artists = _asList(song['artists']) ?? const [];
      final names = <String>[];
      for (final a in artists) {
        final m = _asMap(a);
        final n = m?['name']?.toString().trim();
        if (n != null && n.isNotEmpty) names.add(n);
      }
      final dur = song['duration'];
      out.add(
        OnlineLyricCandidate(
          provider: OnlineLyricProviderKind.netease,
          remoteId: song['id'].toString(),
          title: song['name'].toString(),
          artist: names.join('/'),
          durationMs: dur is num ? dur.toInt() : 0,
        ),
      );
    }
    return out;
  }

  static OnlineLyricRaw parseNeteaseRaw(String body) {
    final root = _asMap(jsonDecode(body));
    if (root == null) return const OnlineLyricRaw(primary: '');
    final yrc = _nestedLyric(root, 'yrc');
    final primary = yrc != null && yrc.trim().isNotEmpty
        ? convertYrcToLrc(yrc)
        : (_nestedLyric(root, 'lrc') ?? '');
    final transRaw =
        _nestedLyric(root, 'ytlrc') ?? _nestedLyric(root, 'tlyric');
    final romaRaw =
        _nestedLyric(root, 'yromalrc') ?? _nestedLyric(root, 'romalrc');
    return OnlineLyricRaw(
      primary: primary,
      translation: transRaw != null ? convertYrcToLrc(transRaw) : null,
      romanization: romaRaw != null ? convertYrcToLrc(romaRaw) : null,
    );
  }

  static List<OnlineLyricCandidate> parseQqCandidates(String body) {
    final root = _asMap(jsonDecode(body));
    final data = root == null ? null : _asMap(root['data']);
    final songNode = data == null ? null : _asMap(data['song']);
    if (songNode == null) return const [];
    final list =
        _asList(songNode['list']) ?? _asList(songNode['itemlist']) ?? const [];
    final out = <OnlineLyricCandidate>[];
    for (final item in list) {
      final song = _asMap(item);
      if (song == null) continue;
      final id = song['songmid'] ?? song['mid'];
      final name = song['songname'] ?? song['name'];
      if (id == null || name == null) continue;
      final singer = song['singer'];
      var artist = '';
      if (singer is List && singer.isNotEmpty) {
        final names = <String>[];
        for (final s in singer) {
          final m = _asMap(s);
          final n = m?['name']?.toString().trim();
          if (n != null && n.isNotEmpty) names.add(n);
        }
        artist = names.join('/');
      } else if (singer != null) {
        artist = singer.toString();
      }
      final interval = song['interval'];
      out.add(
        OnlineLyricCandidate(
          provider: OnlineLyricProviderKind.qq,
          remoteId: id.toString(),
          title: name.toString(),
          artist: artist,
          durationMs: interval is num ? (interval * 1000).round() : 0,
        ),
      );
    }
    return out;
  }

  static OnlineLyricRaw parseQqRaw(String body) {
    final root = _asMap(jsonDecode(body));
    if (root == null) return const OnlineLyricRaw(primary: '');
    return OnlineLyricRaw(
      primary: decodeHtmlEntities(root['lyric']?.toString() ?? ''),
      translation: root['trans'] != null
          ? decodeHtmlEntities(root['trans'].toString())
          : null,
    );
  }

  static List<OnlineLyricCandidate> parseKugouCandidates(String body) {
    final root = _asMap(jsonDecode(body));
    if (root == null || root['status'] != 1) return const [];
    final data = _asMap(root['data']);
    if (data == null) return const [];
    final list = _asList(data['info']) ?? _asList(data['lists']) ?? const [];
    final out = <OnlineLyricCandidate>[];
    for (final item in list) {
      final song = _asMap(item);
      if (song == null) continue;
      final id = song['hash'] ?? song['FileHash'];
      final title =
          song['songname'] ??
          song['SongName'] ??
          song['filename'] ??
          song['FileName'];
      if (id == null || title == null) continue;
      final artist = song['singername'] ?? song['SingerName'] ?? '';
      final duration = song['duration'] ?? song['Duration'];
      out.add(
        OnlineLyricCandidate(
          provider: OnlineLyricProviderKind.kugou,
          remoteId: id.toString(),
          title: title.toString(),
          artist: artist.toString(),
          durationMs: duration is num ? (duration * 1000).round() : 0,
        ),
      );
    }
    return out;
  }

  /// 酷狗第二步歌词搜索返回 candidates 的第一个 (id, accesskey)。
  static ({String id, String accessKey})? parseKugouDownloadTarget(
    String body,
  ) {
    final root = _asMap(jsonDecode(body));
    final list = root == null ? null : _asList(root['candidates']);
    if (list == null || list.isEmpty) return null;
    final first = _asMap(list.first);
    if (first == null || first['id'] == null || first['accesskey'] == null) {
      return null;
    }
    return (
      id: first['id'].toString(),
      accessKey: first['accesskey'].toString(),
    );
  }

  static OnlineLyricRaw parseKugouDownloadedRaw(String body) {
    final root = _asMap(jsonDecode(body));
    final encoded = root?['content']?.toString() ?? '';
    if (encoded.isEmpty) return const OnlineLyricRaw(primary: '');
    try {
      final decoded = utf8.decode(
        base64.decode(encoded),
        allowMalformed: false,
      );
      return OnlineLyricRaw(primary: decoded);
    } catch (_) {
      return const OnlineLyricRaw(primary: '');
    }
  }

  static String? _nestedLyric(Map<String, dynamic> root, String key) {
    final node = _asMap(root[key]);
    return node?['lyric']?.toString();
  }

  // ---------------- 合并翻译 / 罗马音 ----------------

  /// 把主 LRC（可含增强词级标签）与翻译、罗马音按时间戳合并成统一歌词行。
  /// 翻译优先精确匹配时间戳，否则在 ±300ms 内取最近且未被占用的行；
  /// 罗马音仅在主句含假名且内容不是主句的简单重复时附上。
  static List<LyricLine> parseOnlineDocument({
    required String primary,
    String? translation,
    String? romanization,
  }) {
    final primaryLines = LyricParser.parseLrc(primary);
    if (primaryLines.isEmpty) return const [];
    final transLines = translation == null || translation.isEmpty
        ? const <LyricLine>[]
        : LyricParser.parseLrc(translation);
    final romaLines = romanization == null || romanization.isEmpty
        ? const <LyricLine>[]
        : LyricParser.parseLrc(romanization);

    final usedTrans = <int>{};
    final usedRoma = <int>{};
    final result = <LyricLine>[];
    for (final line in primaryLines) {
      String? transText;
      String? romaText;
      if (transLines.isNotEmpty) {
        final idx = _matchAuxIndex(transLines, line.startMs, usedTrans);
        if (idx >= 0) {
          usedTrans.add(idx);
          final candidate = transLines[idx].text.trim();
          if (_isUsefulSecondary(line.text, candidate)) transText = candidate;
        }
      }
      if (romaLines.isNotEmpty && _kanaRegExp.hasMatch(line.text)) {
        final idx = _matchAuxIndex(romaLines, line.startMs, usedRoma);
        if (idx >= 0) {
          usedRoma.add(idx);
          final candidate = romaLines[idx].text.trim();
          if (_isUsefulSecondary(line.text, candidate)) romaText = candidate;
        }
      }
      result.add(
        LyricLine(
          startMs: line.startMs,
          text: line.text,
          endMs: line.endMs,
          spans: line.spans,
          translation: transText,
          romanization: romaText,
        ),
      );
    }
    return result;
  }

  static int _matchAuxIndex(
    List<LyricLine> aux,
    int targetMs,
    Set<int> used,
  ) {
    // 先精确匹配未使用的同时间戳（双语/多行同时间会依次配对）
    for (var i = 0; i < aux.length; i++) {
      if (!used.contains(i) && aux[i].startMs == targetMs) return i;
    }
    // 再退到 ±300ms 内最接近的未使用行（部分接口翻译行时间相差几十毫秒）
    var best = -1;
    var bestDelta = 301;
    for (var i = 0; i < aux.length; i++) {
      if (used.contains(i)) continue;
      final delta = (aux[i].startMs - targetMs).abs();
      if (delta < bestDelta) {
        bestDelta = delta;
        best = i;
      }
    }
    return best;
  }

  static bool _isUsefulSecondary(String primary, String candidate) {
    if (candidate.isEmpty ||
        candidate.contains('♪') ||
        candidate.contains('♫')) {
      return false;
    }
    final clean = candidate.replaceAll(_punctNoiseRegExp, '');
    final mainClean = primary.replaceAll(_punctNoiseRegExp, '');
    return clean.isNotEmpty && clean != mainClean;
  }

  // ---------------- 候选搜索相关性排序 ----------------

  /// 手动搜索结果排序分（不隐藏候选，只把更贴切的排在前面）。
  static double relevanceScore(OnlineLyricCandidate candidate, String keyword) {
    final kw = normalizeMatchText(keyword);
    if (kw.isEmpty) return 0;
    final title = normalizeMatchText(candidate.title);
    final artist = normalizeMatchText(candidate.artist);
    final joined = '$artist$title';
    var score = 0.0;
    if (title == kw) {
      score += 100;
    } else if (title.contains(kw)) {
      score += 70;
    }
    if (artist.isNotEmpty && kw.contains(artist)) {
      score += 20;
    }
    if (joined.isNotEmpty && kw.contains(joined)) score += 20;
    // 关键词中的词块命中加成
    final tokens = keyword
        .split(RegExp(r'\s+'))
        .map(normalizeMatchText)
        .where((t) => t.isNotEmpty);
    for (final token in tokens) {
      if (title.contains(token)) score += 12;
      if (artist.contains(token)) score += 6;
    }
    return score;
  }

  static String normalizeMatchText(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9一-鿿]'), '');

  static String formatDurationLabel(int durationMs) {
    if (durationMs <= 0) return '时长未知';
    final totalSec = durationMs ~/ 1000;
    final m = totalSec ~/ 60;
    final s = (totalSec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  // ---------------- 持久化编解码（按分 P / 按候选缓存共用） ----------------

  static String encodeDocument(
    OnlineLyricCandidate candidate,
    List<LyricLine> lines,
    int fetchedAtMs,
  ) {
    return jsonEncode({
      'v': 1,
      'fetchedAt': fetchedAtMs,
      'candidate': candidate.toJson(),
      'lines': [
        for (final l in lines)
          {
            's': l.startMs,
            if (l.endMs != null) 'e': l.endMs,
            't': l.text,
            if (l.spans.isNotEmpty)
              'p': [
                for (final sp in l.spans)
                  {
                    't': sp.text,
                    's': sp.startMs,
                    if (sp.endMs != null) 'e': sp.endMs,
                  },
              ],
            if (l.translation != null) 'tr': l.translation,
            if (l.romanization != null) 'rm': l.romanization,
          },
      ],
    });
  }

  /// 解析保存的在线歌词文档；[maxAgeMs] 非空时同时校验 TTL。
  static SavedOnlineLyric? decodeDocument(
    String? raw, {
    int? nowMs,
    int? maxAgeMs,
  }) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final root = _asMap(jsonDecode(raw));
      if (root == null || root['v'] != 1) return null;
      if (nowMs != null && maxAgeMs != null) {
        final fetched = root['fetchedAt'];
        if (fetched is! num) return null;
        final age = nowMs - fetched.toInt();
        if (age < -const Duration(minutes: 5).inMilliseconds ||
            age > maxAgeMs) {
          return null;
        }
      }
      final candidateMap = _asMap(root['candidate']);
      final rawLines = _asList(root['lines']);
      if (candidateMap == null || rawLines == null || rawLines.isEmpty) {
        return null;
      }
      final candidate = OnlineLyricCandidate.fromJson(candidateMap);
      if (candidate.remoteId.isEmpty) return null;
      final lines = <LyricLine>[];
      for (final item in rawLines) {
        final m = _asMap(item);
        if (m == null || m['s'] is! num || m['t'] is! String) return null;
        final rawSpans = _asList(m['p']) ?? const [];
        final spans = <LyricSpan>[];
        for (final sp in rawSpans) {
          final sm = _asMap(sp);
          if (sm == null || sm['s'] is! num || sm['t'] is! String) continue;
          spans.add(
            LyricSpan(
              text: sm['t'] as String,
              startMs: (sm['s'] as num).toInt(),
              endMs: sm['e'] is num ? (sm['e'] as num).toInt() : null,
            ),
          );
        }
        lines.add(
          LyricLine(
            startMs: (m['s'] as num).toInt(),
            text: m['t'] as String,
            endMs: m['e'] is num ? (m['e'] as num).toInt() : null,
            spans: spans,
            translation: m['tr'] is String ? m['tr'] as String : null,
            romanization: m['rm'] is String ? m['rm'] as String : null,
          ),
        );
      }
      if (lines.isEmpty) return null;
      return SavedOnlineLyric(candidate: candidate, lines: lines);
    } catch (_) {
      return null;
    }
  }

  static int? candidateAgeMs(String? raw, int nowMs) {
    if (raw == null) return null;
    try {
      final fetched = _asMap(jsonDecode(raw))?['fetchedAt'];
      return fetched is num ? math.max(0, nowMs - fetched.toInt()) : null;
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic>? _asMap(dynamic v) {
    if (v is Map<String, dynamic>) return v;
    if (v is Map) return Map<String, dynamic>.from(v);
    return null;
  }

  static List<dynamic>? _asList(dynamic v) => v is List ? v : null;
}
