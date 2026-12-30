// 听视频音效预设挂载管理：为每个 Player 维护一组带 label 的 lavfi af 滤镜。
// 切换时先清理旧 label 再按顺序挂载新滤镜，任一步失败立即回滚本次新增并返回 false；
// playbackRestart 后做幂等同步，保证重建滤镜图后与当前预设一致。
import 'dart:async';

import 'package:PiliPlus/models/common/audio_dsp_preset.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

abstract final class AudioDsp {
  static final _states = Expando<_AudioDspState>();

  static Future<bool> apply(Player? player, AudioDspPreset preset) {
    if (player == null || player.disposed) return Future.value(false);
    return (_states[player] ??= _AudioDspState(player)).apply(preset);
  }
}

class _AudioDspState {
  _AudioDspState(this.player) {
    player.playbackRestart.listen((_) {
      if (_preset == AudioDspPreset.off) return;
      unawaited(
        _enqueue(_applyCurrent).catchError((Object error) {
          debugPrint('AudioDsp restart apply error: $error');
        }),
      );
    });
  }

  final Player player;
  AudioDspPreset _preset = AudioDspPreset.off;
  Future<void> _queue = Future.value();

  Future<void> _enqueue(Future<void> Function() action) {
    final prev = _queue;
    return _queue = () async {
      try {
        await prev;
      } catch (_) {}
      if (player.disposed) return;
      await action();
    }();
  }

  Future<bool> apply(AudioDspPreset preset) {
    final completer = Completer<bool>();
    _enqueue(() async {
      final prev = _preset;
      _preset = preset;
      try {
        final ok = await _applyCurrent();
        if (!ok && prev != preset) {
          // 失败回滚到切换前的预设（若也能成功）
          _preset = prev;
          await _applyCurrent();
        }
        completer.complete(ok);
      } catch (e) {
        debugPrint('AudioDsp apply error: $e');
        completer.complete(false);
      }
    }).then((_) {
      if (!completer.isCompleted) completer.complete(false);
    });
    return completer.future;
  }

  Future<bool> _applyCurrent() async {
    // 清理可能残留的旧 label（忽略未挂载时的错误码）
    for (final label in AudioDspPreset.allLabels) {
      await player.commandWithResult(['af', 'remove', label]);
    }
    final target = _preset;
    if (target == AudioDspPreset.off || target.filters.isEmpty) return true;

    final added = <String>[];
    for (final spec in target.filters) {
      final label = spec.split(':').first;
      final res = await player.commandWithResult(['af', 'add', spec]);
      if (res < 0) {
        debugPrint('AudioDsp add failed ($label): $res');
        for (final addedLabel in added.reversed) {
          await player.commandWithResult(['af', 'remove', addedLabel]);
        }
        return false;
      }
      added.add(label);
    }
    return true;
  }
}
