// 在线歌词提供方、候选条目与拉取结果的纯数据模型。
import 'package:PiliPlus/models/common/lyrics/lyric_line.dart';

enum OnlineLyricProviderKind { netease, qq, kugou }

extension OnlineLyricProviderKindExt on OnlineLyricProviderKind {
  String get storageKey => switch (this) {
    OnlineLyricProviderKind.netease => 'netease',
    OnlineLyricProviderKind.qq => 'qq',
    OnlineLyricProviderKind.kugou => 'kugou',
  };

  String get label => switch (this) {
    OnlineLyricProviderKind.netease => '网易云音乐',
    OnlineLyricProviderKind.qq => 'QQ音乐',
    OnlineLyricProviderKind.kugou => '酷狗音乐',
  };

  static OnlineLyricProviderKind? fromStorageKey(String? raw) {
    for (final k in OnlineLyricProviderKind.values) {
      if (k.storageKey == raw) return k;
    }
    return null;
  }
}

class OnlineLyricCandidate {
  const OnlineLyricCandidate({
    required this.provider,
    required this.remoteId,
    required this.title,
    required this.artist,
    required this.durationMs,
  });

  final OnlineLyricProviderKind provider;
  final String remoteId;
  final String title;
  final String artist;
  final int durationMs;

  String get identityKey => '${provider.storageKey}:$remoteId';

  Map<String, dynamic> toJson() => {
    'provider': provider.storageKey,
    'remoteId': remoteId,
    'title': title,
    'artist': artist,
    'durationMs': durationMs,
  };

  factory OnlineLyricCandidate.fromJson(Map<String, dynamic> json) {
    final provider = OnlineLyricProviderKindExt.fromStorageKey(
      json['provider'] as String?,
    );
    if (provider == null) {
      throw const FormatException('unknown online lyric provider');
    }
    return OnlineLyricCandidate(
      provider: provider,
      remoteId: (json['remoteId'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      artist: (json['artist'] ?? '').toString(),
      durationMs: json['durationMs'] is num
          ? (json['durationMs'] as num).toInt()
          : 0,
    );
  }

  @override
  String toString() => 'OnlineLyricCandidate($identityKey, $title - $artist)';
}

/// 提供方返回的原始歌词内容（LRC 文本，可能含 <mm:ss.xx> 词级标签）。
class OnlineLyricRaw {
  const OnlineLyricRaw({
    required this.primary,
    this.translation,
    this.romanization,
  });

  final String primary;
  final String? translation;
  final String? romanization;
}

/// 按分 P 保存在本地的已选用在线歌词。
class SavedOnlineLyric {
  const SavedOnlineLyric({required this.candidate, required this.lines});

  final OnlineLyricCandidate candidate;
  final List<LyricLine> lines;
}
