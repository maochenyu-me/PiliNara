import 'dart:async';
import 'dart:io' show Platform;

import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/common/widgets/dialog/simple_dialog_option.dart';
import 'package:PiliPlus/grpc/audio.dart';
import 'package:PiliPlus/grpc/bilibili/app/listener/v1.pb.dart'
    show
        DetailItem,
        PlayURLResp,
        PlaylistSource,
        PlayInfo,
        ThumbUpReq_ThumbType,
        ListOrder,
        DashItem,
        ResponseUrl;
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/audio_dsp_preset.dart';
import 'package:PiliPlus/models/common/audio_normalization.dart';
import 'package:PiliPlus/models/video/play/url.dart' as http_model show Volume;
import 'package:PiliPlus/pages/common/common_intro_controller.dart'
    show FavMixin;
import 'package:PiliPlus/pages/dynamics_repost/view.dart';
import 'package:PiliPlus/pages/main_reply/view.dart';
import 'package:PiliPlus/pages/sponsor_block/block_mixin.dart';
import 'package:PiliPlus/pages/video/controller.dart';
import 'package:PiliPlus/pages/video/introduction/ugc/widgets/triple_mixin.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_repeat.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/services/service_locator.dart';
import 'package:PiliPlus/services/shutdown_timer_service.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/android/android_helper.dart';
import 'package:PiliPlus/utils/audio/ab_loop_policy.dart';
import 'package:PiliPlus/utils/audio/audio_dsp.dart';
import 'package:PiliPlus/utils/audio/sleep_fade_policy.dart';
import 'package:PiliPlus/utils/mono_audio.dart';
import 'package:PiliPlus/utils/connectivity_utils.dart';
import 'package:PiliPlus/utils/extension/iterable_ext.dart';
import 'package:PiliPlus/utils/extension/num_ext.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/share_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:fixnum/fixnum.dart' show Int64;
import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

class AudioController extends GetxController
    with
        GetTickerProviderStateMixin,
        TripleMixin,
        FavMixin,
        BlockConfigMixin,
        BlockMixin,
        AudioNormalizationMixin {
  late Int64 id;
  late Int64 oid;
  late List<Int64> subId;
  late int itemType;
  Int64? extraId;
  late final PlaylistSource from;
  late final String heroTag;
  @override
  late final bool isUgc = itemType == 1;

  final audioItem = Rxn<DetailItem>();

  bool _hasInit = false;
  @override
  Player? player;
  late int cacheAudioQa;

  late bool isDragging = false;
  final RxInt position = RxInt(0);
  final RxInt duration = RxInt(0);

  // 歌词功能：当前媒体标识（aid:cid:itemType），切歌 / 切分 P 时刷新歌词页
  final RxString lyricMediaKey = ''.obs;
  final Set<void Function(Duration)> _positionListeners = {};
  // 歌词功能（KTV 模式）：播放/暂停状态回调，用于驱动扫色时钟启停
  final Set<void Function(bool)> _playingListeners = {};

  // 听视频单耳模式（立体声合单声道）：全局设置，默认关闭，仅作用于本页播放器
  late final RxBool monoAudioEnabled = Pref.monoAudioEnabled.obs;

  // 听视频 A-B 循环：当前曲目/分 P 内有效，切歌/切分 P 自动清空
  final Rx<AbLoopState> abLoop = const AbLoopState().obs;
  int _abLoopSeekCooldownUntilMs = 0;

  // 听视频音效预设：全局记忆，默认原声直出，仅作用于 AudioPage 播放器
  final Rx<AudioDspPreset> audioDspPreset =
      AudioDspPreset.fromStorageKey(Pref.audioDspPreset).obs;

  // 听视频睡眠定时柔和淡出：独立于视频页的退出 APP 定时，结束前渐弱音量后暂停并恢复音量
  late final RxInt sleepFadeSeconds = SleepFadePolicy.normalizeFadeSeconds(
    Pref.audioSleepFadeSec,
  ).obs;
  final RxBool sleepTimerActive = false.obs;
  final RxInt sleepRemainingSeconds = 0.obs;
  final RxBool sleepAfterCurrent = false.obs;
  Timer? _sleepTimer;
  final Stopwatch _sleepClock = Stopwatch()..start();
  int _sleepStartMs = 0;
  int _sleepTotalMs = 0;
  bool _sleepAoVolumeDirty = false;
  bool _aoVolumeWriting = false;

  // 听视频音效预设：切换实时生效并持久化；失败回滚滤镜并提示
  Future<void> setAudioDspPreset(AudioDspPreset preset) async {
    if (audioDspPreset.value == preset) return;
    final ok = await AudioDsp.apply(player, preset);
    if (!ok) {
      SmartDialog.showToast('当前音频内核不支持该音效所需的音频滤镜');
      return;
    }
    audioDspPreset.value = preset;
    GStorage.setting.put(SettingBoxKey.audioDspPreset, preset.storageKey);
  }

  void setSleepFadeSeconds(int seconds) {
    final next = SleepFadePolicy.normalizeFadeSeconds(seconds);
    if (sleepFadeSeconds.value == next) return;
    sleepFadeSeconds.value = next;
    GStorage.setting.put(SettingBoxKey.audioSleepFadeSec, next);
  }

  // 设置倒计时睡眠定时（跨曲目继续有效）
  void startSleepTimerMinutes(int minutes) {
    if (minutes <= 0) return;
    final wasActive = sleepTimerActive.value || sleepAfterCurrent.value;
    _stopSleepTimersOnly();
    _restoreAoVolume();
    sleepAfterCurrent.value = false;
    _sleepTotalMs = minutes * 60 * 1000;
    _sleepStartMs = _sleepClock.elapsedMilliseconds;
    sleepRemainingSeconds.value = minutes * 60;
    sleepTimerActive.value = true;
    _sleepTimer = Timer.periodic(
      const Duration(milliseconds: 200),
      (_) => _tickSleepTimer(),
    );
    if (!wasActive) {
      SmartDialog.showToast('$minutes 分钟后渐弱暂停（最后 ${sleepFadeSeconds.value}s 淡出）');
    } else {
      SmartDialog.showToast('已调整为 $minutes 分钟后渐弱暂停');
    }
  }

  // 播完当前条目后柔和暂停（切歌前当前曲结束时不走播放模式推进）
  void startSleepAfterCurrent() {
    _stopSleepTimersOnly();
    _restoreAoVolume();
    sleepAfterCurrent.value = true;
    sleepTimerActive.value = true;
    sleepRemainingSeconds.value = 0;
    SmartDialog.showToast('已设置播完当前内容后暂停');
  }

  void cancelSleepTimer({bool silent = false}) {
    final wasActive = sleepTimerActive.value || sleepAfterCurrent.value;
    _stopSleepTimersOnly();
    _restoreAoVolume();
    if (!silent && wasActive) {
      SmartDialog.showToast('已取消定时关闭');
    }
  }

  void _stopSleepTimersOnly() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    sleepTimerActive.value = false;
    sleepAfterCurrent.value = false;
    sleepRemainingSeconds.value = 0;
  }

  void _tickSleepTimer() {
    if (!sleepTimerActive.value || sleepAfterCurrent.value) return;
    final elapsed = _sleepClock.elapsedMilliseconds - _sleepStartMs;
    final remaining = _sleepTotalMs - elapsed;
    sleepRemainingSeconds.value = remaining <= 0
        ? 0
        : (remaining / 1000).ceil();
    if (remaining <= 0) {
      unawaited(_finishSleepTimer());
      return;
    }
    final fadeMs = sleepFadeSeconds.value * 1000;
    final window = SleepFadePolicy.resolveFadeWindowMs(remaining, fadeMs);
    if (window > 0 && remaining <= fadeMs) {
      final fadeElapsed = SleepFadePolicy.fadeElapsedMs(
        remainingMs: remaining,
        configuredFadeMs: fadeMs,
      );
      final factor = SleepFadePolicy.fadeFactor(fadeElapsed, window);
      _applyAoVolumeFactor(factor);
    }
  }

  Future<void> _finishSleepTimer() async {
    _stopSleepTimersOnly();
    try {
      await onPause();
    } catch (_) {}
    _restoreAoVolume();
    SmartDialog.showToast('定时结束，已轻柔暂停播放');
  }

  void _applyAoVolumeFactor(double factor) {
    final p = player;
    if (p == null || p.disposed) return;
    final clamped = factor.clamp(0.0, 1.0);
    _sleepAoVolumeDirty = clamped < 0.999;
    if (_aoVolumeWriting) return;
    _aoVolumeWriting = true;
    final value = (clamped * 100).toStringAsFixed(3);
    unawaited(
      p
          .commandWithResult(['set_property', 'ao-volume', value])
          .then<void>(
            (_) => _aoVolumeWriting = false,
            onError: (_) => _aoVolumeWriting = false,
          ),
    );
  }

  void _restoreAoVolume() {
    _sleepAoVolumeDirty = false;
    final p = player;
    if (p == null || p.disposed) return;
    unawaited(
      p.commandWithResult(['set_property', 'ao-volume', '100']).then<void>(
        (_) {},
        onError: (_) {},
      ),
    );
  }

  /// 歌词功能：当前 cid（多 P 时取当前分 P 的 subId）
  int get currentCidForLyrics =>
      subId.isNotEmpty ? subId.first.toInt() : oid.toInt();

  /// 歌词功能：当前条目类型（1 为 UGC 视频，3 为纯音频）
  int get currentItemTypeForLyrics => itemType;

  /// 歌词功能：注册亚秒级原始播放进度回调
  void addPositionListener(void Function(Duration) listener) =>
      _positionListeners.add(listener);

  void removePositionListener(void Function(Duration) listener) =>
      _positionListeners.remove(listener);

  // 歌词功能（KTV 模式）：注册播放/暂停状态回调
  void addPlayingListener(void Function(bool) listener) =>
      _playingListeners.add(listener);

  void removePlayingListener(void Function(bool) listener) =>
      _playingListeners.remove(listener);

  void _syncLyricMediaKey() {
    final next = '${oid.toInt()}:$currentCidForLyrics:$itemType';
    if (next == lyricMediaKey.value) return;
    lyricMediaKey.value = next;
    // A-B 循环只对当前曲目/分 P 生效：切歌或切分 P 清空区间
    if (abLoop.value.hasAnyPoint) {
      abLoop.value = const AbLoopState();
      _abLoopSeekCooldownUntilMs = 0;
    }
  }

  // 听视频单耳模式：实时挂载/移除 mpv 混单声道滤镜，成功后才持久化设置
  Future<void> setMonoAudioEnabled(bool value) async {
    if (monoAudioEnabled.value == value) return;
    final ok = await MonoAudio.setEnabled(player, value);
    if (!ok) {
      SmartDialog.showToast(
        value ? '当前音频内核不支持开启单耳模式，请重试' : '关闭单耳模式失败，请重试',
      );
      return;
    }
    monoAudioEnabled.value = value;
    GStorage.setting.put(SettingBoxKey.monoAudioEnabled, value);
  }

  ({int posMs, int durMs}) _readAbLoopPosition() {
    final state = player?.state;
    return (
      posMs: state?.position.inMilliseconds ?? position.value * 1000,
      durMs: state?.duration.inMilliseconds ?? duration.value * 1000,
    );
  }

  // 听视频 A-B 循环：以当前位置设置 A 点（原 B 点跨度不足则清除 B）
  void setAbLoopPointA() {
    final (:posMs, :durMs) = _readAbLoopPosition();
    final prev = abLoop.value;
    final next = AbLoopPolicy.setPointA(prev, posMs, durMs);
    abLoop.value = next;
    _abLoopSeekCooldownUntilMs = DateTime.now().millisecondsSinceEpoch + 400;
    final note =
        prev.pointBMs != null && next.pointBMs == null ? '，原 B 点已清除' : '';
    SmartDialog.showToast(
      '已设置 A 点 ${AbLoopPolicy.formatTimeMs(next.pointAMs!)}$note',
    );
  }

  // 听视频 A-B 循环：以当前位置设置 B 点，区间有效时立即跳到 A 点开始循环
  void setAbLoopPointB() {
    final (:posMs, :durMs) = _readAbLoopPosition();
    final prev = abLoop.value;
    final next = AbLoopPolicy.setPointB(prev, posMs, durMs);
    if (next == prev) {
      SmartDialog.showToast('区间太短，A、B 点至少间隔 0.5 秒');
      return;
    }
    abLoop.value = next;
    if (next.isActive) {
      _abLoopSeekCooldownUntilMs = DateTime.now().millisecondsSinceEpoch + 800;
      onSeek(Duration(milliseconds: next.pointAMs!));
      SmartDialog.showToast(
        '已开启 A-B 循环：${AbLoopPolicy.formatSummary(next)}',
      );
    }
  }

  void clearAbLoop() {
    if (!abLoop.value.hasAnyPoint) return;
    abLoop.value = const AbLoopState();
    _abLoopSeekCooldownUntilMs = 0;
    SmartDialog.showToast('已关闭 A-B 循环');
  }

  late final AnimationController animController;

  List<StreamSubscription>? _subscriptions;

  int? index;
  List<DetailItem>? playlist;

  late double speed = 1.0;

  void setSpeed(double value) {
    if (player case final player?) {
      speed = value;
      player.setRate(value);
      _updatePlaybackState();
    }
  }

  late final Rx<PlayRepeat> playMode = Pref.audioPlayMode.obs;

  @override
  late final isLogin = Accounts.main.isLogin;

  Duration? _start;
  VideoDetailController? _videoDetailController;

  String? _prev;
  String? _next;
  bool get reachStart => _prev == null;

  ListOrder order = ListOrder.ORDER_NORMAL;

  double? _lastVolume;
  late final RxDouble desktopVolume = RxDouble(Pref.desktopVolume);

  Timer? _statusTimer;

  void _startStatusTimer() {
    _statusTimer?.cancel();
    _statusTimer = Timer(
      const Duration(milliseconds: 500),
      _updatePlaybackState,
    );
  }

  void _stopStatusTimer() {
    _statusTimer?.cancel();
    _statusTimer = null;
  }

  void toggleVolume() {
    if (_lastVolume == null) {
      _lastVolume = desktopVolume.value;
      setVolume(0, clearLastVolme: false);
    } else {
      setVolume(_lastVolume!);
    }
  }

  void setVolume(double volume, {bool clearLastVolme = true}) {
    if (clearLastVolme) {
      _lastVolume = null;
    }
    desktopVolume.value = volume;
    setVolumeCapped(player, volume);
  }

  void syncVolume([_]) {
    final volume = desktopVolume.value;
    final videoController = PlPlayerController.instance;
    if (videoController != null) {
      videoController.volume.value = volume;
      videoController.setVolumeCapped(videoController.videoPlayerController, volume);
    }
    GStorage.setting.put(SettingBoxKey.desktopVolume, volume.toPrecision(3));
  }

  @override
  void onInit() {
    super.onInit();
    final args = Get.arguments;
    oid = Int64(args['oid']);
    final id = args['id'];
    this.id = id != null ? Int64(id) : oid;
    subId = (args['subId'] as List<int>?)?.map(Int64.new).toList() ?? [oid];
    itemType = args['itemType'];
    _syncLyricMediaKey();
    from = args['from'];
    heroTag = args['heroTag'];
    _start = args['start'];
    // 首次进入听视频是否自动播放（视频详情页传入原视频实时播放状态，其余入口默认 true）
    final bool initialAutoPlay = args['autoPlay'] as bool? ?? true;
    final int? extraId = args['extraId'];
    if (extraId != null) {
      this.extraId = Int64(extraId);
    }
    if (args['heroTag'] case String heroTag) {
      try {
        _videoDetailController = Get.find<VideoDetailController>(tag: heroTag);
      } catch (_) {}
    }

    _queryPlayList(isInit: true);

    final String? audioUrl = args['audioUrl'];
    final hasAudioUrl = audioUrl != null;
    if (hasAudioUrl) {
      _querySponsorBlock();
      _onOpenMedia(
        audioUrl,
        ua: BrowserUa.pc,
        referer: HttpString.baseUrl,
        volume: _videoDetailController?.volume,
        autoPlay: initialAutoPlay,
      );
    }
    ConnectivityUtils.isWiFi.then((isWiFi) {
      cacheAudioQa = isWiFi ? Pref.defaultAudioQa : Pref.defaultAudioQaCellular;
      if (!hasAudioUrl) {
        _queryPlayUrl(autoPlay: initialAutoPlay);
      }
    });
    videoPlayerServiceHandler
      ?..onPlay = onPlay
      ..onPause = onPause
      ..onSeek = onSeek
      ..onSkipToNext = playNext
      ..onSkipToPrevious = playPrev
      ..isPlaying = (() => player?.state.playing ?? false)
      ..hasEpisodes = (() => playlist != null && playlist!.length > 1);

    animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );

    if (shutdownTimerService.isActive) {
      shutdownTimerService
        ..onPause = onPause
        ..isPlaying = isPlaying;
    }
  }

  bool isPlaying() {
    return player?.state.playing ?? false;
  }

  Future<void>? onPlay() async {
    if (player == null) return;
    // 睡眠淡出期间手动暂停再继续时，先恢复输出音量避免小声
    if (_sleepAoVolumeDirty) _restoreAoVolume();
    await player?.play();
    await audioSessionHandler?.setActive(true);
  }

  Future<void>? onPause() async {
    if (player == null) return;
    await player?.pause();
    await audioSessionHandler?.setActive(false);
  }

  Future<void>? playOrPause() {
    if (player == null) return null;
    if (player!.state.playing) {
      return onPause();
    } else {
      return onPlay();
    }
  }

  Future<void>? onSeek(Duration duration) {
    if (kDebugMode) debugPrint('AudioController: onSeek to $duration');
    _videoDetailController?.syncPositionFromAudio(duration);
    _updatePlaybackState(position: duration);
    return player?.seek(duration);
  }

  void _updateCurrItem(DetailItem item) {
    audioItem.value = item;
    hasLike.value = item.stat.hasLike_7;
    coinNum.value = item.stat.hasCoin_8 ? 2 : 0;
    hasFav.value = item.stat.hasFav;
    videoPlayerServiceHandler?.onVideoDetailChange(
      item,
      (subId.firstOrNull ?? oid).toInt(),
      heroTag,
    );
  }

  Future<void> _queryPlayList({
    bool isInit = false,
    bool isLoadPrev = false,
    bool isLoadNext = false,
  }) async {
    final res = await AudioGrpc.audioPlayList(
      id: id,
      oid: isInit ? oid : null,
      subId: isInit ? subId : null,
      itemType: isInit ? itemType : null,
      from: isInit ? from : null,
      next: isLoadPrev
          ? _prev
          : isLoadNext
          ? _next
          : null,
      extraId: extraId,
      order: order,
    );
    if (res case Success(:final response)) {
      if (isInit) {
        late final paginationReply = response.paginationReply;
        _prev = response.reachStart ? null : paginationReply.prev;
        _next = response.reachEnd ? null : paginationReply.next;
        final index = response.list.indexWhere((e) => e.item.oid == oid);
        if (index != -1) {
          this.index = index;
          playlist = response.list;
          _updateCurrItem(response.list[index]);
          if (response.list.length > 1) {
            _updatePlaybackState();
          }
        }
      } else if (isLoadPrev) {
        _prev = response.reachStart ? null : response.paginationReply.prev;
        if (response.list.isNotEmpty) {
          index += response.list.length;
          playlist?.insertAll(0, response.list);
        }
      } else if (isLoadNext) {
        _next = response.reachEnd ? null : response.paginationReply.next;
        if (response.list.isNotEmpty) {
          playlist?.addAll(response.list);
        }
      }
    } else {
      res.toast();
    }
  }

  @pragma('vm:notify-debugger-on-exception')
  void _querySponsorBlock() {
    if (isUgc && enableSponsorBlock) {
      try {
        final bvid = IdUtils.av2bv(oid.toInt());
        final cid = subId.first.toInt();
        querySponsorBlock(bvid: bvid, cid: cid);
      } catch (_) {}
    }
  }

  Future<bool> _queryPlayUrl({bool? autoPlay}) async {
    _querySponsorBlock();
    final res = await AudioGrpc.audioPlayUrl(
      itemType: itemType,
      oid: oid,
      subId: subId,
    );
    if (res case Success(:final response)) {
      _onPlay(response, autoPlay: autoPlay ?? true);
      return true;
    } else {
      res.toast();
      return false;
    }
  }

  void _onPlay(PlayURLResp data, {bool autoPlay = true}) {
    final PlayInfo? playInfo = data.playerInfo.values.firstOrNull;
    if (playInfo != null) {
      http_model.Volume? volume;
      if (playInfo.hasVolume()) {
        final volumeInfo = playInfo.volume;
        volume = http_model.Volume(
          measuredI: volumeInfo.measuredI,
          measuredLra: volumeInfo.measuredLra,
          measuredTp: volumeInfo.measuredTp,
          measuredThreshold: volumeInfo.measuredThreshold,
          targetOffset: volumeInfo.targetOffset,
          targetI: volumeInfo.targetI,
          targetTp: volumeInfo.targetTp,
        );
      }
      if (playInfo.hasPlayDash()) {
        final playDash = playInfo.playDash;
        final audios = playDash.audio;
        if (audios.isEmpty) {
          return;
        }
        position.value = autoPlay ? 0 : (_start?.inSeconds ?? 0);
        final audio = audios.findTargetMedia((e) => e.id, cacheAudioQa);
        _onOpenMedia(
          VideoUtils.getCdnUrl(audio.playUrls),
          volume: volume,
          autoPlay: autoPlay,
        );
      } else if (playInfo.hasPlayUrl()) {
        final playUrl = playInfo.playUrl;
        final durls = playUrl.durl;
        if (durls.isEmpty) {
          return;
        }
        final durl = durls.first;
        position.value = autoPlay ? 0 : (_start?.inSeconds ?? 0);
        _onOpenMedia(
          VideoUtils.getCdnUrl(durl.playUrls),
          volume: volume,
          autoPlay: autoPlay,
        );
      }
    }
  }

  Future<void> _onOpenMedia(
    String url, {
    String ua = Constants.userAgentApp,
    String? referer,
    http_model.Volume? volume,
    bool autoPlay = true,
  }) async {
    await _initPlayerIfNeeded();
    if (player == null) return;
    final startMs = _start?.inMilliseconds ?? 0;
    player!.setMediaHeader(
      userAgent: ua,
      // mpv cannot clear referer option
      headers: {'Referer': ?referer},
    );
    await player!.open(
      Media(url, start: _start, extras: audioFilterExtras(volume)),
      play: false,
    );
    if (isClosed || player == null) return;
    if (autoPlay) {
      await onPlay();
    } else {
      // 进入时原视频未在播放：保持暂停、定位到传入起点并同步媒体会话暂停态
      final livePosMs = player!.state.position.inMilliseconds;
      position.value = (livePosMs > 0 ? livePosMs : startMs) ~/ 1000;
      _playerStatus = .paused;
      animController.value = 0;
      _updatePlaybackState();
    }
    _start = null;
  }

  PlayerStatus _playerStatus = .paused;
  void _updatePlaybackState({Duration? position, String? debugLabel}) {
    if (player == null) return;
    videoPlayerServiceHandler?.onUpdateState(
      _playerStatus,
      false,
      false,
      position: position ?? player!.state.position,
      speed: speed,
      debugLabel: debugLabel,
    );
  }

  Future<void> _initPlayerIfNeeded() async {
    if (_hasInit) return;
    _hasInit = true;
    assert(player == null, _subscriptions = null);
    player = await Player.create(
      configuration: PlayerConfiguration(
        options: {
          if (Platform.isAndroid) 'ao': Pref.audioOutput,
          ...Pref.initBuffer(),
        },
      ),
    );
    if (isClosed) {
      player!.dispose();
      player = null;
      return;
    }
    // >100% 的音量走 af 增益+限幅，避免直接放大 mpv volume 导致削波
    await setVolumeCapped(
      player,
      PlatformUtils.isDesktop
          ? desktopVolume.value
          : (Pref.enableAppVolume ? 1.0 : Pref.playerVolume / 100),
    );
    _bindPlayerStreams();
    // 播放器初始化后恢复此前保存的单耳模式与音效预设滤镜
    if (monoAudioEnabled.value) {
      unawaited(MonoAudio.setEnabled(player, true));
    }
    final initPreset = audioDspPreset.value;
    if (initPreset != AudioDspPreset.off) {
      unawaited(
        AudioDsp.apply(player, initPreset).then((ok) {
          if (!ok && !isClosed) {
            audioDspPreset.value = AudioDspPreset.off;
            GStorage.setting.put(
              SettingBoxKey.audioDspPreset,
              AudioDspPreset.off.storageKey,
            );
          }
        }),
      );
    }
  }

  @visibleForTesting
  void attachForTesting({
    required Player testPlayer,
    VideoDetailController? videoDetailController,
  }) {
    _hasInit = true;
    player = testPlayer;
    _videoDetailController = videoDetailController;
    animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _bindPlayerStreams();
  }

  void _bindPlayerStreams() {
    final stream = player!.stream;
    _subscriptions = [
      stream.position.listen((position) {
        // 听视频 A-B 循环：播放到 B 点回跳 A 点（拖动进度条时不触发，带 seek 冷却防重入）
        final ab = abLoop.value;
        if (ab.isActive && !isDragging) {
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          if (nowMs >= _abLoopSeekCooldownUntilMs &&
              ab.shouldLoopBack(position.inMilliseconds)) {
            _abLoopSeekCooldownUntilMs = nowMs + 600;
            unawaited(onSeek(Duration(milliseconds: ab.pointAMs!)));
          }
        }
        // 歌词功能：把原始进度分发给歌词监听器（不受整秒取整影响）
        if (_positionListeners.isNotEmpty) {
          for (final listener in List.of(_positionListeners)) {
            listener(position);
          }
        }
        if (isDragging) return;
        final seconds = position.inSeconds;
        if (seconds != this.position.value) {
          if (seconds == 0 && _playerStatus.isPlaying) {
            _updatePlaybackState(position: position);
          }
          this.position.value = seconds;
          _videoDetailController?.syncPositionFromAudio(position);
        }
      }),
      stream.duration.listen((duration) {
        this.duration.value = duration.inSeconds;
      }),
      stream.playing.listen((playing) {
        // 歌词功能（KTV 模式）：把播放状态分发给卡拉 OK 时钟
        if (_playingListeners.isNotEmpty) {
          for (final listener in List.of(_playingListeners)) {
            listener(playing);
          }
        }
        if (playing) {
          animController.forward();
          _playerStatus = .playing;
          _stopStatusTimer();
          _updatePlaybackState();
        } else {
          animController.reverse();
          _playerStatus = .paused;
          _startStatusTimer();
        }
      }),
      stream.buffering.listen((bool buffering) {
        if (!_playerStatus.isCompleted) {
          _stopStatusTimer();
          _updatePlaybackState();
        }
      }),
      stream.completed.listen((completed) {
        if (completed) {
          // 听视频 A-B 循环：区间靠近片尾播完时回到 A 点继续循环，不走原本推进/结束分支
          final ab = abLoop.value;
          if (ab.isActive && ab.pointAMs != null) {
            _abLoopSeekCooldownUntilMs =
                DateTime.now().millisecondsSinceEpoch + 800;
            final seekFuture = onSeek(Duration(milliseconds: ab.pointAMs!));
            if (seekFuture != null) {
              unawaited(
                seekFuture.then((_) {
                  if (!isClosed && abLoop.value.isActive) onPlay();
                }),
              );
            } else {
              onPlay();
            }
            return;
          }
          // 睡眠定时「播完当前」：不推进下一首，直接暂停并清理定时
          if (sleepAfterCurrent.value) {
            cancelSleepTimer(silent: true);
            unawaited(onPause());
            SmartDialog.showToast('当前内容已播完，已暂停播放');
            return;
          }
          final dur = player?.state.duration;
          if (dur != null && dur > Duration.zero) {
            _videoDetailController?.syncPositionFromAudio(dur);
          }
          _playerStatus = .completed;
          _startStatusTimer();
          if (shutdownTimerService.isWaiting) {
            shutdownTimerService.handleWaiting();
          } else {
            switch (playMode.value) {
              case PlayRepeat.pause:
                break;
              case PlayRepeat.listOrder:
                playNext();
                break;
              case PlayRepeat.singleCycle:
                onPlay();
                break;
              case PlayRepeat.listCycle:
                if (!playNext()) {
                  if (index != null && index != 0 && playlist != null) {
                    playIndex(0);
                  } else {
                    onPlay();
                  }
                }
                break;
              case PlayRepeat.autoPlayRelated:
                break;
            }
          }
        }
      }),
    ];
  }

  @override
  Future<void> actionLikeVideo() async {
    if (!isLogin) {
      SmartDialog.showToast('账号未登录');
      return;
    }
    final newVal = !hasLike.value;
    final res = await AudioGrpc.audioThumbUp(
      oid: oid,
      subId: subId,
      itemType: itemType,
      type: newVal
          ? ThumbUpReq_ThumbType.LIKE
          : ThumbUpReq_ThumbType.CANCEL_LIKE,
    );
    if (res case Success(:final response)) {
      hasLike.value = newVal;
      try {
        audioItem.value!.stat
          ..hasLike_7 = newVal
          ..like += newVal ? 1 : -1;
        audioItem.refresh();
      } catch (_) {}
      SmartDialog.showToast(response.message);
    } else {
      res.toast();
    }
  }

  @override
  Future<void> actionTriple() async {
    if (!isLogin) {
      SmartDialog.showToast('账号未登录');
      return;
    }
    final res = await AudioGrpc.audioTripleLike(
      oid: oid,
      subId: subId,
      itemType: itemType,
    );
    if (res case Success(:final response)) {
      hasLike.value = true;
      if (response.coinOk && !hasCoin) {
        coinNum.value = 2;
        GlobalData().afterCoin(2);
        try {
          audioItem.value!.stat
            ..hasCoin_8 = true
            ..coin += 2;
          audioItem.refresh();
        } catch (_) {}
      }
      hasFav.value = true;
      if (!hasCoin) {
        SmartDialog.showToast('投币失败');
      } else {
        SmartDialog.showToast('三连成功');
      }
    } else {
      res.toast();
    }
  }

  @override
  int get copyright => audioItem.value?.arc.copyright ?? 1;

  @override
  Future<void> onPayCoin(int coin, bool coinWithLike) async {
    final res = await AudioGrpc.audioCoinAdd(
      oid: oid,
      subId: subId,
      itemType: itemType,
      num: coin,
      thumbUp: coinWithLike,
    );
    if (res.isSuccess) {
      final updateLike = !hasLike.value && coinWithLike;
      if (updateLike) {
        hasLike.value = true;
      }
      coinNum.value += coin;
      try {
        final stat = audioItem.value!.stat
          ..hasCoin_8 = true
          ..coin += coin;
        if (updateLike) {
          stat
            ..hasLike_7 = true
            ..like += 1;
        }
        audioItem.refresh();
      } catch (_) {}
      GlobalData().afterCoin(coin);
    } else {
      res.toast();
    }
  }

  @override
  void showFavBottomSheet(BuildContext context, {bool isLongPress = false}) {
    if (!isLogin) {
      SmartDialog.showToast('账号未登录');
      return;
    }
    if (enableQuickFav) {
      if (!isLongPress) {
        actionFavVideo(isQuick: true);
      } else {
        PageUtils.showFavBottomSheet(context: context, ctr: this);
      }
    } else if (!isLongPress) {
      PageUtils.showFavBottomSheet(context: context, ctr: this);
    }
  }

  void showReply() {
    MainReplyPage.toMainReplyPage(
      oid: oid.toInt(),
      replyType: isUgc ? 1 : 14,
      heroTag: heroTag,
    );
  }

  void actionShareVideo(BuildContext context) {
    final audioUrl = isUgc
        ? '${HttpString.baseUrl}/video/${IdUtils.av2bv(oid.toInt())}'
        : '${HttpString.baseUrl}/audio/au$oid';
    showDialog(
      context: context,
      builder: (_) => SimpleDialog(
        clipBehavior: Clip.hardEdge,
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        children: [
          DialogOption(
            child: const Text('复制链接', style: TextStyle(fontSize: 14)),
            onPressed: () {
              Get.back();
              Utils.copyText(audioUrl);
            },
          ),
          DialogOption(
            child: const Text('其它app打开', style: TextStyle(fontSize: 14)),
            onPressed: () {
              Get.back();
              PiliAndroidHelper.openUrl(audioUrl);
            },
          ),
          DialogOption(
            child: const Text('分享视频', style: TextStyle(fontSize: 14)),
            onPressed: () {
              Get.back();
              if (audioItem.value case DetailItem(
                :final arc,
                :final owner,
              )) {
                ShareUtils.shareText(
                  '${arc.title} '
                  'UP主: ${owner.name}'
                  ' - $audioUrl',
                );
              }
            },
          ),
          if (isLogin)
            DialogOption(
              child: const Text('分享至动态', style: TextStyle(fontSize: 14)),
              onPressed: () {
                Get.back();
                if (audioItem.value case DetailItem(
                  :final arc,
                  :final owner,
                )) {
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    builder: (context) => RepostPanel(
                      rid: oid.toInt(),
                      dynType: isUgc ? 8 : 256,
                      pic: arc.cover,
                      title: arc.title,
                      uname: owner.name,
                    ),
                  );
                }
              },
            ),
          if (isUgc && isLogin)
            DialogOption(
              child: const Text('分享至消息', style: TextStyle(fontSize: 14)),
              onPressed: () {
                Get.back();
                if (audioItem.value case DetailItem(
                  :final arc,
                  :final owner,
                )) {
                  try {
                    PageUtils.pmShare(
                      context,
                      content: {
                        "id": oid.toString(),
                        "title": arc.title,
                        "headline": arc.title,
                        "source": 5,
                        "thumb": arc.cover,
                        "author": owner.name,
                        "author_id": owner.mid.toString(),
                      },
                    );
                  } catch (e) {
                    SmartDialog.showToast(e.toString());
                  }
                }
              },
            ),
        ],
      ),
    );
  }

  bool playPrev() {
    if (index != null && playlist != null && player != null) {
      final prev = index! - 1;
      if (prev >= 0) {
        playIndex(prev);
        return true;
      }
    }
    return false;
  }

  bool playNext() {
    if (audioItem.rawValue case DetailItem(:final parts)) {
      if (parts.length > 1) {
        final subId = this.subId.firstOrNull;
        final nextIndex = parts.indexWhere((e) => e.subId == subId) + 1;
        if (nextIndex != 0 && nextIndex < parts.length) {
          final nextPart = parts[nextIndex];
          oid = nextPart.oid;
          this.subId = [nextPart.subId];
          _syncLyricMediaKey();
          _queryPlayUrl().then((res) {
            if (res) {
              _videoDetailController = null;
            }
          });
          return true;
        }
      }
    }
    if (index != null && playlist != null && player != null) {
      final next = index! + 1;
      if (next < playlist!.length) {
        if (next == playlist!.length - 1 && _next != null) {
          _queryPlayList(isLoadNext: true);
        }
        playIndex(next);
        return true;
      }
    }
    return false;
  }

  void playIndex(int index, {List<Int64>? subId}) {
    if (index == this.index && subId == null) return;
    this.index = index;
    final audioItem = playlist![index];
    final item = audioItem.item;
    oid = item.oid;
    this.subId =
        subId ??
        (item.subId.isNotEmpty ? item.subId : [audioItem.parts.first.subId]);
    itemType = item.itemType;
    _syncLyricMediaKey();
    _queryPlayUrl().then((res) {
      if (res) {
        _videoDetailController = null;
        _updateCurrItem(audioItem);
      }
    });
  }

  @override
  (Object, int) get getFavRidType => (oid, isUgc ? 2 : 12);

  @override
  void updateFavCount(int count) {
    try {
      audioItem.value!.stat
        ..hasFav = count > 0
        ..favourite += count;
      audioItem.refresh();
    } catch (_) {}
  }

  Future<void> loadPrev(BuildContext context) async {
    if (_prev == null) return;
    final length = playlist!.length;
    await _queryPlayList(isLoadPrev: true);
    if (length != playlist!.length && context.mounted) {
      (context as Element).markNeedsBuild();
    }
  }

  Future<void> loadNext(BuildContext context) async {
    if (_next == null) return;
    final length = playlist!.length;
    await _queryPlayList(isLoadNext: true);
    if (length != playlist!.length && context.mounted) {
      (context as Element).markNeedsBuild();
    }
  }

  void onChangeOrder(ListOrder value) {
    if (order != value) {
      order = value;
      _queryPlayList(isInit: true);
    }
  }

  @override
  BlockConfigMixin get blockConfig => this;

  @override
  int get currPosInMilliseconds => player?.state.position.inMilliseconds ?? 0;

  @override
  int? get timeLength => player?.state.duration.inMilliseconds ?? 0;

  @override
  Future<void>? seekTo(Duration duration, {bool userInitiated = true}) =>
      onSeek(duration);

  @override
  bool get autoPlay => true;

  @override
  bool get preInitPlayer => true;

  @override
  void onClose() {
    _stopStatusTimer();
    shutdownTimerService
      ..onPause = null
      ..isPlaying = null
      ..reset();
    final handler = videoPlayerServiceHandler;
    if (handler?.onPlay == onPlay) {
      handler!
        ..onPlay = null
        ..onPause = null
        ..onSeek = null
        ..onSkipToNext = null
        ..onSkipToPrevious = null
        ..isPlaying = null
        ..hasEpisodes = null
        ..onVideoDetailDispose(heroTag)
        ..clearIfNeeded();
    }
    _subscriptions?.forEach((e) => e.cancel());
    _subscriptions?.clear();
    _subscriptions = null;
    _positionListeners.clear();
    _playingListeners.clear();
    cancelSleepTimer(silent: true);
    player?.dispose();
    player = null;
    animController.dispose();
    super.onClose();
  }
}

extension on DashItem {
  Iterable<String> get playUrls sync* {
    yield baseUrl;
    yield* backupUrl;
  }
}

extension on ResponseUrl {
  Iterable<String> get playUrls sync* {
    yield url;
    yield* backupUrl;
  }
}
