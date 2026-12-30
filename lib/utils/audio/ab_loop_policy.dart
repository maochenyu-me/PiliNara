// 听视频 A-B 循环纯逻辑（不依赖 Flutter/Hive），规则参考 BiliPai VideoAbLoopPolicy。
// 最小有效跨度 500ms；A/B 都设置才进入循环；切歌/切分 P 由外层重置。
import 'dart:math' as math;

const int minAbLoopSpanMs = 500;

class AbLoopState {
  const AbLoopState({this.pointAMs, this.pointBMs});

  final int? pointAMs;
  final int? pointBMs;

  bool get isActive {
    final a = pointAMs;
    final b = pointBMs;
    return a != null && b != null && b - a >= minAbLoopSpanMs;
  }

  bool get hasAnyPoint => pointAMs != null || pointBMs != null;

  /// 播放位置到达 B 点时回跳 A 点（外层负责拖动中跳过与 seek 防抖）。
  bool shouldLoopBack(int currentPositionMs) =>
      isActive && currentPositionMs >= pointBMs!;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AbLoopState &&
          pointAMs == other.pointAMs &&
          pointBMs == other.pointBMs;

  @override
  int get hashCode => Object.hash(pointAMs, pointBMs);

  @override
  String toString() => 'AbLoopState(pointAMs: $pointAMs, pointBMs: $pointBMs)';
}

abstract final class AbLoopPolicy {
  /// 设置 A 点：夹紧到 [0, duration]；原 B 点若与新 A 点跨度不足 500ms 则清掉 B。
  static AbLoopState setPointA(
    AbLoopState state,
    int positionMs,
    int durationMs,
  ) {
    final clamped = _clampPosition(positionMs, durationMs);
    final nextB =
        state.pointBMs != null && state.pointBMs! - clamped >= minAbLoopSpanMs
        ? state.pointBMs
        : null;
    return AbLoopState(pointAMs: clamped, pointBMs: nextB);
  }

  /// 设置 B 点（A 未设时默认起点 0）：
  /// 若跨度不足 500ms 但当前位置在前且与 A 足够远，则交换；两向都不足 500ms 返回原状态（失败）。
  static AbLoopState setPointB(
    AbLoopState state,
    int positionMs,
    int durationMs,
  ) {
    final clamped = _clampPosition(positionMs, durationMs);
    final start = state.pointAMs ?? 0;
    if (clamped - start >= minAbLoopSpanMs) {
      return AbLoopState(pointAMs: start, pointBMs: clamped);
    }
    if (start - clamped >= minAbLoopSpanMs) {
      return AbLoopState(pointAMs: clamped, pointBMs: start);
    }
    return state;
  }

  static int _clampPosition(int positionMs, int durationMs) {
    final pos = math.max(0, positionMs);
    return durationMs > 0 ? math.min(pos, durationMs) : pos;
  }

  static String formatTimeMs(int ms) {
    final totalSeconds = math.max(0, ms) ~/ 1000;
    final m = totalSeconds ~/ 60;
    final s = totalSeconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  static String formatSummary(AbLoopState state) {
    final a = state.pointAMs;
    final b = state.pointBMs;
    if (a != null && b != null) {
      return '${formatTimeMs(a)} - ${formatTimeMs(b)}';
    }
    if (a != null) return '已设 A ${formatTimeMs(a)}';
    if (b != null) return '已设 B ${formatTimeMs(b)}';
    return '未开启';
  }

  /// 区间循环进度比例：用于进度条上画 A/B 小标记；duration 非法时返回 null。
  static ({double a, double b})? markerFractions(
    AbLoopState state,
    int durationMs,
  ) {
    if (durationMs <= 0) return null;
    final a = state.pointAMs;
    final b = state.pointBMs;
    return (
      a: a != null ? (a / durationMs).clamp(0.0, 1.0) : -1.0,
      b: b != null ? (b / durationMs).clamp(0.0, 1.0) : -1.0,
    );
  }
}
