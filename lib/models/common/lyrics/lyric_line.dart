// 歌词页使用的纯数据模型：单句歌词与可选的词级时间片段。
class LyricSpan {
  const LyricSpan({
    required this.text,
    required this.startMs,
    this.endMs,
  });

  final String text;
  final int startMs;

  /// 结束时间（毫秒）；解析时尾部词段可能为空，渲染前由卡拉 OK 策略补齐。
  final int? endMs;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LyricSpan &&
          text == other.text &&
          startMs == other.startMs &&
          endMs == other.endMs;

  @override
  int get hashCode => Object.hash(text, startMs, endMs);

  @override
  String toString() =>
      'LyricSpan(text: $text, startMs: $startMs, endMs: $endMs)';
}

class LyricLine {
  const LyricLine({
    required this.startMs,
    required this.text,
    this.endMs,
    this.spans = const [],
    this.translation,
    this.romanization,
  });

  /// 该句在音频时间轴上的起始毫秒。
  final int startMs;

  /// 展示文本（保留字幕内容中的换行；增强 LRC 中的行内 <> 标签已被解析剥离）。
  final String text;

  /// 行结束时间（字幕 `to` 或增强 LRC 行尾 <...> 标签）；可空。
  final int? endMs;

  /// 增强 LRC `<mm:ss.xx>` 提供的词级时间片段；没有则为空列表。
  final List<LyricSpan> spans;

  /// 在线歌词附带的翻译文本（可选，按时间轴对齐到主句）。
  final String? translation;

  /// 在线歌词附带的罗马音文本（可选，仅对假名歌词附上）。
  final String? romanization;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! LyricLine) return false;
    if (startMs != other.startMs ||
        text != other.text ||
        endMs != other.endMs ||
        translation != other.translation ||
        romanization != other.romanization ||
        spans.length != other.spans.length) {
      return false;
    }
    for (var i = 0; i < spans.length; i++) {
      if (spans[i] != other.spans[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    startMs,
    text,
    endMs,
    translation,
    romanization,
    Object.hashAll(spans),
  );

  @override
  String toString() =>
      'LyricLine(startMs: $startMs, text: $text, endMs: $endMs, spans: ${spans.length})';
}
