// 在线歌词手动搜索弹窗：默认填入清理后的视频标题，可按来源筛选候选并点选应用。
// 点选成功后由 AudioLyricsController.importOnlineCandidate 保存并切到在线歌词来源。
import 'dart:async' show unawaited;
import 'dart:math' show min;

import 'package:PiliPlus/models/common/lyrics/online_lyric_models.dart';
import 'package:PiliPlus/pages/audio/lyrics/controller.dart';
import 'package:PiliPlus/utils/lyrics/online_lyric_parser.dart';
import 'package:PiliPlus/utils/lyrics/online_lyric_service.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';

Future<bool?> showOnlineLyricSearchSheet(
  BuildContext context,
  AudioLyricsController controller,
) {
  return showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxWidth: min(600, MediaQuery.sizeOf(context).width),
    ),
    builder: (context) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: _OnlineLyricSearchSheet(controller: controller),
    ),
  );
}

class _OnlineLyricSearchSheet extends StatefulWidget {
  const _OnlineLyricSearchSheet({required this.controller});

  final AudioLyricsController controller;

  @override
  State<_OnlineLyricSearchSheet> createState() =>
      _OnlineLyricSearchSheetState();
}

class _OnlineLyricSearchSheetState extends State<_OnlineLyricSearchSheet> {
  late final TextEditingController _input = TextEditingController(
    text: widget.controller.defaultOnlineKeyword(),
  );

  bool _searching = true;
  bool _searched = false;
  int _completedProviders = 0;
  List<OnlineLyricCandidate> _candidates = const [];
  String? _loadingKey;
  OnlineLyricProviderKind? _providerFilter;
  CancelToken? _searchToken;
  int _searchSeq = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_runSearch());
  }

  @override
  void dispose() {
    _searchToken?.cancel();
    widget.controller.cancelOnlineFetch();
    _input.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    final seq = ++_searchSeq;
    _searchToken?.cancel();
    final token = CancelToken();
    _searchToken = token;
    final keyword = _input.text.trim();
    try {
      final result = await OnlineLyricService.instance.search(
        keyword: keyword,
        provider: _providerFilter,
        cancelToken: token,
      );
      if (!mounted || seq != _searchSeq || token.isCancelled) return;
      setState(() {
        _candidates = result.candidates;
        _completedProviders = result.completedProviders;
        _searching = false;
        _searched = true;
      });
    } catch (_) {
      if (!mounted || seq != _searchSeq || token.isCancelled) return;
      setState(() {
        _searching = false;
        _searched = true;
        _candidates = const [];
      });
    }
  }

  void _triggerSearch() {
    FocusScope.of(context).unfocus();
    setState(() {
      _searching = true;
      _candidates = const [];
    });
    unawaited(_runSearch());
  }

  Future<void> _select(OnlineLyricCandidate candidate) async {
    if (_loadingKey != null) return;
    setState(() => _loadingKey = candidate.identityKey);
    final ok = await widget.controller.importOnlineCandidate(candidate);
    if (!mounted) return;
    setState(() => _loadingKey = null);
    if (ok) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final providerCount = _providerFilter == null ? 3 : 1;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.84,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 32,
                height: 3,
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: colorScheme.outline,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '搜索在线歌词',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.of(context).pop(false),
                  icon: const Icon(Icons.close, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _triggerSearch(),
                    decoration: const InputDecoration(
                      hintText: '输入歌名，可加歌手名提高准确度',
                      isDense: true,
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.music_note_outlined, size: 18),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _searching ? null : _triggerSearch,
                  child: const Text('搜索'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('全部来源'),
                  selected: _providerFilter == null,
                  onSelected: (_) {
                    _providerFilter = null;
                    _triggerSearch();
                  },
                ),
                for (final p in OnlineLyricProviderKind.values)
                  ChoiceChip(
                    label: Text(p.label),
                    selected: _providerFilter == p,
                    onSelected: (_) {
                      _providerFilter = p;
                      _triggerSearch();
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _searching
                  ? '正在搜索网易云 / QQ / 酷狗…'
                  : _searched
                  ? '共 ${_candidates.length} 个候选（完成 $_completedProviders/$providerCount 个来源），选曲名、歌手和时长最匹配的一条'
                  : '',
              style: TextStyle(fontSize: 12, color: colorScheme.outline),
            ),
            const SizedBox(height: 4),
            const Divider(height: 1),
            Expanded(
              child: _searching && _candidates.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : _searched && _candidates.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '没有找到匹配的歌词\n试试只保留「歌名 歌手」再搜一次',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              color: colorScheme.outline,
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextButton(
                            onPressed: _triggerSearch,
                            child: const Text('重试'),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      itemCount: _candidates.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final c = _candidates[index];
                        final busy = _loadingKey == c.identityKey;
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            c.title.isEmpty ? '未命名' : c.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14),
                          ),
                          subtitle: Text(
                            '${c.artist.isEmpty ? '未知歌手' : c.artist} · ${c.provider.label} · ${OnlineLyricParser.formatDurationLabel(c.durationMs)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.outline,
                            ),
                          ),
                          trailing: busy
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(
                                  Icons.chevron_right,
                                  size: 18,
                                ),
                          onTap: busy ? null : () => _select(c),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
