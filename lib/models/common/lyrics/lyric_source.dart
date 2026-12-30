// 歌词来源、字幕轨与按分 P 保存的歌词偏好（纯 Dart，不依赖 Flutter/Hive）。
import 'dart:convert';

/// 当前生效的歌词来源类型。
enum LyricsSourceKind { lrc, subtitle, online }

/// 可供选择的视频字幕轨，与接口模型解耦。
class LyricSubtitleTrack {
  const LyricSubtitleTrack({
    this.id,
    required this.lan,
    required this.lanDoc,
    required this.url,
  });

  final int? id;
  final String lan;
  final String lanDoc;
  final String url;

  bool sameAs(LyricSubtitleTrack other) => id == other.id && lan == other.lan;

  bool matchesSaved({int? savedId, String? savedLan}) {
    if (savedId != null && id != null) return savedId == id;
    return savedLan != null && savedLan.isNotEmpty && lan == savedLan;
  }
}

/// 某个分 P 的歌词偏好：来源选择、字幕轨、校准偏移与 LRC 文件名。
class LyricsPreferences {
  const LyricsPreferences({
    this.source,
    this.subtitleId,
    this.subtitleLan,
    this.offsetMs = 0,
    this.lrcFileName,
  });

  final LyricsSourceKind? source;
  final int? subtitleId;
  final String? subtitleLan;
  final int offsetMs;
  final String? lrcFileName;

  factory LyricsPreferences.fromJson(Map<String, dynamic> json) {
    final sourceRaw = json['source'];
    final offsetRaw = json['offsetMs'];
    final subtitleIdRaw = json['subtitleId'];
    final subtitleLanRaw = json['subtitleLan'];
    final lrcFileNameRaw = json['lrcFileName'];
    return LyricsPreferences(
      source: switch (sourceRaw) {
        'lrc' => LyricsSourceKind.lrc,
        'subtitle' => LyricsSourceKind.subtitle,
        'online' => LyricsSourceKind.online,
        _ => null,
      },
      subtitleId: subtitleIdRaw is num ? subtitleIdRaw.toInt() : null,
      subtitleLan: subtitleLanRaw is String && subtitleLanRaw.isNotEmpty
          ? subtitleLanRaw
          : null,
      offsetMs: offsetRaw is num ? offsetRaw.toInt() : 0,
      lrcFileName: lrcFileNameRaw is String && lrcFileNameRaw.isNotEmpty
          ? lrcFileNameRaw
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'source': switch (source) {
      LyricsSourceKind.lrc => 'lrc',
      LyricsSourceKind.subtitle => 'subtitle',
      LyricsSourceKind.online => 'online',
      null => null,
    },
    if (subtitleId != null) 'subtitleId': subtitleId,
    if (subtitleLan != null) 'subtitleLan': subtitleLan,
    'offsetMs': offsetMs,
    if (lrcFileName != null) 'lrcFileName': lrcFileName,
  };

  static String encode(LyricsPreferences prefs) => jsonEncode(prefs.toJson());

  static LyricsPreferences? tryDecode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return LyricsPreferences.fromJson(decoded);
      }
      if (decoded is Map) {
        return LyricsPreferences.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return null;
  }

  LyricsPreferences copyWith({
    Object? source = _unset,
    Object? subtitleId = _unset,
    Object? subtitleLan = _unset,
    int? offsetMs,
    Object? lrcFileName = _unset,
  }) => LyricsPreferences(
    source: identical(source, _unset)
        ? this.source
        : source as LyricsSourceKind?,
    subtitleId: identical(subtitleId, _unset)
        ? this.subtitleId
        : subtitleId as int?,
    subtitleLan: identical(subtitleLan, _unset)
        ? this.subtitleLan
        : subtitleLan as String?,
    offsetMs: offsetMs ?? this.offsetMs,
    lrcFileName: identical(lrcFileName, _unset)
        ? this.lrcFileName
        : lrcFileName as String?,
  );

  static const Object _unset = Object();
}

/// 解析后的歌词来源选择；kind 为 null 表示无可用来源。
class LyricSourceSelection {
  const LyricSourceSelection(this.kind, {this.track});

  final LyricsSourceKind? kind;
  final LyricSubtitleTrack? track;

  bool get isNone => kind == null;

  static const none = LyricSourceSelection(null);
}

/// 歌词来源解析：
/// 显式保存的来源仍可用则沿用（选过的字幕轨不存在时回退第一条）；
/// 未指定或所选来源失效时按 本地 LRC > 第一条字幕轨 > 已保存的在线歌词 > 无 的优先级回退。
LyricSourceSelection resolveLyricSource({
  required LyricsPreferences? prefs,
  required bool hasLocalLrc,
  required List<LyricSubtitleTrack> tracks,
  bool hasOnlineLyrics = false,
}) {
  LyricSubtitleTrack? savedTrack;
  if (tracks.isNotEmpty && prefs != null) {
    for (final track in tracks) {
      if (track.matchesSaved(
        savedId: prefs.subtitleId,
        savedLan: prefs.subtitleLan,
      )) {
        savedTrack = track;
        break;
      }
    }
  }

  final fallback = _fallbackSelection(
    hasLocalLrc: hasLocalLrc,
    tracks: tracks,
    hasOnlineLyrics: hasOnlineLyrics,
  );

  switch (prefs?.source) {
    case LyricsSourceKind.lrc:
      return hasLocalLrc
          ? const LyricSourceSelection(LyricsSourceKind.lrc)
          : fallback;
    case LyricsSourceKind.subtitle:
      if (tracks.isNotEmpty) {
        return LyricSourceSelection(
          LyricsSourceKind.subtitle,
          track: savedTrack ?? tracks.first,
        );
      }
      return hasLocalLrc
          ? const LyricSourceSelection(LyricsSourceKind.lrc)
          : (hasOnlineLyrics
                ? const LyricSourceSelection(LyricsSourceKind.online)
                : LyricSourceSelection.none);
    case LyricsSourceKind.online:
      return hasOnlineLyrics
          ? const LyricSourceSelection(LyricsSourceKind.online)
          : fallback;
    case null:
      // 首次默认仍保持 本地 LRC > 字幕 > 已保存在线歌词（手动选过在线歌词时会记录 source=online）
      return hasLocalLrc
          ? const LyricSourceSelection(LyricsSourceKind.lrc)
          : (tracks.isNotEmpty
                ? LyricSourceSelection(
                    LyricsSourceKind.subtitle,
                    track: tracks.first,
                  )
                : (hasOnlineLyrics
                      ? const LyricSourceSelection(LyricsSourceKind.online)
                      : LyricSourceSelection.none));
  }
}

LyricSourceSelection _fallbackSelection({
  required bool hasLocalLrc,
  required List<LyricSubtitleTrack> tracks,
  required bool hasOnlineLyrics,
}) {
  if (hasLocalLrc) return const LyricSourceSelection(LyricsSourceKind.lrc);
  if (tracks.isNotEmpty) {
    return LyricSourceSelection(LyricsSourceKind.subtitle, track: tracks.first);
  }
  if (hasOnlineLyrics) {
    return const LyricSourceSelection(LyricsSourceKind.online);
  }
  return LyricSourceSelection.none;
}
