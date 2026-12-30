// 歌词解析、时间轴匹配与来源选择的纯逻辑测试。
import 'dart:convert';

import 'package:PiliPlus/models/common/lyrics/lyric_line.dart';
import 'package:PiliPlus/models/common/lyrics/lyric_source.dart';
import 'package:PiliPlus/utils/lyrics/karaoke_policy.dart';
import 'package:PiliPlus/utils/lyrics/lyric_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LyricParser.parseLrc', () {
    test('解析标准标签并按时间排序', () {
      final lines = LyricParser.parseLrc('[01:02.50]第二句\r\n[00:10.00]第一句\n');
      expect(lines, [
        const LyricLine(startMs: 10000, text: '第一句'),
        const LyricLine(startMs: 62500, text: '第二句'),
      ]);
    });

    test('支持多时间标签与 1~3 位毫秒', () {
      final lines = LyricParser.parseLrc(
        '[00:01.5][00:05.050]重复\n[00:02.05]短毫秒',
      );
      expect(lines, [
        const LyricLine(startMs: 1500, text: '重复'),
        const LyricLine(startMs: 2050, text: '短毫秒'),
        const LyricLine(startMs: 5050, text: '重复'),
      ]);
    });

    test('忽略元信息、空歌词并处理 BOM', () {
      final lines = LyricParser.parseLrc(
        '\uFEFF[ti:歌名]\n[ar:歌手]\n[offset:100]\n[00:01.00]\n[00:02.00]有效\n无效行',
      );
      expect(lines, [const LyricLine(startMs: 2100, text: '有效')]);
    });

    test('UTF-8 解码兼容 BOM，非 UTF-8 字节返回 null', () {
      expect(
        LyricParser.decodeLrcUtf8(utf8.encode('歌词')),
        '歌词',
      );
      expect(
        LyricParser.decodeLrcUtf8([0xEF, 0xBB, 0xBF, ...utf8.encode('甲')]),
        '甲',
      );
      expect(LyricParser.decodeLrcUtf8([0xC4, 0xE3]), isNull);
    });

    test('LRC 自带 offset 正数延后负数提前并夹紧到 0', () {
      final delayed = LyricParser.parseLrc('[offset:200]\n[00:01.00]甲');
      expect(delayed.single.startMs, 1200);
      final advanced = LyricParser.parseLrc('[offset:-1500]\n[00:01.00]甲');
      expect(advanced.single.startMs, 0);
    });
  });

  group('LyricParser.fromSubtitleBody', () {
    test('转换 from/to 秒数与文本并过滤空项', () {
      final lines = LyricParser.fromSubtitleBody([
        {'from': 2.5, 'to': 4, 'content': ' 第二句 '},
        {'from': 0.125, 'to': 1.0, 'content': '第一句'},
        {'from': 3, 'content': '   '},
        'bad',
      ]);
      expect(lines, [
        const LyricLine(startMs: 125, text: '第一句', endMs: 1000),
        const LyricLine(startMs: 2500, text: '第二句', endMs: 4000),
      ]);
    });

    test('解析增强 LRC 行内词级标签并剥离标签文本', () {
      final lines = LyricParser.parseLrc(
        '[00:10.00]<00:10.00>你<00:10.50>好<00:11.00>世界<00:12.00>',
      );
      expect(lines.length, 1);
      final line = lines.single;
      expect(line.startMs, 10000);
      expect(line.endMs, 12000);
      expect(line.text, '你好世界');
      expect(line.spans, [
        const LyricSpan(text: '你', startMs: 10000, endMs: 10500),
        const LyricSpan(text: '好', startMs: 10500, endMs: 11000),
        const LyricSpan(text: '世界', startMs: 11000, endMs: 12000),
      ]);
    });

    test('增强 LRC 的 offset 同时作用于词级 span 与行尾结束时间', () {
      final lines = LyricParser.parseLrc(
        '[offset:100]\n[00:01.00]<00:01.00>Hello <00:01.50>world',
      );
      final line = lines.single;
      expect(line.startMs, 1100);
      expect(line.endMs, isNull);
      expect(line.spans, [
        const LyricSpan(text: 'Hello ', startMs: 1100, endMs: 1600),
        const LyricSpan(text: 'world', startMs: 1600),
      ]);

      final withEnd = LyricParser.parseLrc(
        '[00:01.00]<00:01.00>Hi<00:02.00>',
      ).single;
      expect(withEnd.endMs, 2000);
      expect(withEnd.spans.single.endMs, 2000);
    });

    test('带尾随无时间词的词级标签不设置行尾结束时间', () {
      final line = LyricParser.parseLrc(
        '[00:01.00]<00:01.00>Hello <00:02.00>world',
      ).single;
      expect(line.text, 'Hello world');
      expect(line.endMs, isNull);
      expect(line.spans.last.endMs, isNull);
    });

    test('空 body 返回空列表', () {
      expect(LyricParser.fromSubtitleBody(null), isEmpty);
      expect(LyricParser.fromSubtitleBody([]), isEmpty);
    });
  });

  group('LyricParser 时间轴匹配与偏移', () {
    final lines = [
      const LyricLine(startMs: 1000, text: 'A'),
      const LyricLine(startMs: 3000, text: 'B'),
    ];

    test('按起始时间二分匹配，早于第一句返回 -1', () {
      expect(LyricParser.activeIndexFor(lines, 900), -1);
      expect(LyricParser.activeIndexFor(lines, 1000), 0);
      expect(LyricParser.activeIndexFor(lines, 2500), 0);
      expect(LyricParser.activeIndexFor(lines, 3000), 1);
      expect(LyricParser.activeIndexFor(const [], 1000), -1);
    });

    test('正偏移延后歌词，负偏移提前歌词', () {
      // B 时间轴 3s，+1s 后应在音频 4s 才显示 B。
      expect(
        LyricParser.activeIndexFor(lines, 3000, offsetMs: 1000),
        0,
      );
      expect(
        LyricParser.activeIndexFor(lines, 4000, offsetMs: 1000),
        1,
      );
      // 负偏移 -0.5s：B 提前到音频 2.5s 显示。
      expect(
        LyricParser.activeIndexFor(lines, 2500, offsetMs: -500),
        1,
      );
    });

    test('双语同时间戳归为一组', () {
      final bilingual = [
        const LyricLine(startMs: 1000, text: '原文'),
        const LyricLine(startMs: 1000, text: '译文'),
      ];
      final active = LyricParser.activeIndexFor(bilingual, 1500);
      expect(active, 1);
      expect(LyricParser.groupStartIndex(bilingual, active), 0);
    });

    test('点击歌词跳转位置考虑偏移并夹紧非负', () {
      expect(LyricParser.seekPositionForLine(3000, 1000), 4000);
      expect(LyricParser.seekPositionForLine(1000, -3000), 0);
      expect(LyricParser.clampOffsetMs(15000), 10000);
      expect(LyricParser.clampOffsetMs(-15000), -10000);
    });

    test('向后迟滞：小幅回退保持当前句，大步回退立即切句', () {
      final stable = LyricParser.stableActiveIndexFor(
        lines,
        2950,
        offsetMs: 0,
        previousIndex: 1,
      );
      expect(stable, 1);
      final jumpedBack = LyricParser.stableActiveIndexFor(
        lines,
        2500,
        offsetMs: 0,
        previousIndex: 1,
      );
      expect(jumpedBack, 0);
      final forward = LyricParser.stableActiveIndexFor(
        lines,
        3100,
        offsetMs: 0,
        previousIndex: 0,
      );
      expect(forward, 1);
    });
  });

  group('KaraokePolicy', () {
    test('CJK 逐字、拉丁按词拆分且拼接后与原文完全一致', () {
      const text = 'Hello world 你好\n世界';
      final units = KaraokePolicy.splitPlainLineToUnits(text);
      expect(units.join(), text);
      expect(units, ['Hello ', 'world ', '你', '好\n', '世', '界']);
    });

    test('纯文本行按行时长均分，结束时间不超过下一句起点', () {
      final lines = LyricParser.parseLrc('[00:00.00]你好\n[00:02.00]再见');
      final words = KaraokePolicy.wordsForLine(lines, 0);
      expect(words.map((w) => w.text).join(), '你好');
      expect(words.length, 2);
      expect(words[0].startMs, 0);
      expect(words[0].endMs, 1000);
      expect(words[1].startMs, 1000);
      expect(words[1].endMs, 2000);
      // 最后一句没有下一句，兜底 4 秒均分。
      final last = KaraokePolicy.wordsForLine(lines, 1);
      expect(last.first.startMs, 2000);
      expect(last.first.endMs, 4000);
    });

    test('双语同时间戳共享下一句起点，不产生 1ms 时长', () {
      final lines = LyricParser.parseLrc(
        '[00:00.00]原文\n[00:00.00]译文\n[00:04.00]下一句',
      );
      expect(KaraokePolicy.effectiveLineEndMs(lines, 0), 4000);
      expect(KaraokePolicy.effectiveLineEndMs(lines, 1), 4000);
      final words = KaraokePolicy.wordsForLine(lines, 0);
      expect(words.map((w) => w.text).join(), '原文');
      expect(words.last.endMs, 4000);
    });

    test('字幕显式 to 作为行结束，但被下一句起点截断', () {
      final lines = [
        const LyricLine(startMs: 1000, endMs: 2500, text: '你好'),
        const LyricLine(startMs: 2000, text: '下一句'),
      ];
      expect(KaraokePolicy.effectiveLineEndMs(lines, 0), 2000);
      final words = KaraokePolicy.wordsForLine(lines, 0);
      expect(words.length, 2);
      expect(words[0].endMs, 1500);
      expect(words[1].endMs, 2000);
    });

    test('词级 spans 被归一化到行内，超出部分被下一段或下一句截断', () {
      final line = LyricParser.parseLrc(
        '[00:00.00]<00:00.00>你<00:01.00>好<00:01.50>',
      ).single;
      final words = KaraokePolicy.wordsForLine([line], 0);
      expect(words.map((w) => w.text).join(), '你好');
      expect(words[0], const KaraokeWord(text: '你', startMs: 0, endMs: 1000));
      expect(
        words[1],
        const KaraokeWord(text: '好', startMs: 1000, endMs: 1500),
      );
    });

    test('扫色进度、字符透明度与 BiliPai 公式一致', () {
      expect(KaraokePolicy.sweepProgress(1000, 2000, 1500), 0.5);
      expect(KaraokePolicy.sweepProgress(1000, 2000, 500), 0.0);
      expect(KaraokePolicy.sweepProgress(1000, 2000, 2500), 1.0);
      expect(KaraokePolicy.sweepProgress(1000, 1000, 1000), 1.0);
      expect(KaraokePolicy.sweepProgress(1000, 1000, 999), 0.0);

      expect(KaraokePolicy.charHighlightAlpha(0, 4, 0.0), 0.38);
      expect(KaraokePolicy.charHighlightAlpha(3, 4, 1.0), 1.0);
      // progress=0.375 时第 2 个字正好处于过渡中点：0.38 + 0.62 * 0.5 = 0.69
      expect(
        KaraokePolicy.charHighlightAlpha(1, 4, 0.375),
        closeTo(0.69, 1e-9),
      );
    });

    test('连续同透明度合并为少量 runs 且文本完整', () {
      final words = [
        const KaraokeWord(text: '你', startMs: 0, endMs: 1000),
        const KaraokeWord(text: '好', startMs: 1000, endMs: 2000),
        const KaraokeWord(text: '世界', startMs: 2000, endMs: 4000),
      ];
      // 2500ms：你、好已唱完，世界进行到 25%（'世' 半亮，'界' 未唱）
      final runs = KaraokePolicy.runsForWords(words, 2500);
      expect(runs.map((r) => r.text).join(), '你好世界');
      expect(runs.length, 3);
      expect(runs[0], const KaraokeRun(text: '你好', alpha: 1.0));
      expect(runs[1].text, '世');
      expect(runs[1].alpha, closeTo(0.69, 1e-9));
      expect(runs[2].text, '界');
      expect(runs[2].alpha, 0.38);
    });

    test('非当前句距焦模糊按行距分级，关闭或当前句保持清晰', () {
      const clear = KaraokeFocusStyle(blurSigma: 0, opacity: 1.0);
      expect(KaraokePolicy.focusStyleForDistance(0), clear);
      expect(
        KaraokePolicy.focusStyleForDistance(1),
        const KaraokeFocusStyle(blurSigma: 1.0, opacity: 0.65),
      );
      expect(
        KaraokePolicy.focusStyleForDistance(2),
        const KaraokeFocusStyle(blurSigma: 2.5, opacity: 0.42),
      );
      expect(
        KaraokePolicy.focusStyleForDistance(6),
        const KaraokeFocusStyle(blurSigma: 4.0, opacity: 0.20),
      );
      expect(
        KaraokePolicy.focusStyleForDistance(3, enabled: false),
        clear,
      );
    });

    test('暂停/拖动仅关闭模糊，非当前句仍保持压暗（对齐 BiliPai）', () {
      expect(
        KaraokePolicy.focusStyleForDistance(0, blurEnabled: false),
        const KaraokeFocusStyle(blurSigma: 0, opacity: 1.0),
      );
      expect(
        KaraokePolicy.focusStyleForDistance(1, blurEnabled: false),
        const KaraokeFocusStyle(blurSigma: 0, opacity: 0.65),
      );
      expect(
        KaraokePolicy.focusStyleForDistance(2, blurEnabled: false),
        const KaraokeFocusStyle(blurSigma: 0, opacity: 0.42),
      );
      expect(
        KaraokePolicy.focusStyleForDistance(6, blurEnabled: false),
        const KaraokeFocusStyle(blurSigma: 0, opacity: 0.20),
      );
      expect(
        KaraokePolicy.focusStyleForDistance(
          3,
          enabled: false,
          blurEnabled: true,
        ),
        const KaraokeFocusStyle(blurSigma: 0, opacity: 1.0),
      );
    });

    test('位置插值按倍速前进并夹紧到时长', () {
      expect(
        KaraokePolicy.interpolatePositionMs(
          anchorPositionMs: 1000,
          elapsedMs: 500,
          rate: 1.5,
          playing: true,
          durationMs: 5000,
        ),
        1750,
      );
      expect(
        KaraokePolicy.interpolatePositionMs(
          anchorPositionMs: 4900,
          elapsedMs: 500,
          rate: 2.0,
          playing: true,
          durationMs: 5000,
        ),
        5000,
      );
      expect(
        KaraokePolicy.interpolatePositionMs(
          anchorPositionMs: 1200,
          elapsedMs: 500,
          rate: 1.5,
          playing: false,
        ),
        1200,
      );
    });
  });

  group('LyricsPreferences 与来源选择', () {
    const track1 = LyricSubtitleTrack(
      id: 1,
      lan: 'zh-Hans',
      lanDoc: '中文（简体）',
      url: 'https://example.com/1.json',
    );
    const track2 = LyricSubtitleTrack(
      id: 2,
      lan: 'en-US',
      lanDoc: 'English',
      url: 'https://example.com/2.json',
    );

    test('偏好 JSON 编解码与 copyWith 清除字段', () {
      const prefs = LyricsPreferences(
        source: LyricsSourceKind.subtitle,
        subtitleId: 2,
        subtitleLan: 'en-US',
        offsetMs: -250,
        lrcFileName: 'a.lrc',
      );
      final decoded = LyricsPreferences.tryDecode(
        LyricsPreferences.encode(prefs),
      );
      expect(decoded?.source, LyricsSourceKind.subtitle);
      expect(decoded?.subtitleId, 2);
      expect(decoded?.offsetMs, -250);
      expect(decoded?.lrcFileName, 'a.lrc');
      expect(LyricsPreferences.tryDecode('bad json'), isNull);

      final cleared = prefs.copyWith(
        source: null,
        lrcFileName: null,
        offsetMs: 0,
      );
      expect(cleared.source, isNull);
      expect(cleared.lrcFileName, isNull);
      expect(cleared.offsetMs, 0);
      expect(cleared.subtitleLan, 'en-US');
    });

    test('未手动选择时优先本地 LRC，其次第一条字幕', () {
      final withLrc = resolveLyricSource(
        prefs: null,
        hasLocalLrc: true,
        tracks: const [track1, track2],
      );
      expect(withLrc.kind, LyricsSourceKind.lrc);

      final noLrc = resolveLyricSource(
        prefs: null,
        hasLocalLrc: false,
        tracks: const [track1, track2],
      );
      expect(noLrc.kind, LyricsSourceKind.subtitle);
      expect(noLrc.track, track1);

      final none = resolveLyricSource(
        prefs: null,
        hasLocalLrc: false,
        tracks: const [],
      );
      expect(none.kind, isNull);
    });

    test('持久化的来源与字幕轨优先，不可用时正确回退', () {
      const prefs = LyricsPreferences(
        source: LyricsSourceKind.subtitle,
        subtitleId: 2,
        subtitleLan: 'en-US',
      );
      final chosen = resolveLyricSource(
        prefs: prefs,
        hasLocalLrc: true,
        tracks: const [track1, track2],
      );
      expect(chosen.kind, LyricsSourceKind.subtitle);
      expect(chosen.track, track2);

      final fallbackFirst = resolveLyricSource(
        prefs: const LyricsPreferences(
          source: LyricsSourceKind.subtitle,
          subtitleId: 99,
          subtitleLan: 'fr',
        ),
        hasLocalLrc: false,
        tracks: const [track1],
      );
      expect(fallbackFirst.track, track1);

      final missingLrc = resolveLyricSource(
        prefs: const LyricsPreferences(source: LyricsSourceKind.lrc),
        hasLocalLrc: false,
        tracks: const [track1],
      );
      expect(missingLrc.kind, LyricsSourceKind.subtitle);
      expect(missingLrc.track, track1);

      final noTracksToLrc = resolveLyricSource(
        prefs: prefs,
        hasLocalLrc: true,
        tracks: const [],
      );
      expect(noTracksToLrc.kind, LyricsSourceKind.lrc);
    });
  });
}
