// 字幕歌词磁盘缓存的纯 Dart 编解码与 TTL 判定（不依赖 Flutter / IO，便于单测）。
import 'dart:convert';

import 'package:PiliPlus/models/common/lyrics/lyric_line.dart';

abstract final class SubtitleCacheCodec {
  static const int version = 1;
  static const Duration defaultTtl = Duration(days: 14);

  static String encode(List<LyricLine> lines, int fetchedAtMs) {
    return jsonEncode({
      'v': version,
      'fetchedAt': fetchedAtMs,
      'lines': [
        for (final line in lines)
          {
            'startMs': line.startMs,
            if (line.endMs != null) 'endMs': line.endMs,
            'text': line.text,
            if (line.spans.isNotEmpty)
              'spans': [
                for (final span in line.spans)
                  {
                    'text': span.text,
                    'startMs': span.startMs,
                    if (span.endMs != null) 'endMs': span.endMs,
                  },
              ],
          },
      ],
    });
  }

  static bool isFresh(
    String? raw,
    int nowMs, {
    Duration ttl = defaultTtl,
  }) {
    if (raw == null || raw.isEmpty) return false;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return false;
      if (decoded['v'] != version) return false;
      final fetched = decoded['fetchedAt'];
      if (fetched is! num) return false;
      final age = nowMs - fetched.toInt();
      // 设备时钟往前回拨 5 分钟以上视为异常缓存，向后回拨超 TTL 也视为过期
      if (age < -const Duration(minutes: 5).inMilliseconds) return false;
      return age <= ttl.inMilliseconds;
    } catch (_) {
      return false;
    }
  }

  static List<LyricLine>? decodeLines(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      if (decoded['v'] != version) return null;
      final rawLines = decoded['lines'];
      if (rawLines is! List || rawLines.isEmpty) return null;
      final result = <LyricLine>[];
      for (final item in rawLines) {
        if (item is! Map) return null;
        final start = item['startMs'];
        final text = item['text'];
        if (start is! num || text is! String || text.isEmpty) return null;
        final end = item['endMs'];
        final rawSpans = item['spans'];
        final spans = <LyricSpan>[];
        if (rawSpans is List) {
          for (final s in rawSpans) {
            if (s is! Map || s['text'] is! String || s['startMs'] is! num) {
              continue;
            }
            final sEnd = s['endMs'];
            spans.add(
              LyricSpan(
                text: s['text'] as String,
                startMs: (s['startMs'] as num).toInt(),
                endMs: sEnd is num ? sEnd.toInt() : null,
              ),
            );
          }
        }
        result.add(
          LyricLine(
            startMs: start.toInt(),
            text: text,
            endMs: end is num ? end.toInt() : null,
            spans: spans,
          ),
        );
      }
      return result.isEmpty ? null : result;
    } catch (_) {
      return null;
    }
  }
}
