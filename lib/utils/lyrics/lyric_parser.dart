// 歌词解析与时间轴匹配（纯 Dart，不依赖 Flutter），供本地 LRC 与视频字幕共用。
import 'dart:convert';
import 'dart:math' as math;

import 'package:PiliPlus/models/common/lyrics/lyric_line.dart';

abstract final class LyricParser {
  static const int minOffsetMs = -10000;
  static const int maxOffsetMs = 10000;

  static int clampOffsetMs(int ms) => ms.clamp(minOffsetMs, maxOffsetMs);

  /// 按 UTF-8（兼容 UTF-8 BOM）解码本地 LRC 字节；非 UTF-8 返回 null。
  static String? decodeLrcUtf8(List<int> bytes) {
    var raw = bytes;
    if (raw.length >= 3 && raw[0] == 0xEF && raw[1] == 0xBB && raw[2] == 0xBF) {
      raw = raw.sublist(3);
    }
    try {
      var text = utf8.decode(raw);
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      return text;
    } on FormatException {
      return null;
    }
  }

  static final RegExp _timeTag = RegExp(
    r'^(\d+):(\d{1,2})(?:[.:](\d{1,3}))?$',
  );
  static final RegExp _offsetTag = RegExp(
    r'\[offset:\s*([+-]?\d+)\s*\]',
    caseSensitive: false,
  );

  // 增强 LRC 的行内词级时间标签 <mm:ss.xx> / <mm:ss.xxx>；支持 1~6 位小数（高精度取前 3 位毫秒）
  static final RegExp _spanTag = RegExp(
    r'<(\d+):(\d{1,2})(?:\.(\d{1,6}))?>',
  );

  /// 解析 LRC 文本。支持多时间标签、1~3 位毫秒、简繁通用标签；
  /// 增强 LRC 的行内 <mm:ss.xx> 标签解析为词级 spans（行尾最后的标签作为行结束时间）；
  /// 文件自带的 [offset:±ms] 会叠加到行与词级时间轴（正数延后该文件的时间轴）。
  static List<LyricLine> parseLrc(String raw) {
    if (raw.isEmpty) return const [];
    var text = raw;
    if (text.startsWith('\uFEFF')) text = text.substring(1);

    final builtinOffsetMs =
        int.tryParse(_offsetTag.firstMatch(text)?.group(1) ?? '') ?? 0;
    final lines = text.split(RegExp(r'\r\n|\r|\n'));
    final entries = <({int index, LyricLine line})>[];

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty || !line.startsWith('[')) continue;

      final starts = <int>[];
      var pos = 0;
      while (pos < line.length && line[pos] == '[') {
        final close = line.indexOf(']', pos + 1);
        if (close < 0) break;
        final match = _timeTag.firstMatch(line.substring(pos + 1, close));
        if (match == null) break;
        starts.add(_timeTagToMs(match));
        pos = close + 1;
      }
      if (starts.isEmpty) continue;

      final content = line.substring(pos).trim();
      if (content.isEmpty) continue;

      for (final start in starts) {
        final lineStartMs = math.max(0, start + builtinOffsetMs);
        final parsed = _parseInlineSpans(content, lineStartMs, builtinOffsetMs);
        if (parsed.text.trim().isEmpty) continue;
        entries.add((
          index: entries.length,
          line: LyricLine(
            startMs: lineStartMs,
            text: parsed.text,
            endMs:
                parsed.explicitEndMs != null &&
                    parsed.explicitEndMs! > lineStartMs
                ? parsed.explicitEndMs
                : null,
            spans: parsed.spans,
          ),
        ));
      }
    }

    entries.sort((a, b) {
      final byTime = a.line.startMs.compareTo(b.line.startMs);
      return byTime != 0 ? byTime : a.index.compareTo(b.index);
    });
    return entries.map((e) => e.line).toList(growable: false);
  }

  /// 解析单行内的增强 LRC 词级标签。
  /// 返回的 spans 中最后一段可能没有结束时间（由卡拉 OK 策略用行结束时间补齐）。
  static ({String text, List<LyricSpan> spans, int? explicitEndMs})
  _parseInlineSpans(String content, int lineStartMs, int builtinOffsetMs) {
    final matches = _spanTag.allMatches(content).toList(growable: false);
    if (matches.isEmpty) {
      return (text: content, spans: const [], explicitEndMs: null);
    }
    final spans = <LyricSpan>[];
    final buffer = StringBuffer();
    var cursor = 0;
    var currentStart = lineStartMs;
    for (final match in matches) {
      final segment = content.substring(cursor, match.start);
      final rawTimestamp = _spanTagToMs(match);
      final timestamp = rawTimestamp == null
          ? currentStart
          : math.max(0, rawTimestamp + builtinOffsetMs);
      final effectiveTs = math.max(currentStart, timestamp);
      if (segment.isNotEmpty) {
        spans.add(
          LyricSpan(
            text: segment,
            startMs: currentStart,
            endMs: effectiveTs,
          ),
        );
        buffer.write(segment);
      }
      currentStart = effectiveTs;
      cursor = match.end;
    }
    final tail = content.substring(cursor);
    if (tail.isNotEmpty) {
      spans.add(LyricSpan(text: tail, startMs: currentStart));
      buffer.write(tail);
    }
    final lastMatch = matches.last;
    final explicitEnd = lastMatch.end == content.length ? currentStart : null;
    return (
      text: buffer.toString(),
      spans: spans,
      explicitEndMs: explicitEnd,
    );
  }

  static int? _spanTagToMs(RegExpMatch match) {
    final minutes = int.tryParse(match.group(1)!);
    final seconds = int.tryParse(match.group(2)!);
    if (minutes == null || seconds == null) return null;
    final fraction = match.group(3) ?? '';
    final millis = fraction.isEmpty
        ? 0
        : int.parse('${fraction}000'.substring(0, 3));
    return minutes * 60 * 1000 + seconds * 1000 + millis;
  }

  /// 把 B 站字幕 body（`from`/`to` 秒 + `content`）转为统一歌词行列表。
  static List<LyricLine> fromSubtitleBody(List<dynamic>? body) {
    if (body == null || body.isEmpty) return const [];
    final entries = <({int index, LyricLine line})>[];
    for (var i = 0; i < body.length; i++) {
      final item = body[i];
      if (item is! Map) continue;
      final from = _secondsValue(item['from']);
      if (from == null) continue;
      final content = item['content']?.toString().trim() ?? '';
      if (content.isEmpty) continue;
      final startMs = math.max(0, (from * 1000).round());
      final to = _secondsValue(item['to']);
      entries.add((
        index: i,
        line: LyricLine(
          startMs: startMs,
          text: content,
          endMs: to != null ? math.max(startMs, (to * 1000).round()) : null,
        ),
      ));
    }
    entries.sort((a, b) {
      final byTime = a.line.startMs.compareTo(b.line.startMs);
      return byTime != 0 ? byTime : a.index.compareTo(b.index);
    });
    return entries.map((e) => e.line).toList(growable: false);
  }

  static double? _secondsValue(Object? raw) {
    final value = switch (raw) {
      num() => raw.toDouble(),
      String() => double.tryParse(raw),
      _ => null,
    };
    if (value == null || value.isNaN || value.isInfinite) return null;
    return value;
  }

  /// 返回当前应高亮的最后一句歌词下标；早于第一句时返回 -1。
  ///
  /// 偏移语义：offsetMs 为正是歌词延后显示，匹配时间 = 播放位置 - 偏移量；
  /// 为负是歌词提前显示。
  static int activeIndexFor(
    List<LyricLine> lines,
    int positionMs, {
    int offsetMs = 0,
  }) {
    if (lines.isEmpty) return -1;
    final lookupMs = positionMs - offsetMs;
    if (lookupMs < lines.first.startMs) return -1;

    var lo = 0;
    var hi = lines.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (lines[mid].startMs <= lookupMs) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  /// 带向后迟滞的当前句下标：位置小幅回退时不立刻跳回上一句，避免抖动；
  /// 向前进或回退幅度超过迟滞窗口时立即切换（对齐 BiliPai 220ms 迟滞）。
  static int stableActiveIndexFor(
    List<LyricLine> lines,
    int positionMs, {
    int offsetMs = 0,
    int previousIndex = -1,
    int backwardHysteresisMs = 220,
  }) {
    final raw = activeIndexFor(lines, positionMs, offsetMs: offsetMs);
    if (lines.isEmpty || previousIndex < 0 || previousIndex >= lines.length) {
      return raw;
    }
    if (raw >= previousIndex) return raw;
    final lookupMs = positionMs - offsetMs;
    final previousStart = lines[previousIndex].startMs;
    return lookupMs + backwardHysteresisMs >= previousStart
        ? previousIndex
        : raw;
  }

  /// 同一时间戳可能有多句（双语歌词），返回该时间戳组的首句下标。
  static int groupStartIndex(List<LyricLine> lines, int activeIndex) {
    if (activeIndex < 0 || activeIndex >= lines.length) return -1;
    final startMs = lines[activeIndex].startMs;
    var index = activeIndex;
    while (index > 0 && lines[index - 1].startMs == startMs) {
      index--;
    }
    return index;
  }

  /// 点击某句歌词时应跳转到的音频位置：歌词时间 + 用户偏移（正值延后）。
  static int seekPositionForLine(int startMs, int offsetMs) =>
      math.max(0, startMs + offsetMs);

  static int _timeTagToMs(RegExpMatch match) {
    final minutes = int.parse(match.group(1)!);
    final seconds = int.parse(match.group(2)!);
    final fraction = match.group(3);
    final millis = switch (fraction) {
      null || '' => 0,
      _ when fraction.length == 1 => int.parse(fraction) * 100,
      _ when fraction.length == 2 => int.parse(fraction) * 10,
      _ => int.parse(fraction),
    };
    return minutes * 60 * 1000 + seconds * 1000 + millis;
  }
}
