// 听视频单耳模式（立体声合单声道）：通过 mpv 原生 `format` 滤镜把声道布局降为 mono。
// 为什么不用 lavfi 的 `pan`：安卓内置的 libmpv 裁剪了 ffmpeg 滤镜，
// 只编译了 alimiter/anull/aresample/dynaudnorm/equalizer/loudnorm 等少数滤镜，`pan` 不在其中，
// 在安卓上 `lavfi=[pan=...]` 会因 No such filter 失败。原生 `format` 滤镜随 mpv 内置，必定可用。
// 降到 mono 后由 mpv 输出层转换为左右两耳同信号（已实测左右输出一致且包含左右之和）。
// 通过带 label 的 af 条目挂载（同名原地替换），playbackRestart 后幂等同步，切歌不失效。
// ignore_for_file: implementation_imports

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

abstract final class MonoAudio {
  static final _states = Expando<_MonoAudioState>();

  /// 原生 mpv format 滤镜参数（非 lavfi，无需安卓未编译的 pan）。
  static const String monoFilterArg = '@pilinara_mono:format=channels=mono';

  static Future<bool> setEnabled(Player? player, bool enabled) {
    if (player == null || player.disposed) return Future.value(false);
    return (_states[player] ??= _MonoAudioState(player)).setEnabled(enabled);
  }
}

class _MonoAudioState {
  _MonoAudioState(this.player) {
    player.playbackRestart.listen((_) {
      unawaited(
        _enqueue(_sync).catchError((Object error) {
          debugPrint('MonoAudio restart apply error: $error');
        }),
      );
    });
  }

  static const String _label = 'pilinara_mono';

  final Player player;
  Future<void> _queue = Future.value();
  bool _targetEnabled = false;
  bool _attached = false;

  Future<void> _enqueue(Future<void> Function() action) {
    final previous = _queue;
    return _queue = () async {
      try {
        await previous;
      } catch (_) {}
      if (player.disposed) return;
      await action();
    }();
  }

  Future<bool> setEnabled(bool enabled) {
    final completer = Completer<bool>();
    _enqueue(() async {
      _targetEnabled = enabled;
      try {
        completer.complete(await _sync());
      } catch (e) {
        debugPrint('MonoAudio setEnabled error: $e');
        completer.complete(false);
      }
    }).then((_) {
      if (!completer.isCompleted) completer.complete(false);
    });
    return completer.future;
  }

  Future<bool> _sync() async {
    if (player.disposed) return false;
    if (_targetEnabled) {
      // mpv af 以 label 为 key，重复 add 同 label 为原地替换，可安全用于切歌自愈
      final res = await player.commandWithResult([
        'af',
        'add',
        MonoAudio.monoFilterArg,
      ]);
      if (res < 0) {
        debugPrint('MonoAudio add failed: $res');
        return false;
      }
      _attached = true;
      return true;
    }
    if (!_attached) return true;
    final res = await player.commandWithResult(['af', 'remove', '@$_label']);
    if (res < 0) {
      debugPrint('MonoAudio remove failed: $res');
      return false;
    }
    _attached = false;
    return true;
  }
}
