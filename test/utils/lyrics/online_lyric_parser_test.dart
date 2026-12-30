// 第 3 包纯逻辑单测：三家候选/歌词解析、YRC 转增强 LRC、翻译/罗马音合并、缓存 TTL 与来源优先级。
import 'dart:convert';

import 'package:PiliPlus/models/common/lyrics/lyric_line.dart';
import 'package:PiliPlus/models/common/lyrics/lyric_source.dart';
import 'package:PiliPlus/models/common/lyrics/online_lyric_models.dart';
import 'package:PiliPlus/utils/lyrics/online_lyric_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('三家候选解析', () {
    test('网易云候选与歌词：优先 yrc 并转增强 LRC 词级时间', () {
      final songs = jsonEncode({
        'result': {
          'songs': [
            {
              'id': 12345,
              'name': '七里香',
              'artists': [
                {'name': '周杰伦'},
              ],
              'duration': 239000,
            },
          ],
        },
      });
      final candidates = OnlineLyricParser.parseNeteaseCandidates(songs);
      expect(candidates, hasLength(1));
      expect(candidates.single.remoteId, '12345');
      expect(candidates.single.artist, '周杰伦');
      expect(candidates.single.durationMs, 239000);

      final lyricBody = jsonEncode({
        'lrc': {
          'lyric': '[00:10.00]普通歌词\n',
        },
        'yrc': {
          'lyric': '[offset:0]\n[1000,2000](1000,600,0)你(1600,800,0)好(2400,600,0)世(3000,600,0)界\n',
        },
        'tlyric': {
          'lyric': '[00:01.00]Hello World\n',
        },
      });
      final raw = OnlineLyricParser.parseNeteaseRaw(lyricBody);
      expect(raw.primary, contains('[00:01.000]<00:01.000>你<00:01.600>好'));
      expect(raw.primary, contains('<00:03.600>'));
      final lines = OnlineLyricParser.parseOnlineDocument(
        primary: raw.primary,
        translation: raw.translation,
      );
      expect(lines, hasLength(1));
      expect(lines.single.text, '你好世界');
      expect(lines.single.spans, hasLength(4));
      expect(lines.single.spans.first.startMs, 1000);
      expect(lines.single.spans.last.endMs, 3600);
      expect(lines.single.translation, 'Hello World');
    });

    test('QQ 候选与歌词：mid/list 兼容与 HTML 实体解码、翻译合并', () {
      final body = jsonEncode({
        'data': {
          'song': {
            'list': [
              {
                'songmid': 'abc123',
                'songname': ' lemon &#39;s&#39; ',
                'singer': [
                  {'name': '米津玄師'},
                ],
                'interval': 255,
              },
            ],
          },
        },
      });
      final list = OnlineLyricParser.parseQqCandidates(body);
      expect(list.single.remoteId, 'abc123');
      expect(list.single.durationMs, 255000);

      final raw = OnlineLyricParser.parseQqRaw(
        jsonEncode({
          'lyric': '[00:01.00]Lemon&#39;s\n[00:05.00]君&#58;と',
          'trans': '[00:01.05]柠檬&#58;的味道\n[00:05.02]与你',
        }),
      );
      expect(raw.primary, contains("Lemon's"));
      final lines = OnlineLyricParser.parseOnlineDocument(
        primary: raw.primary,
        translation: raw.translation,
      );
      expect(lines[0].translation, '柠檬:的味道');
      expect(lines[1].translation, '与你');
    });

    test('酷狗候选、下载 id/accesskey 与 base64 歌词解码', () {
      final search = jsonEncode({
        'status': 1,
        'data': {
          'info': [
            {
              'hash': 'deadbeef',
              'songname': '海阔天空',
              'singername': 'Beyond',
              'duration': 320,
            },
          ],
        },
      });
      final cands = OnlineLyricParser.parseKugouCandidates(search);
      expect(cands.single.remoteId, 'deadbeef');
      expect(cands.single.durationMs, 320000);

      final target = OnlineLyricParser.parseKugouDownloadTarget(
        jsonEncode({
          'candidates': [
            {'id': 8899, 'accesskey': 'KEY_1'},
          ],
        }),
      );
      expect(target, (id: '8899', accessKey: 'KEY_1'));

      const lrcText = '[00:01.00]今天我\n[00:05.00]寒夜里看雪飘过';
      final down = OnlineLyricParser.parseKugouDownloadedRaw(
        jsonEncode({'content': base64.encode(utf8.encode(lrcText))}),
      );
      expect(down.primary, lrcText);
    });
  });

  group('翻译 / 罗马音过滤与排序', () {
    test('罗马音只给假名句；纯音符与重复主句的伪翻译被忽略', () {
      const primary = '[00:01.00]こんにちは\n[00:05.00]中文歌词\n[00:09.00]第三句';
      const translation = '[00:01.00]♪\n[00:05.00]中文歌词\n[00:09.00]有意义翻译';
      const roman = '[00:01.00]konnichiwa\n[00:05.00]zhong wen';
      final lines = OnlineLyricParser.parseOnlineDocument(
        primary: primary,
        translation: translation,
        romanization: roman,
      );
      expect(lines[0].romanization, 'konnichiwa');
      expect(lines[0].translation, isNull, reason: '纯音符不作为翻译');
      expect(lines[1].romanization, isNull, reason: '中文句不附罗马音');
      expect(lines[1].translation, isNull, reason: '与主句相同的伪翻译过滤');
      expect(lines[2].translation, '有意义翻译');
      expect(lines[2].romanization, isNull);
    });

    test('defaultKeyword 去除首尾方括号宣传标签，保留标题主体', () {
      expect(
        OnlineLyricParser.defaultKeyword('【4K修复】【无损】周杰伦 - 七里香 [官方MV]'),
        '周杰伦 - 七里香',
      );
      expect(OnlineLyricParser.defaultKeyword('夜空中最亮的星'), '夜空中最亮的星');
    });

    test('relevanceScore 完整歌名命中高于部分命中', () {
      const a = OnlineLyricCandidate(
        provider: OnlineLyricProviderKind.netease,
        remoteId: '1',
        title: '七里香',
        artist: '周杰伦',
        durationMs: 239000,
      );
      const b = OnlineLyricCandidate(
        provider: OnlineLyricProviderKind.qq,
        remoteId: '2',
        title: '七里香伴奏',
        artist: '群星',
        durationMs: 239000,
      );
      expect(
        OnlineLyricParser.relevanceScore(a, '七里香 周杰伦'),
        greaterThan(OnlineLyricParser.relevanceScore(b, '七里香 周杰伦')),
      );
    });
  });

  group('在线歌词持久化与来源选择', () {
    test('encodeDocument/decodeDocument 往返保留翻译、罗马音与词级 spans 并校验 TTL', () {
      const candidate = OnlineLyricCandidate(
        provider: OnlineLyricProviderKind.netease,
        remoteId: '99',
        title: 'Test',
        artist: 'Artist',
        durationMs: 100000,
      );
      const lines = [
        LyricLine(
          startMs: 1000,
          endMs: 2500,
          text: '你好',
          spans: [LyricSpan(text: '你', startMs: 1000, endMs: 1500)],
          translation: 'Hello',
          romanization: null,
        ),
      ];
      const now = 1700000000000;
      final raw = OnlineLyricParser.encodeDocument(candidate, lines, now);
      final decoded = OnlineLyricParser.decodeDocument(
        raw,
        nowMs: now + 1000,
        maxAgeMs: 10000,
      );
      expect(decoded, isNotNull);
      expect(decoded!.candidate.identityKey, candidate.identityKey);
      expect(decoded.lines, lines);
      expect(
        OnlineLyricParser.decodeDocument(
          raw,
          nowMs: now + 60000,
          maxAgeMs: 10000,
        ),
        isNull,
      );
    });

    test('LyricsPreferences online 序列化往返与来源优先级', () {
      const prefs = LyricsPreferences(
        source: LyricsSourceKind.online,
        offsetMs: 150,
      );
      final decoded = LyricsPreferences.tryDecode(
        LyricsPreferences.encode(prefs),
      );
      expect(decoded?.source, LyricsSourceKind.online);

      const track = LyricSubtitleTrack(lan: 'zh-CN', lanDoc: '中文', url: 'u');
      // 手动选过在线歌词且仍存在时沿用在线歌词
      expect(
        resolveLyricSource(
          prefs: prefs,
          hasLocalLrc: true,
          tracks: const [track],
          hasOnlineLyrics: true,
        ).kind,
        LyricsSourceKind.online,
      );
      // 在线歌词被移除时回退 本地 LRC > 字幕
      expect(
        resolveLyricSource(
          prefs: prefs,
          hasLocalLrc: true,
          tracks: const [track],
          hasOnlineLyrics: false,
        ).kind,
        LyricsSourceKind.lrc,
      );
      // 只有在线歌词时也能作为无字幕回退
      expect(
        resolveLyricSource(
          prefs: null,
          hasLocalLrc: false,
          tracks: const [],
          hasOnlineLyrics: true,
        ).kind,
        LyricsSourceKind.online,
      );
      // 不传在线参数时保持原有行为（兼容既有调用方）
      expect(
        resolveLyricSource(
          prefs: null,
          hasLocalLrc: false,
          tracks: const [track],
        ).kind,
        LyricsSourceKind.subtitle,
      );
    });
  });
}
