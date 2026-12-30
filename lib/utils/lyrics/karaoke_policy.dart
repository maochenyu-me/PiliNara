// 卡拉 OK（KTV 模式）歌词时间轴与逐字扫色策略（纯 Dart，不依赖 Flutter）。
// 参考 BiliPai：有词级时间用词级时间，无词级时间则 CJK 逐字、拉丁按词均分本行时长；
// 字符透明度在 0.38（未唱）到 1.0（已唱）间随进度线性过渡。
import 'dart:math' as math;

import 'package:PiliPlus/models/common/lyrics/lyric_line.dart';

/// 一个已归一化时间范围的卡拉 OK 词/字片段。
class KaraokeWord {
  const KaraokeWord({
    required this.text,
    required this.startMs,
    required this.endMs,
  });

  final String text;
  final int startMs;
  final int endMs;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is KaraokeWord &&
          text == other.text &&
          startMs == other.startMs &&
          endMs == other.endMs;

  @override
  int get hashCode => Object.hash(text, startMs, endMs);

  @override
  String toString() => 'KaraokeWord($text, $startMs..$endMs)';
}

/// 连续同透明度的一段文本，用于构造少量 TextSpan。
class KaraokeRun {
  const KaraokeRun({required this.text, required this.alpha});

  final String text;
  final double alpha;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is KaraokeRun && text == other.text && alpha == other.alpha;

  @override
  int get hashCode => Object.hash(text, alpha);

  @override
  String toString() => 'KaraokeRun($text, $alpha)';
}

/// KTV 模式非当前句的距焦模糊/透明度样式（参考 BiliPai 非当前句失焦）。
class KaraokeFocusStyle {
  const KaraokeFocusStyle({required this.blurSigma, required this.opacity});

  /// 高斯模糊 sigma（逻辑像素）；0 表示不模糊。
  final double blurSigma;

  /// 整句透明度系数 0~1。
  final double opacity;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is KaraokeFocusStyle &&
          blurSigma == other.blurSigma &&
          opacity == other.opacity;

  @override
  int get hashCode => Object.hash(blurSigma, opacity);

  @override
  String toString() =>
      'KaraokeFocusStyle(blurSigma: $blurSigma, opacity: $opacity)';
}

abstract final class KaraokePolicy {
  static const int fallbackLineDurationMs = 4000;
  static const double inactiveAlpha = 0.38;
  static const double activeAlpha = 1.0;

  /// 本行有效结束时间：优先显式结束时间（字幕 to / 增强 LRC 行尾标签），
  /// 与下一句不同时间戳的起点取较小值；都没有时兜底 4 秒。
  /// 同一时间戳的多句（双语）共享同一个下一句起点，避免首句时长为 1ms。
  static int effectiveLineEndMs(List<LyricLine> lines, int index) {
    final line = lines[index];
    final start = line.startMs;
    int? nextDistinctStart;
    for (var i = index + 1; i < lines.length; i++) {
      if (lines[i].startMs > start) {
        nextDistinctStart = lines[i].startMs;
        break;
      }
    }
    final explicitEnd = line.endMs;
    if (explicitEnd != null && explicitEnd > start) {
      if (nextDistinctStart != null && nextDistinctStart > start) {
        return math.min(explicitEnd, nextDistinctStart);
      }
      return explicitEnd;
    }
    if (nextDistinctStart != null && nextDistinctStart > start) {
      return nextDistinctStart;
    }
    return start + fallbackLineDurationMs;
  }

  /// 生成本行按时间归一化后的卡拉 OK 片段。
  static List<KaraokeWord> wordsForLine(List<LyricLine> lines, int index) {
    if (index < 0 || index >= lines.length) return const [];
    final line = lines[index];
    final lineStart = line.startMs;
    final effectiveEnd = math.max(
      lineStart + 1,
      effectiveLineEndMs(lines, index),
    );
    final raw = <KaraokeWord>[];

    if (line.spans.isNotEmpty) {
      for (final span in line.spans) {
        final text = span.text;
        if (text.isEmpty) continue;
        final start = math.max(lineStart, span.startMs);
        var end = span.endMs ?? effectiveEnd;
        if (end <= start) end = effectiveEnd;
        raw.add(KaraokeWord(text: text, startMs: start, endMs: end));
      }
    } else {
      final units = splitPlainLineToUnits(line.text);
      if (units.isNotEmpty) {
        final duration = math.max(1, effectiveEnd - lineStart);
        final count = units.length;
        for (var i = 0; i < count; i++) {
          final start = lineStart + duration * i ~/ count;
          final end = lineStart + duration * (i + 1) ~/ count;
          raw.add(
            KaraokeWord(
              text: units[i],
              startMs: start,
              endMs: math.max(start + 1, end),
            ),
          );
        }
      }
    }

    if (raw.isEmpty) {
      if (line.text.isEmpty) return const [];
      return [
        KaraokeWord(text: line.text, startMs: lineStart, endMs: effectiveEnd),
      ];
    }

    // 与 BiliPai normalizeLyricWordTiming 一致：每段结束不晚于下一段开始与本行结束，
    // 且至少持续 1ms。
    final normalized = <KaraokeWord>[];
    for (var i = 0; i < raw.length; i++) {
      final word = raw[i];
      final start = word.startMs;
      final nextStart = i + 1 < raw.length && raw[i + 1].startMs > start
          ? raw[i + 1].startMs
          : null;
      final maxEnd = math.min(nextStart ?? effectiveEnd, effectiveEnd);
      var end = word.endMs;
      if (end <= start) end = maxEnd;
      end = math.min(end, math.max(maxEnd, start + 1));
      if (end < start + 1) end = start + 1;
      normalized.add(
        KaraokeWord(text: word.text, startMs: start, endMs: end),
      );
    }
    return normalized;
  }

  /// 无词级时间时的拆分：CJK/假名/韩文逐字成词，拉丁等按空白分词；
  /// 空白与换行附着在相邻词上，保证 `units.join() == text`。
  static List<String> splitPlainLineToUnits(String text) {
    if (text.isEmpty) return const [];
    final units = <String>[];
    final buffer = StringBuffer();

    void flush() {
      if (buffer.isNotEmpty) {
        units.add(buffer.toString());
        buffer.clear();
      }
    }

    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      if (ch == '\n') {
        if (buffer.isNotEmpty) {
          buffer.write(ch);
          flush();
        } else if (units.isNotEmpty) {
          units[units.length - 1] += ch;
        } else {
          units.add(ch);
        }
      } else if (_isCjkOrKanaRune(rune)) {
        flush();
        units.add(ch);
      } else {
        buffer.write(ch);
        // 拉丁/其他连续串遇到空白后成词，空白跟随该词保留
        if (_isSpaceChar(rune) && buffer.length > 1) {
          flush();
        }
      }
    }
    flush();
    return units.isEmpty ? [text] : units;
  }

  static bool _isCjkOrKanaRune(int rune) {
    return (rune >= 0x3040 && rune <= 0x30FF) || // 平假名 / 片假名
        (rune >= 0x3400 && rune <= 0x4DBF) || // CJK 扩展 A
        (rune >= 0x4E00 && rune <= 0x9FFF) || // CJK 基本区
        (rune >= 0xF900 && rune <= 0xFAFF) || // CJK 兼容表意文字
        (rune >= 0xAC00 && rune <= 0xD7AF) || // 韩文音节
        (rune >= 0x1100 && rune <= 0x11FF) || // 韩文字母
        (rune >= 0x3130 && rune <= 0x318F); // 韩文兼容字母
  }

  static bool _isSpaceChar(int rune) =>
      rune == 0x20 || rune == 0x09 || rune == 0x3000;

  /// 片段/行在 positionMs 处的扫色进度 0..1。
  /// startMs == endMs 的零时长片段：到达开始时间即视为唱完。
  static double sweepProgress(int startMs, int endMs, int positionMs) {
    final duration = endMs - startMs;
    if (duration <= 0) return positionMs >= startMs ? 1.0 : 0.0;
    return ((positionMs - startMs) / duration).clamp(0.0, 1.0);
  }

  /// 字符级透明度：progress 在整个 run 上从左向右扫过，当前字线性过渡，
  /// 已唱为 activeAlpha，未唱为 inactiveAlpha。
  static double charHighlightAlpha(
    int charIndex,
    int charCount,
    double progress, {
    double inactiveAlpha = KaraokePolicy.inactiveAlpha,
    double activeAlpha = KaraokePolicy.activeAlpha,
  }) {
    if (charCount <= 0) return inactiveAlpha;
    final clamped = progress.clamp(0.0, 1.0);
    final charProgress = (clamped * charCount - charIndex).clamp(0.0, 1.0);
    return inactiveAlpha + (activeAlpha - inactiveAlpha) * charProgress;
  }

  /// 把整行按当前播放位置转成连续同透明度的 runs（通常仅 1~3 段，便于高效渲染）。
  static List<KaraokeRun> runsForWords(
    List<KaraokeWord> words,
    int positionMs, {
    double inactiveAlpha = KaraokePolicy.inactiveAlpha,
    double activeAlpha = KaraokePolicy.activeAlpha,
  }) {
    if (words.isEmpty) return const [];
    final runs = <KaraokeRun>[];
    final buffer = StringBuffer();
    double? currentAlpha;

    void flush() {
      final alpha = currentAlpha;
      if (buffer.isNotEmpty && alpha != null) {
        runs.add(KaraokeRun(text: buffer.toString(), alpha: alpha));
        buffer.clear();
      }
    }

    for (final word in words) {
      final progress = sweepProgress(word.startMs, word.endMs, positionMs);
      final chars = word.text;
      for (var i = 0; i < chars.length; i++) {
        final alpha = charHighlightAlpha(
          i,
          chars.length,
          progress,
          inactiveAlpha: inactiveAlpha,
          activeAlpha: activeAlpha,
        );
        if (currentAlpha == null) {
          currentAlpha = alpha;
        } else if (alpha != currentAlpha) {
          flush();
          currentAlpha = alpha;
        }
        buffer.write(chars[i]);
      }
    }
    flush();
    return runs;
  }

  /// KTV 模式非当前句距焦模糊：按与当前高亮句组的距离分级（参考 BiliPai 但更克制）。
  /// distance <= 0 或 enabled=false 时保持清晰不降透明度。
  /// [blurEnabled] 为 false 时仅取消高斯模糊，仍保留非当前句的压暗透明度
  /// （对齐 BiliPai：暂停或拖动歌词时 `nonCurrentLineBlurEnabled && isPlaying`
  /// 关闭模糊，但非当前句透明度依然压暗）。
  static KaraokeFocusStyle focusStyleForDistance(
    int distance, {
    bool enabled = true,
    bool blurEnabled = true,
  }) {
    if (!enabled || distance <= 0) {
      return const KaraokeFocusStyle(blurSigma: 0, opacity: 1.0);
    }
    final d = distance.abs();
    if (d == 1) {
      return KaraokeFocusStyle(
        blurSigma: blurEnabled ? 1.0 : 0.0,
        opacity: 0.65,
      );
    }
    if (d == 2) {
      return KaraokeFocusStyle(
        blurSigma: blurEnabled ? 2.5 : 0.0,
        opacity: 0.42,
      );
    }
    return KaraokeFocusStyle(
      blurSigma: blurEnabled ? 4.0 : 0.0,
      opacity: 0.20,
    );
  }

  /// 在相邻 position 回调之间按倍速平滑插值当前播放位置（毫秒）。
  static int interpolatePositionMs({
    required int anchorPositionMs,
    required int elapsedMs,
    required double rate,
    required bool playing,
    int? durationMs,
  }) {
    var position = anchorPositionMs;
    if (playing && elapsedMs > 0) {
      final safeRate = rate.isFinite && rate > 0 ? rate : 1.0;
      position += (elapsedMs * safeRate).round();
    }
    if (position < 0) position = 0;
    if (durationMs != null && durationMs > 0 && position > durationMs) {
      position = durationMs;
    }
    return position;
  }
}
