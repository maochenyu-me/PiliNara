// 歌词解析、时间轴匹配与来源选择的纯逻辑测试。
import 'dart:convert';

import 'package:PiliPlus/models/common/lyrics/lyric_line.dart';
import 'package:PiliPlus/models/common/lyrics/lyric_source.dart';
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
        const LyricLine(startMs: 125, text: '第一句'),
        const LyricLine(startMs: 2500, text: '第二句'),
      ]);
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
