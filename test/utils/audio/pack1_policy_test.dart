// 第 1 包纯逻辑单测：A-B 循环状态机、字幕缓存编解码/TTL、单耳滤镜参数。
import 'package:PiliPlus/models/common/lyrics/lyric_line.dart';
import 'package:PiliPlus/utils/audio/ab_loop_policy.dart';
import 'package:PiliPlus/utils/lyrics/subtitle_cache_codec.dart';
import 'package:PiliPlus/utils/mono_audio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AbLoopPolicy', () {
    test('最小跨度 500ms 且 A/B 都设置才生效', () {
      const empty = AbLoopState();
      final aOnly = AbLoopPolicy.setPointA(empty, 1000, 60000);
      expect(aOnly.pointAMs, 1000);
      expect(aOnly.pointBMs, isNull);
      expect(aOnly.isActive, false);

      // 跨度恰好 500ms 有效，499ms 无效
      final okB = AbLoopPolicy.setPointB(aOnly, 1500, 60000);
      expect(okB.isActive, true);
      final badB = AbLoopPolicy.setPointB(aOnly, 1499, 60000);
      expect(badB, aOnly);
    });

    test('设 A 时原 B 点距离不足自动清 B，夹紧到合法时长区间', () {
      const state = AbLoopState(pointAMs: 1000, pointBMs: 5000);
      final movedA = AbLoopPolicy.setPointA(state, 4800, 60000);
      expect(movedA, const AbLoopState(pointAMs: 4800, pointBMs: null));

      final clamped = AbLoopPolicy.setPointA(empty(), 90000, 60000);
      expect(clamped.pointAMs, 60000);
      final negative = AbLoopPolicy.setPointA(empty(), -500, 0);
      expect(negative.pointAMs, 0);
    });

    test('设 B 时 B 在当前 A 之前且间隔足够会自动交换；未设 A 默认起点 0', () {
      const state = AbLoopState(pointAMs: 5000, pointBMs: 8000);
      final swapped = AbLoopPolicy.setPointB(state, 2000, 60000);
      expect(swapped, const AbLoopState(pointAMs: 2000, pointBMs: 5000));

      final fromZero = AbLoopPolicy.setPointB(const AbLoopState(), 3000, 60000);
      expect(fromZero, const AbLoopState(pointAMs: 0, pointBMs: 3000));
      final tiny = AbLoopPolicy.setPointB(const AbLoopState(), 100, 60000);
      expect(tiny, const AbLoopState());
    });

    test('shouldLoopBack、摘要与区间标记比例', () {
      const state = AbLoopState(pointAMs: 10000, pointBMs: 20000);
      expect(state.shouldLoopBack(19999), false);
      expect(state.shouldLoopBack(20000), true);
      expect(AbLoopPolicy.formatTimeMs(65000), '01:05');
      expect(AbLoopPolicy.formatSummary(state), '00:10 - 00:20');
      final frac = AbLoopPolicy.markerFractions(state, 40000)!;
      expect(frac.a, 0.25);
      expect(frac.b, 0.5);
      expect(AbLoopPolicy.markerFractions(state, 0), isNull);
    });
  });

  group('SubtitleCacheCodec', () {
    test('编码解码往返保留行结束时间与词级片段', () {
      const lines = [
        LyricLine(
          startMs: 100,
          endMs: 900,
          text: '你好\nworld',
          spans: [
            LyricSpan(text: '你', startMs: 100, endMs: 400),
            LyricSpan(text: '好\nworld', startMs: 400, endMs: 900),
          ],
        ),
        LyricLine(startMs: 1000, text: '第二句'),
      ];
      final raw = SubtitleCacheCodec.encode(lines, 1700000000000);
      expect(SubtitleCacheCodec.isFresh(raw, 1700000001000), true);
      expect(SubtitleCacheCodec.decodeLines(raw), lines);
    });

    test('过期、时钟大幅回拨、坏 JSON 与空行拒绝返回', () {
      final raw = SubtitleCacheCodec.encode(
        const [LyricLine(startMs: 0, text: '句')],
        1700000000000,
      );
      final now = 1700000000000 + const Duration(days: 15).inMilliseconds;
      expect(SubtitleCacheCodec.isFresh(raw, now), false);
      expect(
        SubtitleCacheCodec.isFresh(
          raw,
          1700000000000 - const Duration(minutes: 10).inMilliseconds,
        ),
        false,
      );
      expect(SubtitleCacheCodec.isFresh('{broken', 1700000000000), false);
      expect(
        SubtitleCacheCodec.decodeLines(
          SubtitleCacheCodec.encode(const [], 1700000000000),
        ),
        isNull,
      );
    });
  });

  test('单耳滤镜使用安卓内置必有的原生 format=channels=mono，不依赖未编译的 pan', () {
    expect(MonoAudio.monoFilterArg, '@pilinara_mono:format=channels=mono');
    expect(MonoAudio.monoFilterArg, contains('format=channels=mono'));
    expect(MonoAudio.monoFilterArg, isNot(contains('pan')));
    expect(MonoAudio.monoFilterArg, isNot(contains('lavfi')));
    expect(MonoAudio.monoFilterArg, isNot(contains(',')));
  });
}

AbLoopState empty() => const AbLoopState();
