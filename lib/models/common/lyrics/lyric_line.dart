// 歌词页使用的纯数据模型：单句歌词的时间轴与文本。
class LyricLine {
  const LyricLine({required this.startMs, required this.text});

  /// 该句在音频时间轴上的起始毫秒。
  final int startMs;

  /// 展示文本（保留字幕内容中的换行）。
  final String text;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LyricLine && startMs == other.startMs && text == other.text;

  @override
  int get hashCode => Object.hash(startMs, text);

  @override
  String toString() => 'LyricLine(startMs: $startMs, text: $text)';
}
