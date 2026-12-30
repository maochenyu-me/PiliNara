// 听视频页歌词 Tab 控制器。
// 功能范围：Android 的 UGC 听视频（itemType == 1）使用；
// 歌词来源本地 LRC 与视频字幕轨，按 cid（分 P）独立持久化来源与偏移；
// 通过 AudioController 的原始进度回调实时高亮，切歌/切分 P 时取消旧请求避免串台。
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:PiliPlus/grpc/dm.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/lyrics/lyric_line.dart';
import 'package:PiliPlus/models/common/lyrics/lyric_source.dart';
import 'package:PiliPlus/models_new/video/video_play_info/subtitle.dart';
import 'package:PiliPlus/pages/audio/controller.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/extension/string_ext.dart';
import 'package:PiliPlus/utils/lyrics/karaoke_policy.dart';
import 'package:PiliPlus/utils/lyrics/lrc_storage.dart';
import 'package:PiliPlus/utils/lyrics/lyric_parser.dart';
import 'package:PiliPlus/utils/lyrics/subtitle_cache_store.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:collection/collection.dart' show IterableExtension;
import 'package:dio/dio.dart' show CancelToken;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

enum LyricsLoadStatus { idle, loading, ready, empty, error }

class AudioLyricsController {
  AudioLyricsController({required this.audio});

  final AudioController audio;

  /// 是否显示歌词 Tab（仅 Android 且当前为 UGC 听视频，cid 有效）
  final RxBool showLyricsTab = false.obs;

  /// 当前分 P 是否存在本地 LRC（右上角「歌词校准」入口据此显示）
  final RxBool hasLocalLrc = false.obs;

  // KTV 模式（卡拉 OK 逐字高亮）：全局持久化开关，默认关闭
  late final RxBool ktvModeEnabled = Pref.ktvMode.obs;

  // KTV 模式：当前播放状态与进度插值锚点（在 position 回调间隔内平滑推进）
  final RxBool isPlaying = false.obs;
  final Stopwatch _positionClock = Stopwatch();

  /// KTV 模式：扫色时钟位置（毫秒，已扣当前来源偏移），视图逐帧读取
  final ValueNotifier<int> karaokePosition = ValueNotifier<int>(0);

  final Rx<LyricsLoadStatus> status = LyricsLoadStatus.idle.obs;
  final RxList<LyricLine> lines = <LyricLine>[].obs;
  final RxList<LyricSubtitleTrack> subtitleTracks = <LyricSubtitleTrack>[].obs;
  final Rxn<LyricSubtitleTrack> selectedTrack = Rxn<LyricSubtitleTrack>();
  final Rxn<LyricsSourceKind> currentSource = Rxn<LyricsSourceKind>();

  /// 当前高亮的歌词下标（早于第一句时为 -1）
  final RxInt activeIndex = (-1).obs;

  /// 当前来源的有效校准偏移（毫秒，正值延后歌词，负值提前歌词）
  final RxInt offsetMs = 0.obs;

  // 本地 LRC 偏移独立保存；字幕轨按分 P+lan 存在 localCache，互不影响
  int _lrcOffsetMs = 0;

  final RxString lrcFileName = ''.obs;

  /// 歌词列表整体替换时递增，驱动歌词视图重置滚动定位
  final RxInt lyricsRevision = 0.obs;

  StreamSubscription<String>? _mediaSub;
  bool _isLyricsTabActive = false;
  bool _initialLoadedForCid = false;
  int? _loadedCid;

  LyricsPreferences? _prefs;
  List<LyricLine>? _lrcLines;
  int _lastPositionMs = 0;
  int _loadGeneration = 0;
  int _bodyRequestSeq = 0;

  final Map<int, List<LyricSubtitleTrack>> _tracksByCid = {};
  final Map<String, List<LyricLine>> _subtitleLinesCache = {};
  CancelToken? _bodyCancelToken;

  Timer? _offsetPersistTimer;
  void Function()? _pendingOffsetWrite;

  /// 当前来源是否可校准：本地 LRC 存在，或当前有字幕轨歌词。
  /// 读取响应式字段，供 Obx 直接追踪。
  bool get hasCalibratableSource {
    if (!showLyricsTab.value) return false;
    final kind = currentSource.value;
    if (kind == LyricsSourceKind.lrc) return hasLocalLrc.value;
    if (kind == LyricsSourceKind.subtitle) {
      return selectedTrack.value != null && lines.isNotEmpty;
    }
    return false;
  }

  /// 校准面板当前作用来源的说明文案
  String get calibrationSourceLabel {
    final kind = currentSource.value;
    if (kind == LyricsSourceKind.lrc) return '仅作用于本地 LRC';
    if (kind == LyricsSourceKind.subtitle) {
      final doc = selectedTrack.value?.lanDoc ?? '';
      return '作用于当前字幕轨${doc.isEmpty ? '' : '（$doc）'}';
    }
    return '作用于当前歌词来源';
  }

  bool _importingLrc = false;

  void init() {
    audio.addPositionListener(_onPosition);
    audio.addPlayingListener(_onPlaying);
    isPlaying.value = audio.player?.state.playing ?? false;
    if (isPlaying.value) _positionClock.start();
    _mediaSub = audio.lyricMediaKey.listen((_) => _onMediaChanged());
    _loadPrefsForCurrentMedia();
  }

  // KTV 模式：切换卡拉 OK 开关并写入设置项（随现有设置导出/导入）
  void setKtvModeEnabled(bool value) {
    if (ktvModeEnabled.value == value) return;
    ktvModeEnabled.value = value;
    GStorage.setting.put(SettingBoxKey.ktvMode, value);
  }

  void _onPlaying(bool playing) {
    if (isPlaying.value == playing) return;
    isPlaying.value = playing;
    _syncPositionAnchor();
  }

  void _syncPositionAnchor([int? explicitMs]) {
    _lastPositionMs =
        explicitMs ??
        audio.player?.state.position.inMilliseconds ??
        _lastPositionMs;
    _positionClock.reset();
    if (isPlaying.value) {
      _positionClock.start();
    } else {
      _positionClock.stop();
    }
    refreshKaraokePosition();
  }

  /// KTV 模式：当前歌词时间轴位置（毫秒，已扣掉对当前来源生效的偏移）。
  /// smooth 为 true 时用 position 回调锚点 + 倍速插值做平滑扫色。
  int karaokePositionMs({bool smooth = false}) {
    final player = audio.player;
    final playing = player?.state.playing ?? false;
    final int rawPosition;
    if (smooth && playing && player != null) {
      rawPosition = KaraokePolicy.interpolatePositionMs(
        anchorPositionMs: _lastPositionMs,
        elapsedMs: _positionClock.elapsedMilliseconds,
        rate: player.state.rate,
        playing: true,
        durationMs: player.state.duration.inMilliseconds,
      );
    } else {
      rawPosition = _lastPositionMs;
    }
    final lookupMs = rawPosition - _effectiveOffsetMs;
    return lookupMs < 0 ? 0 : lookupMs;
  }

  /// KTV 模式：刷新对外暴露的扫色位置（播放中按倍速插值，暂停/seek 用精确锚点）
  void refreshKaraokePosition({bool smooth = false}) {
    karaokePosition.value = karaokePositionMs(smooth: smooth);
  }

  void onLyricsTabEntered() {
    _isLyricsTabActive = true;
    if (showLyricsTab.value) {
      unawaited(ensureLoaded());
    }
  }

  void onListeningTabEntered() {
    _isLyricsTabActive = false;
  }

  bool _isAndroidUgc() =>
      Platform.isAndroid &&
      audio.currentItemTypeForLyrics == 1 &&
      audio.currentCidForLyrics > 0;

  void _loadPrefsForCurrentMedia() {
    if (!_isAndroidUgc()) {
      showLyricsTab.value = false;
      hasLocalLrc.value = false;
      _loadedCid = null;
      _initialLoadedForCid = false;
      _prefs = null;
      _lrcLines = null;
      _lrcOffsetMs = 0;
      offsetMs.value = 0;
      lines.clear();
      return;
    }

    final cid = audio.currentCidForLyrics;
    _loadedCid = cid;
    showLyricsTab.value = true;
    _prefs = LrcStorage.readPreferences(cid);
    hasLocalLrc.value = LrcStorage.hasLrc(cid);
    lrcFileName.value = _prefs?.lrcFileName ?? '';
    _lrcOffsetMs = LyricParser.clampOffsetMs(_prefs?.offsetMs ?? 0);
    offsetMs.value = _lrcOffsetMs;
    _lrcLines = null;
    _initialLoadedForCid = false;
  }

  void _onMediaChanged() {
    _flushPendingOffset();
    _loadGeneration++;
    _bodyRequestSeq++;
    _bodyCancelToken?.cancel();
    _bodyCancelToken = null;
    lines.clear();
    selectedTrack.value = null;
    currentSource.value = null;
    activeIndex.value = -1;
    status.value = LyricsLoadStatus.idle;

    _loadPrefsForCurrentMedia();

    // 用户正停在歌词页切歌/切分 P 时，直接加载新歌词，不用先切走 Tab
    if (_isLyricsTabActive && showLyricsTab.value) {
      unawaited(ensureLoaded());
    }
  }

  Future<void> ensureLoaded({bool force = false}) async {
    if (!_isAndroidUgc()) return;
    final cid = audio.currentCidForLyrics;
    if (!force && _initialLoadedForCid && _loadedCid == cid) return;

    final gen = _loadGeneration;
    _loadedCid = cid;
    _initialLoadedForCid = true;
    if (lines.isEmpty) status.value = LyricsLoadStatus.loading;
    _prefs ??= LrcStorage.readPreferences(cid);

    if (!hasLocalLrc.value) {
      hasLocalLrc.value = LrcStorage.hasLrc(cid);
    }

    // 本地 LRC 与字幕轨并行准备：即使字幕请求失败，有本地 LRC 也不受影响
    final localFuture = _loadLocalLrcIfPresent(cid, gen);
    final tracksFuture = _fetchSubtitleTracks(audio.oid.toInt(), cid, gen);
    await localFuture;
    final tracks = await tracksFuture;
    if (gen != _loadGeneration || audio.currentCidForLyrics != cid) return;

    subtitleTracks.assignAll(tracks);

    final selection = resolveLyricSource(
      prefs: _prefs,
      hasLocalLrc: hasLocalLrc.value,
      tracks: tracks,
    );

    if (selection.kind == LyricsSourceKind.lrc) {
      await _applySource(
        LyricsSourceKind.lrc,
        track: null,
        persist: false,
      );
      return;
    }
    if (selection.kind == LyricsSourceKind.subtitle &&
        selection.track != null) {
      await _applySource(
        LyricsSourceKind.subtitle,
        track: selection.track,
        persist: false,
        forceRefreshBody: force,
      );
      return;
    }

    currentSource.value = null;
    lines.clear();
    activeIndex.value = -1;
    status.value = _tracksFetchFailedForCid.contains(cid)
        ? LyricsLoadStatus.error
        : LyricsLoadStatus.empty;
    lyricsRevision.value++;
  }

  final Set<int> _tracksFetchFailedForCid = {};

  Future<void> _loadLocalLrcIfPresent(int cid, int gen) async {
    if (!LrcStorage.hasLrc(cid)) {
      _lrcLines = null;
      hasLocalLrc.value = false;
      return;
    }
    final bytes = await LrcStorage.readLrc(cid);
    if (gen != _loadGeneration) return;
    final text = bytes == null ? null : LyricParser.decodeLrcUtf8(bytes);
    final parsed = text == null
        ? const <LyricLine>[]
        : LyricParser.parseLrc(text);
    if (parsed.isEmpty) {
      _lrcLines = null;
      hasLocalLrc.value = false;
      return;
    }
    _lrcLines = parsed;
    hasLocalLrc.value = true;
  }

  Future<List<LyricSubtitleTrack>> _fetchSubtitleTracks(
    int aid,
    int cid,
    int gen,
  ) async {
    final cached = _tracksByCid[cid];
    if (cached != null) {
      _tracksFetchFailedForCid.remove(cid);
      return cached;
    }

    List<Subtitle> subs = [];
    var fetched = false;
    try {
      final res = await VideoHttp.playInfo(aid: aid.toString(), cid: cid);
      if (res.dataOrNull case final data?) {
        subs = data.subtitle?.subtitles ?? [];
        fetched = true;
      }
    } catch (_) {}

    if (gen != _loadGeneration) return const [];

    // 与视频详情页一致：未登录且接口未返回字幕时回退 dmView 的字幕信息
    if (subs.isEmpty && !Accounts.heartbeat.isLogin) {
      try {
        final dmRes = await DmGrpc.dmView(aid, cid);
        if (gen != _loadGeneration) return const [];
        if (dmRes.dataOrNull case final dm?) {
          subs = DmGrpc.dmViewToSubtitle(dm) ?? [];
          fetched = true;
        }
      } catch (_) {}
    }

    final sorted = List<Subtitle>.from(subs)..sort();
    final mapped = <LyricSubtitleTrack>[
      for (final s in sorted)
        if (s.subtitleUrl case final url? when url.isNotEmpty)
          LyricSubtitleTrack(
            id: s.id,
            lan: s.lan,
            lanDoc: (s.lanDoc?.isNotEmpty == true) ? s.lanDoc! : s.lan,
            url: url.http2https,
          ),
    ];

    if (fetched || mapped.isNotEmpty) {
      _tracksByCid[cid] = mapped;
      _tracksFetchFailedForCid.remove(cid);
    } else {
      _tracksFetchFailedForCid.add(cid);
    }
    return mapped;
  }

  Future<void> _applySource(
    LyricsSourceKind? source, {
    LyricSubtitleTrack? track,
    required bool persist,
    bool forceRefreshBody = false,
  }) async {
    // 先落盘上一个来源尚未到延迟窗口的偏移，再切到新来源读取自己的偏移
    _flushPendingOffset();
    currentSource.value = source;
    selectedTrack.value = track;
    final cid = audio.currentCidForLyrics;
    final sourceOffset = switch (source) {
      LyricsSourceKind.lrc => _lrcOffsetMs,
      LyricsSourceKind.subtitle when track != null => LyricParser.clampOffsetMs(
        LrcStorage.readTrackOffset(cid, 'sub_${track.lan}'),
      ),
      _ => 0,
    };
    offsetMs.value = sourceOffset;

    if (persist) {
      final base =
          _prefs ??
          LrcStorage.readPreferences(cid) ??
          const LyricsPreferences();
      // offsetMs 字段只存 LRC 偏移；切回本地 LRC 时不传 subtitleId/Lan 方便来回切换
      final next = source == LyricsSourceKind.subtitle
          ? base.copyWith(
              source: source,
              subtitleId: track?.id,
              subtitleLan: track?.lan,
              offsetMs: _lrcOffsetMs,
            )
          : base.copyWith(source: source, offsetMs: _lrcOffsetMs);
      _prefs = next;
      unawaited(LrcStorage.savePreferences(cid, next));
    }

    if (source == LyricsSourceKind.lrc) {
      final localLines = _lrcLines ?? const <LyricLine>[];
      lines.assignAll(localLines);
      status.value = localLines.isNotEmpty
          ? LyricsLoadStatus.ready
          : LyricsLoadStatus.empty;
      lyricsRevision.value++;
      _refreshActiveIndex(forcePositionRead: true);
      return;
    }

    if (source == LyricsSourceKind.subtitle && track != null) {
      await _loadSubtitleBody(track, forceRefresh: forceRefreshBody);
      return;
    }

    lines.clear();
    activeIndex.value = -1;
    status.value = LyricsLoadStatus.empty;
    lyricsRevision.value++;
  }

  Future<void> _loadSubtitleBody(
    LyricSubtitleTrack track, {
    bool forceRefresh = false,
  }) async {
    final req = ++_bodyRequestSeq;
    final gen = _loadGeneration;
    final cid = audio.currentCidForLyrics;
    final cacheKey = '${track.id ?? ''}|${track.lan}|${track.url}';
    final cached = forceRefresh ? null : _subtitleLinesCache[cacheKey];

    if (cached != null) {
      lines.assignAll(cached);
      status.value = cached.isNotEmpty
          ? LyricsLoadStatus.ready
          : LyricsLoadStatus.empty;
      lyricsRevision.value++;
      _refreshActiveIndex(forcePositionRead: true);
      return;
    }

    // 字幕磁盘缓存（14 天 TTL）：命中直接秒出，不显示 loading
    if (!forceRefresh && cid > 0) {
      final diskCached = await SubtitleCacheStore.read(cid, track.lan);
      if (diskCached != null && diskCached.isNotEmpty) {
        if (req != _bodyRequestSeq ||
            gen != _loadGeneration ||
            currentSource.value != LyricsSourceKind.subtitle) {
          return;
        }
        _subtitleLinesCache[cacheKey] = diskCached;
        lines.assignAll(diskCached);
        status.value = LyricsLoadStatus.ready;
        lyricsRevision.value++;
        _refreshActiveIndex(forcePositionRead: true);
        return;
      }
    }

    _bodyCancelToken?.cancel();
    final token = CancelToken();
    _bodyCancelToken = token;
    status.value = LyricsLoadStatus.loading;
    lines.clear();
    activeIndex.value = -1;

    List<dynamic>? body;
    try {
      body = await VideoHttp.fetchSubtitleBody(
        track.url,
        cancelToken: token,
      );
    } catch (_) {
      if (token.isCancelled ||
          req != _bodyRequestSeq ||
          gen != _loadGeneration) {
        return;
      }
      status.value = LyricsLoadStatus.error;
      return;
    }

    if (token.isCancelled ||
        req != _bodyRequestSeq ||
        gen != _loadGeneration ||
        currentSource.value != LyricsSourceKind.subtitle) {
      return;
    }

    final parsed = LyricParser.fromSubtitleBody(body);
    _subtitleLinesCache[cacheKey] = parsed;
    if (parsed.isNotEmpty && cid > 0) {
      unawaited(SubtitleCacheStore.write(cid, track.lan, parsed));
    }
    lines.assignAll(parsed);
    status.value = parsed.isNotEmpty
        ? LyricsLoadStatus.ready
        : LyricsLoadStatus.empty;
    lyricsRevision.value++;
    _refreshActiveIndex(forcePositionRead: true);
  }

  Future<void> selectLrcSource() async {
    if (!hasLocalLrc.value) return;
    if (_lrcLines == null) {
      await _loadLocalLrcIfPresent(audio.currentCidForLyrics, _loadGeneration);
    }
    if (!hasLocalLrc.value || _lrcLines == null) {
      await ensureLoaded(force: true);
      return;
    }
    await _applySource(LyricsSourceKind.lrc, persist: true);
  }

  Future<void> selectSubtitleTrack(LyricSubtitleTrack track) async {
    await _applySource(LyricsSourceKind.subtitle, track: track, persist: true);
  }

  /// 导入或替换当前分 P 的本地 LRC。
  Future<void> importLrc() async {
    if (_importingLrc || !_isAndroidUgc()) return;
    _importingLrc = true;
    final targetCid = audio.currentCidForLyrics;
    try {
      final result = await FilePicker.pickFile(
        type: FileType.custom,
        // Android SAF 对 .lrc 的 MIME 映射不稳定，加上 txt 后仍由下方严格校验扩展名
        allowedExtensions: const ['lrc', 'txt'],
      );
      if (result == null) return;
      if (result.extension?.toLowerCase() != 'lrc') {
        SmartDialog.showToast('请选择 .lrc 后缀的歌词文件');
        return;
      }

      final bytes = await result.readAsBytes();
      final text = LyricParser.decodeLrcUtf8(bytes);
      if (text == null) {
        SmartDialog.showToast('LRC 文件不是 UTF-8 编码，请转换编码后重试');
        return;
      }
      final parsed = LyricParser.parseLrc(text);
      if (parsed.isEmpty) {
        SmartDialog.showToast('未识别到有效的 LRC 歌词时间轴');
        return;
      }

      final saved = await LrcStorage.saveLrc(targetCid, utf8.encode(text));
      if (!saved) {
        SmartDialog.showToast('保存 LRC 文件失败');
        return;
      }

      _flushPendingOffset();
      final prev = (targetCid == _loadedCid && _prefs != null)
          ? _prefs!
          : (LrcStorage.readPreferences(targetCid) ??
                const LyricsPreferences());
      final next = prev.copyWith(
        source: LyricsSourceKind.lrc,
        offsetMs: prev.offsetMs,
        lrcFileName: result.name,
      );
      _lrcOffsetMs = prev.offsetMs;
      _cancelOffsetTimerOnly();
      await LrcStorage.savePreferences(targetCid, next);

      // 用户选文件期间若切了分 P，LRC 已按原分 P 保存，但不覆盖当前页面的显示状态
      if (audio.currentCidForLyrics != targetCid) {
        SmartDialog.showToast('已为原分 P 保存 LRC 歌词');
        return;
      }

      _prefs = next;
      _lrcLines = parsed;
      hasLocalLrc.value = true;
      lrcFileName.value = result.name;
      await _applySource(LyricsSourceKind.lrc, persist: false);
      SmartDialog.showToast('已导入 LRC 歌词');
    } catch (_) {
      SmartDialog.showToast('读取 LRC 文件失败');
    } finally {
      _importingLrc = false;
    }
  }

  /// 删除当前分 P 的本地 LRC，回退到字幕（无字幕则为空态），并归零 LRC 偏移。
  Future<void> deleteLrc() async {
    final cid = audio.currentCidForLyrics;
    if (cid <= 0) return;
    await LrcStorage.deleteLrc(cid);
    if (audio.currentCidForLyrics != cid) return;

    _flushPendingOffset();
    _lrcLines = null;
    hasLocalLrc.value = false;
    lrcFileName.value = '';
    _lrcOffsetMs = 0;
    final base = _prefs ?? const LyricsPreferences();
    final next = base.copyWith(
      source: subtitleTracks.isNotEmpty ? LyricsSourceKind.subtitle : null,
      offsetMs: 0,
      lrcFileName: null,
    );
    _prefs = next;
    offsetMs.value = 0;
    await LrcStorage.savePreferences(cid, next);

    if (subtitleTracks.isNotEmpty) {
      final savedTrack = subtitleTracks.firstWhereOrNull(
        (t) => t.matchesSaved(
          savedId: base.subtitleId,
          savedLan: base.subtitleLan,
        ),
      );
      await _applySource(
        LyricsSourceKind.subtitle,
        track: savedTrack ?? subtitleTracks.first,
        persist: false,
      );
    } else {
      currentSource.value = null;
      lines.clear();
      activeIndex.value = -1;
      status.value = LyricsLoadStatus.empty;
      lyricsRevision.value++;
    }
    SmartDialog.showToast('已删除本地 LRC');
  }

  void setOffsetMs(int value) {
    final next = LyricParser.clampOffsetMs(value);
    if (next == offsetMs.value) return;
    final cid = audio.currentCidForLyrics;
    final kind = currentSource.value;
    if (kind == LyricsSourceKind.lrc) {
      offsetMs.value = next;
      _lrcOffsetMs = next;
      _prefs = (_prefs ?? const LyricsPreferences()).copyWith(offsetMs: next);
      final snapshot = _prefs!;
      _scheduleOffsetWrite(
        () => LrcStorage.savePreferences(cid, snapshot),
      );
    } else if (kind == LyricsSourceKind.subtitle) {
      final track = selectedTrack.value;
      if (track == null) return;
      offsetMs.value = next;
      final key = 'sub_${track.lan}';
      // 250ms 防抖写盘（Hive put 同时更新内存）；切来源会先 flush 故立即可读
      _scheduleOffsetWrite(
        () => LrcStorage.saveTrackOffset(cid, key, next),
      );
    } else {
      // 无来源时仅更新显示值，不写持久化
      offsetMs.value = next;
      return;
    }
    _refreshActiveIndex(forcePositionRead: true);
  }

  void adjustOffset(int deltaMs) => setOffsetMs(offsetMs.value + deltaMs);

  void resetOffset() => setOffsetMs(0);

  /// 偏移随当前来源生效：本地 LRC 与各字幕轨各自保存、互不叠加。
  int get _effectiveOffsetMs => offsetMs.value;

  void seekToLine(LyricLine line) {
    final targetMs = LyricParser.seekPositionForLine(
      line.startMs,
      _effectiveOffsetMs,
    );
    _syncPositionAnchor(targetMs);
    _refreshActiveIndex();
    unawaited(audio.onSeek(Duration(milliseconds: targetMs)));
  }

  void retry() {
    final cid = audio.currentCidForLyrics;
    if (cid <= 0) return;
    // 重试时若本地 LRC 缺失或字幕上次失败，重新拉取对应部分并跳过磁盘缓存
    final forceTracks = status.value == LyricsLoadStatus.error;
    if (forceTracks) {
      _tracksByCid.remove(cid);
      _tracksFetchFailedForCid.remove(cid);
    }
    final track = selectedTrack.value;
    if (currentSource.value == LyricsSourceKind.subtitle && track != null) {
      _subtitleLinesCache.remove('${track.id ?? ''}|${track.lan}|${track.url}');
    }
    unawaited(ensureLoaded(force: true));
  }

  void _onPosition(Duration position) {
    isPlaying.value = audio.player?.state.playing ?? false;
    _syncPositionAnchor(position.inMilliseconds);
    _refreshActiveIndex(allowHysteresis: true);
  }

  void _refreshActiveIndex({
    bool forcePositionRead = false,
    bool allowHysteresis = false,
  }) {
    if (forcePositionRead) {
      _syncPositionAnchor(
        audio.player?.state.position.inMilliseconds ?? _lastPositionMs,
      );
    }
    if (lines.isEmpty) {
      if (activeIndex.value != -1) activeIndex.value = -1;
      return;
    }
    final next = allowHysteresis
        ? LyricParser.stableActiveIndexFor(
            lines,
            _lastPositionMs,
            offsetMs: _effectiveOffsetMs,
            previousIndex: activeIndex.value,
          )
        : LyricParser.activeIndexFor(
            lines,
            _lastPositionMs,
            offsetMs: _effectiveOffsetMs,
          );
    if (next != activeIndex.value) activeIndex.value = next;
  }

  void _scheduleOffsetWrite(void Function() write) {
    _offsetPersistTimer?.cancel();
    _pendingOffsetWrite = write;
    _offsetPersistTimer = Timer(
      const Duration(milliseconds: 250),
      _flushPendingOffset,
    );
  }

  void _cancelOffsetTimerOnly() {
    _offsetPersistTimer?.cancel();
    _offsetPersistTimer = null;
    _pendingOffsetWrite = null;
  }

  void _flushPendingOffset() {
    _offsetPersistTimer?.cancel();
    _offsetPersistTimer = null;
    final pending = _pendingOffsetWrite;
    _pendingOffsetWrite = null;
    pending?.call();
  }

  void dispose() {
    _flushPendingOffset();
    _positionClock.stop();
    karaokePosition.dispose();
    audio.removePositionListener(_onPosition);
    audio.removePlayingListener(_onPlaying);
    unawaited(_mediaSub?.cancel());
    _bodyCancelToken?.cancel();
  }
}
