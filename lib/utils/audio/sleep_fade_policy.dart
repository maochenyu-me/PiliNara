// 听视频睡眠定时淡出的纯计算策略（参考 BiliPai SleepTimerFadePolicy）。
// 使用平方余弦曲线 0.25*(1+cos(pi*p))^2，贴合人耳对数响度，末段下降更平缓。
import 'dart:math' as math;

abstract final class SleepFadePolicy {
  static const int defaultFadeSeconds = 12;
  static const List<int> fadeSecondPresets = [5, 12, 20, 30];
  static const List<int> minutePresets = [15, 30, 45, 60, 90];

  static int normalizeFadeSeconds(int seconds) => seconds.clamp(3, 120);

  /// 剩余时间内实际执行的淡出窗口毫秒：未开淡出或已到期为 0。
  static int resolveFadeWindowMs(int remainingMs, int configuredFadeMs) {
    if (configuredFadeMs <= 0 || remainingMs <= 0) return 0;
    return math.min(remainingMs, configuredFadeMs);
  }

  /// 已处于淡出阶段的经过毫秒数（超出窗口夹紧到 [0, windowMs]）。
  static int fadeElapsedMs({
    required int remainingMs,
    required int configuredFadeMs,
  }) {
    final window = resolveFadeWindowMs(remainingMs, configuredFadeMs);
    if (window <= 0) return 0;
    return (configuredFadeMs - remainingMs).clamp(0, window);
  }

  /// 淡出音量系数 0..1（起点 1、终点 0、单调不增）。
  static double fadeFactor(int elapsedFadeMs, int totalFadeMs) {
    if (totalFadeMs <= 0) return 0;
    final p = (elapsedFadeMs / totalFadeMs).clamp(0.0, 1.0);
    final cosine = 0.5 * (1.0 + math.cos(math.pi * p));
    final v = cosine * cosine;
    return v.clamp(0.0, 1.0);
  }

  static String formatRemaining(int seconds) {
    final safe = math.max(0, seconds);
    final h = safe ~/ 3600;
    final m = (safe % 3600) ~/ 60;
    final s = safe % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }
}
