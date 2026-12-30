// 听视频单耳模式（立体声合单声道）：把 (L+R)/2 同时输出到左右声道，
// 只戴一只耳机时也不会漏掉另一侧的声音。通过 mpv 带 label 的 af 滤镜实现，
// 与 VolumeBoost 一样在 playbackRestart 后自动重挂，切歌不失效。
// ignore_for_file: implementation_imports

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

abstract final class MonoAudio {
  static final _states = Expando<_MonoAudioState>();

  /// 单个 lavfi 滤镜（无逗号，避免 mpv af 列表分隔歧义）。
  static const String panFilterArg =
      '@pilinara_mono:lavfi=[pan=stereo|c0=0.5*c0+0.5*c1|c1=0.5*c0+0.5*c1]';

  static Future<bool> setEnabled(Player? player, bool enabled) {
    if (player == null || player.disposed) return Future.value(false);
    return (_states[player] ??= _MonoAudioState(player)).setEnabled(enabled);
  }
}

class _MonoAudioState {
  _MonoAudioState(this.player) {
    player.playbackRestart.listen((_) {
      unawaited(
        _enqueue(_applyTarget).catchError((Object error) {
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
        completer.complete(await _applyTarget());
      } catch (e) {
        debugPrint('MonoAudio setEnabled error: $e');
        completer.complete(false);
      }
    }).then((_) {
      if (!completer.isCompleted) completer.complete(false);
    });
    return completer.future;
  }

  Future<bool> _applyTarget() async {
    if (!_targetEnabled) {
      if (!_attached) return true;
      final res = await player.commandWithResult(['af', 'remove', '@$_label']);
      if (res < 0) {
        debugPrint('MonoAudio remove failed: $res');
        return false;
      }
      _attached = false;
      return true;
    }
    if (_attached) return true;
    final res = await player.commandWithResult([
      'af',
      'add',
      MonoAudio.panFilterArg,
    ]);
    if (res < 0) {
      debugPrint('MonoAudio add failed: $res');
      _attached = false;
      return false;
    }
    _attached = true;
    return true;
  }
}
