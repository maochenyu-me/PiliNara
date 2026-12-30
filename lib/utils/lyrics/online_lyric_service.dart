// 在线歌词网络服务：网易云 / QQ 音乐 / 酷狗三家公开搜索与歌词接口（参考 BiliPai LyricsNetworkProviders）。
// 使用独立新建的 Dio 实例，不挂 B 站 Cookie/请求头拦截器，也不会携带登录凭据。
import 'dart:async';
import 'dart:convert';

import 'package:PiliPlus/models/common/lyrics/lyric_line.dart';
import 'package:PiliPlus/models/common/lyrics/online_lyric_models.dart';
import 'package:PiliPlus/utils/lyrics/online_lyric_parser.dart';
import 'package:dio/dio.dart'
    show BaseOptions, CancelToken, Dio, Options, Response, ResponseType;

class OnlineLyricSearchResult {
  const OnlineLyricSearchResult({
    required this.candidates,
    required this.completedProviders,
  });

  final List<OnlineLyricCandidate> candidates;
  final int completedProviders;
}

class OnlineLyricService {
  OnlineLyricService._() {
    _dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 6),
        sendTimeout: const Duration(seconds: 5),
      ),
    );
  }

  static final OnlineLyricService instance = OnlineLyricService._();
  late final Dio _dio;

  static const Map<String, String> _qqHeaders = {
    'Referer': 'https://y.qq.com/',
    'User-Agent': 'Mozilla/5.0',
  };
  static const Map<String, String> _kugouHeaders = {
    'User-Agent': 'IPhone-8990-searchSong',
    'UNI-UserAgent': 'iOS11.4-Phone8990-1009-0-WiFi',
  };
  static const Map<String, String> _neteaseHeaders = {
    'User-Agent': 'Mozilla/5.0',
  };

  /// 并发请求三家（或指定一家），单家 5 秒超时；失败的来源静默记 0，不拖垮其它来源。
  Future<OnlineLyricSearchResult> search({
    required String keyword,
    OnlineLyricProviderKind? provider,
    CancelToken? cancelToken,
  }) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) {
      return const OnlineLyricSearchResult(
        candidates: [],
        completedProviders: 0,
      );
    }
    final targets = provider != null
        ? [provider]
        : OnlineLyricProviderKind.values;
    final settled = await Future.wait(
      targets.map((kind) async {
        try {
          final list = await _searchOne(
            kind,
            trimmed,
            cancelToken,
          ).timeout(const Duration(seconds: 5));
          return (list, true);
        } catch (_) {
          return (<OnlineLyricCandidate>[], false);
        }
      }),
    );
    final merged = <String, OnlineLyricCandidate>{};
    var completed = 0;
    for (final entry in settled) {
      if (entry.$2) completed++;
      for (final item in entry.$1) {
        merged[item.identityKey] = item;
      }
    }
    final candidates = merged.values.toList()
      ..sort((a, b) {
        final byScore = OnlineLyricParser.relevanceScore(
          b,
          trimmed,
        ).compareTo(OnlineLyricParser.relevanceScore(a, trimmed));
        if (byScore != 0) return byScore;
        return a.provider.index.compareTo(b.provider.index);
      });
    return OnlineLyricSearchResult(
      candidates: candidates,
      completedProviders: completed,
    );
  }

  Future<List<OnlineLyricCandidate>> _searchOne(
    OnlineLyricProviderKind kind,
    String keyword,
    CancelToken? cancelToken,
  ) async {
    final encoded = Uri.encodeQueryComponent(keyword);
    switch (kind) {
      case OnlineLyricProviderKind.netease:
        final body = await _getText(
          'https://music.163.com/api/search/get?s=$encoded&type=1&limit=10&offset=0',
          headers: _neteaseHeaders,
          cancelToken: cancelToken,
        );
        return OnlineLyricParser.parseNeteaseCandidates(body);
      case OnlineLyricProviderKind.qq:
        final body = await _getText(
          'https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg?key=$encoded&format=json',
          headers: _qqHeaders,
          cancelToken: cancelToken,
        );
        return OnlineLyricParser.parseQqCandidates(body);
      case OnlineLyricProviderKind.kugou:
        final body = await _getText(
          'https://songsearch.kugou.com/song_search_v2?keyword=$encoded&page=1&pagesize=10&platform=WebFilter',
          headers: _kugouHeaders,
          cancelToken: cancelToken,
        );
        return OnlineLyricParser.parseKugouCandidates(body);
    }
  }

  /// 拉取候选歌词并解析为统一歌词行（含翻译/罗马音/词级 spans）；失败抛异常。
  Future<List<LyricLine>> fetchLyrics({
    required OnlineLyricCandidate candidate,
    CancelToken? cancelToken,
  }) {
    return _fetchLines(candidate, cancelToken).timeout(
      const Duration(seconds: 10),
    );
  }

  Future<List<LyricLine>> _fetchLines(
    OnlineLyricCandidate candidate,
    CancelToken? cancelToken,
  ) async {
    final OnlineLyricRaw raw;
    switch (candidate.provider) {
      case OnlineLyricProviderKind.netease:
        final id = Uri.encodeQueryComponent(candidate.remoteId);
        final body = await _getText(
          'https://music.163.com/api/song/lyric?id=$id&lv=-1&tv=-1&rv=-1&kv=-1&yv=1',
          headers: _neteaseHeaders,
          cancelToken: cancelToken,
        );
        raw = OnlineLyricParser.parseNeteaseRaw(body);
      case OnlineLyricProviderKind.qq:
        final id = Uri.encodeQueryComponent(candidate.remoteId);
        final body = await _getText(
          'https://i.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=$id&g_tk=5381&format=json&inCharset=utf8&outCharset=utf-8&nobase64=1',
          headers: _qqHeaders,
          cancelToken: cancelToken,
        );
        raw = OnlineLyricParser.parseQqRaw(body);
      case OnlineLyricProviderKind.kugou:
        final hash = Uri.encodeQueryComponent(candidate.remoteId);
        final searchBody = await _getText(
          'https://krcs.kugou.com/search?keyword=%20-%20&ver=1&hash=$hash&client=mobi&man=yes',
          headers: _kugouHeaders,
          cancelToken: cancelToken,
        );
        final target = OnlineLyricParser.parseKugouDownloadTarget(searchBody);
        if (target == null) {
          throw const FormatException('Kugou lyric candidate missing');
        }
        final accessKey = Uri.encodeQueryComponent(target.accessKey);
        final downloadBody = await _getText(
          'https://lyrics.kugou.com/download?charset=utf8&accesskey=$accessKey&id=${target.id}&client=mobi&fmt=lrc&ver=1',
          headers: _kugouHeaders,
          cancelToken: cancelToken,
        );
        raw = OnlineLyricParser.parseKugouDownloadedRaw(downloadBody);
    }
    return OnlineLyricParser.parseOnlineDocument(
      primary: raw.primary,
      translation: raw.translation,
      romanization: raw.romanization,
    );
  }

  Future<String> _getText(
    String url, {
    Map<String, String>? headers,
    CancelToken? cancelToken,
  }) async {
    final Response<dynamic> res = await _dio.get<dynamic>(
      url,
      options: Options(headers: headers, responseType: ResponseType.plain),
      cancelToken: cancelToken,
    );
    final data = res.data;
    if (data is String) return data;
    if (data == null) return '';
    return jsonEncode(data);
  }
}
