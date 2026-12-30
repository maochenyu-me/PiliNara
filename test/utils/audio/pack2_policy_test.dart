// 第 2 包纯逻辑单测：睡眠定时平方余弦淡出曲线、窗口计算与音效预设定义。
import 'package:PiliPlus/models/common/audio_dsp_preset.dart';
import 'package:PiliPlus/utils/audio/sleep_fade_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SleepFadePolicy', () {
    test('淡出曲线起点为 1、中点为 0.25、终点为 0 且单调不增', () {
      expect(SleepFadePolicy.fadeFactor(0, 10000), 1.0);
      expect(SleepFadePolicy.fadeFactor(5000, 10000), closeTo(0.25, 1e-9));
      expect(SleepFadePolicy.fadeFactor(10000, 10000), 0.0);
      expect(SleepFadePolicy.fadeFactor(10000, 0), 0.0);

      var prev = 1.0;
      for (var ms = 100; ms <= 10000; ms += 100) {
        final v = SleepFadePolicy.fadeFactor(ms, 10000);
        expect(v, lessThanOrEqualTo(prev + 1e-12));
        prev = v;
      }
    });

    test('剩余时间不足配置淡出窗口时按剩余窗口收缩', () {
      expect(SleepFadePolicy.resolveFadeWindowMs(30000, 12000), 12000);
      expect(SleepFadePolicy.resolveFadeWindowMs(5000, 12000), 5000);
      expect(SleepFadePolicy.resolveFadeWindowMs(0, 12000), 0);
      expect(SleepFadePolicy.resolveFadeWindowMs(3000, 0), 0);

      // 配置 12s，剩余 5s -> 已进入淡出 7s（夹紧在窗口 5s 内）
      expect(
        SleepFadePolicy.fadeElapsedMs(
          remainingMs: 5000,
          configuredFadeMs: 12000,
        ),
        5000,
      );
      expect(SleepFadePolicy.normalizeFadeSeconds(1), 3);
      expect(SleepFadePolicy.normalizeFadeSeconds(500), 120);
      expect(SleepFadePolicy.formatRemaining(65), '01:05');
      expect(SleepFadePolicy.formatRemaining(3665), '1:01:05');
    });
  });

  group('AudioDspPreset', () {
    test('存储键往返一致，非法键回退原声直出', () {
      for (final preset in AudioDspPreset.values) {
        expect(
          AudioDspPreset.fromStorageKey(preset.storageKey),
          preset,
        );
      }
      expect(
        AudioDspPreset.fromStorageKey('unknown'),
        AudioDspPreset.off,
      );
      expect(AudioDspPreset.fromStorageKey(null), AudioDspPreset.off);
    });

    test('每条滤镜参数单独成 lavfi、无逗号，且只用 Android 内核已编译的滤镜', () {
      for (final preset in AudioDspPreset.values) {
        if (preset == AudioDspPreset.off) {
          expect(preset.filters, isEmpty);
          continue;
        }
        final labels = <String>{};
        for (final filter in preset.filters) {
          expect(filter, isNot(contains(',')));
          expect(filter, startsWith('@pilinara_dsp_'));
          expect(filter, contains(':lavfi=['));
          final label = filter.split(':').first;
          expect(labels.add(label), true, reason: '$preset 标签重复: $label');
          expect(AudioDspPreset.allLabels, contains(label));
          // 防止引入 Android libmpv 未编译的 pan/highpass/acompressor/bass/treble 等滤镜
          final filterName = AudioDspPreset.filterNameOf(filter);
          expect(
            AudioDspPreset.androidCompiledFilters,
            contains(filterName),
            reason: '$preset 使用了 Android 内核未确认编译的滤镜: $filterName',
          );
        }
        expect(
          labels.length,
          lessThanOrEqualTo(AudioDspPreset.allLabels.length),
        );
      }
    });
  });
}
