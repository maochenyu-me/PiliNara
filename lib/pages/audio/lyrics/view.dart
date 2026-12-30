// 听视频页歌词 Tab 视图：来源切换、本地 LRC 导入、当前句居中滚动与点击跳转。
import 'dart:async';
import 'dart:math' show min;
import 'dart:ui' as ui show ImageFilter, TileMode;

import 'package:PiliPlus/common/widgets/dialog/dialog.dart';
import 'package:PiliPlus/models/common/lyrics/lyric_line.dart';
import 'package:PiliPlus/models/common/lyrics/lyric_source.dart';
import 'package:PiliPlus/pages/audio/lyrics/controller.dart';
import 'package:PiliPlus/pages/audio/lyrics/online_search_sheet.dart';
import 'package:PiliPlus/utils/lyrics/karaoke_policy.dart';
import 'package:PiliPlus/utils/lyrics/lyric_parser.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class AudioLyricsView extends StatefulWidget {
  const AudioLyricsView({
    super.key,
    required this.lyricsController,
    required this.isActive,
  });

  final AudioLyricsController lyricsController;

  /// 当前是否停留在歌词 Tab（用于开启/暂停 KTV 扫色时钟）
  final bool isActive;

  @override
  State<AudioLyricsView> createState() => _AudioLyricsViewState();
}

class _AudioLyricsViewState extends State<AudioLyricsView>
    with
        AutomaticKeepAliveClientMixin<AudioLyricsView>,
        TickerProviderStateMixin {
  final ScrollController _scrollController = ScrollController();
  final Map<int, GlobalKey> _itemKeys = {};
  StreamSubscription<int>? _activeSub;
  StreamSubscription<int>? _revisionSub;
  StreamSubscription<bool>? _ktvSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<int>? _offsetSub;
  Ticker? _karaokeTicker;
  Timer? _resumeTimer;
  bool _userDragging = false;
  int _lastGroupStart = -999;

  AudioLyricsController get _c => widget.lyricsController;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _karaokeTicker = createTicker(_onKaraokeTick);
    _activeSub = _c.activeIndex.listen((_) => _scheduleScrollToActive());
    _revisionSub = _c.lyricsRevision.listen((_) {
      _itemKeys.clear();
      _lastGroupStart = -999;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_userDragging) _scrollToActive(force: true);
      });
    });
    // KTV 模式：开关 / 播放状态 / 偏移变化时同步扫色时钟与当前位置
    _ktvSub = _c.ktvModeEnabled.listen((_) => _syncKaraokeTicker());
    _playingSub = _c.isPlaying.listen((_) => _syncKaraokeTicker());
    _offsetSub = _c.offsetMs.listen((_) {
      if (_c.ktvModeEnabled.value) {
        _c.refreshKaraokePosition(smooth: _c.isPlaying.value);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_c.status.value == LyricsLoadStatus.idle) {
        unawaited(_c.ensureLoaded());
      }
      _syncKaraokeTicker();
    });
  }

  @override
  void didUpdateWidget(covariant AudioLyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive != widget.isActive) {
      _syncKaraokeTicker();
    }
  }

  @override
  void dispose() {
    _karaokeTicker?.dispose();
    _resumeTimer?.cancel();
    unawaited(_activeSub?.cancel());
    unawaited(_revisionSub?.cancel());
    unawaited(_ktvSub?.cancel());
    unawaited(_playingSub?.cancel());
    unawaited(_offsetSub?.cancel());
    _scrollController.dispose();
    super.dispose();
  }

  // KTV 模式：只在歌词页可见且 KTV 开启、正在播放时运行逐帧扫色时钟
  void _syncKaraokeTicker() {
    if (!mounted) return;
    final ticker = _karaokeTicker;
    if (ticker == null) return;
    final shouldRun =
        widget.isActive &&
        _c.ktvModeEnabled.value &&
        _c.isPlaying.value &&
        _c.lines.isNotEmpty;
    if (shouldRun) {
      _c.refreshKaraokePosition(smooth: true);
      if (!ticker.isActive) ticker.start();
    } else {
      if (ticker.isActive) ticker.stop();
      _c.refreshKaraokePosition(smooth: _c.isPlaying.value);
    }
  }

  void _onKaraokeTick(Duration _) => _c.refreshKaraokePosition(smooth: true);

  int get _activeGroupStart {
    final lines = _c.lines;
    final active = _c.activeIndex.value;
    if (active < 0 || active >= lines.length) return -1;
    return LyricParser.groupStartIndex(lines, active);
  }

  void _scheduleScrollToActive() {
    final group = _activeGroupStart;
    if (group == _lastGroupStart) return;
    _lastGroupStart = group;
    if (_userDragging) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_userDragging) _scrollToGroup(group);
    });
  }

  void _scrollToActive({bool animate = true, bool force = false}) {
    final group = _activeGroupStart;
    if (!force && group == _lastGroupStart) return;
    _lastGroupStart = group;
    _scrollToGroup(group, animate: animate);
  }

  void _scrollToGroup(
    int groupStart, {
    bool animate = true,
    bool isRetry = false,
  }) {
    if (!mounted) return;
    if (groupStart < 0) {
      if (_scrollController.hasClients &&
          _scrollController.position.pixels >
              _scrollController.position.minScrollExtent) {
        if (animate) {
          _scrollController.animateTo(
            _scrollController.position.minScrollExtent,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
          );
        } else {
          _scrollController.jumpTo(_scrollController.position.minScrollExtent);
        }
      }
      return;
    }

    final ctx = _itemKeys[groupStart]?.currentContext;
    if (ctx != null && ctx.mounted) {
      final renderObject = ctx.findRenderObject();
      if (renderObject != null && _scrollController.hasClients) {
        // 只滚动歌词列表自身的 ScrollPosition。
        // 不能用 Scrollable.ensureVisible：它会滚动所有外层 Scrollable，
        // 把 TabBarView 的 PageView 也横向滚到歌词页，导致在听视频页
        // 点击/拖动进度条跳转后自动切到歌词 Tab（歌词页需访问过并 keep-alive 才复现）。
        _scrollController.position.ensureVisible(
          renderObject,
          alignment: 0.42,
          duration: animate ? const Duration(milliseconds: 280) : Duration.zero,
          curve: Curves.easeOutCubic,
        );
        return;
      }
    }

    // 目标离当前构建区域太远时先估算跳转，下一帧再精确定位
    if (!_scrollController.hasClients) return;
    final avgExtent = _averageItemExtent();
    final target =
        (groupStart * avgExtent -
                _scrollController.position.viewportDimension * 0.35)
            .clamp(
              _scrollController.position.minScrollExtent,
              _scrollController.position.maxScrollExtent,
            )
            .toDouble();
    _scrollController.jumpTo(target);
    if (!isRetry) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_userDragging) {
          _scrollToGroup(groupStart, animate: animate, isRetry: true);
        }
      });
    }
  }

  double _averageItemExtent() {
    var sum = 0.0;
    var count = 0;
    for (final entry in _itemKeys.values) {
      final height = entry.currentContext?.size?.height;
      if (height != null && height > 0) {
        sum += height;
        count++;
      }
    }
    return count > 0 ? sum / count : 52;
  }

  GlobalKey _keyFor(int index) => _itemKeys.putIfAbsent(index, GlobalKey.new);

  void _resumeFollow() {
    _resumeTimer?.cancel();
    _userDragging = false;
    if (mounted) setState(() {});
    _scrollToActive(force: true);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSourceBar(colorScheme),
        Expanded(child: _buildBody(colorScheme)),
      ],
    );
  }

  Widget _buildSourceBar(ColorScheme colorScheme) {
    return Obx(() {
      final source = _c.currentSource.value;
      final track = _c.selectedTrack.value;
      final name = _c.lrcFileName.value;
      final online = _c.onlineLabel.value;
      final label = switch (source) {
        LyricsSourceKind.lrc => '本地 LRC：${name.isEmpty ? '已导入歌词' : name}',
        LyricsSourceKind.subtitle =>
          '字幕：${track != null ? track.lanDoc : (_c.subtitleTracks.isNotEmpty ? _c.subtitleTracks.first.lanDoc : '')}',
        LyricsSourceKind.online => '在线歌词：${online.isEmpty ? '已匹配' : online}',
        null => '选择歌词来源（当前无可用歌词）',
      };
      return Row(
        children: [
          Expanded(
            child: InkWell(
              borderRadius: const BorderRadius.all(Radius.circular(8)),
              onTap: () => _showSourceSheet(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.queue_music_rounded,
                      size: 18,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.expand_more_rounded,
                      size: 18,
                      color: colorScheme.outline,
                    ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: _c.hasLocalLrc.value ? '替换 LRC 歌词' : '导入 LRC 歌词',
            onPressed: () => unawaited(_c.importLrc()),
            icon: const Icon(Icons.upload_file, size: 20),
          ),
        ],
      );
    });
  }

  void _showSourceSheet(BuildContext pageContext) {
    showModalBottomSheet<void>(
      context: pageContext,
      useSafeArea: true,
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxWidth: min(560, MediaQuery.sizeOf(pageContext).width),
      ),
      builder: (sheetContext) {
        final colorScheme = ColorScheme.of(sheetContext);
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewPaddingOf(sheetContext).bottom + 12,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.75,
            ),
            child: Obx(() {
              final source = _c.currentSource.value;
              final track = _c.selectedTrack.value;
              final hasLrc = _c.hasLocalLrc.value;
              final name = _c.lrcFileName.value;
              final tracks = _c.subtitleTracks.toList(growable: false);
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 10),
                    Center(
                      child: Container(
                        width: 32,
                        height: 3,
                        decoration: BoxDecoration(
                          color: colorScheme.outline,
                          borderRadius: const BorderRadius.all(
                            Radius.circular(3),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    ListTile(
                      dense: true,
                      title: const Text(
                        '歌词来源',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        '仅作用于当前分 P，选择结果会自动记住',
                        style: TextStyle(
                          fontSize: 12,
                          color: colorScheme.outline,
                        ),
                      ),
                    ),
                    if (hasLrc)
                      ListTile(
                        dense: true,
                        leading: const Icon(
                          Icons.description_outlined,
                          size: 20,
                        ),
                        title: Text(
                          name.isEmpty ? '本地 LRC' : name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14),
                        ),
                        trailing: source == LyricsSourceKind.lrc
                            ? Icon(
                                Icons.check_rounded,
                                size: 20,
                                color: colorScheme.primary,
                              )
                            : null,
                        onTap: () {
                          Get.back();
                          unawaited(_c.selectLrcSource());
                        },
                      ),
                    // 在线歌词：已匹配时可直接切回；下方动作区提供搜索入口
                    if (_c.hasOnlineLyrics.value)
                      ListTile(
                        dense: true,
                        leading: const Icon(
                          Icons.cloud_done_outlined,
                          size: 20,
                        ),
                        title: const Text(
                          '在线歌词',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14),
                        ),
                        subtitle: Text(
                          _c.onlineLabel.value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.outline,
                          ),
                        ),
                        trailing: source == LyricsSourceKind.online
                            ? Icon(
                                Icons.check_rounded,
                                size: 20,
                                color: colorScheme.primary,
                              )
                            : null,
                        onTap: () {
                          Get.back();
                          unawaited(_c.selectOnlineSource());
                        },
                      ),
                    for (final item in tracks)
                      ListTile(
                        dense: true,
                        leading: const Icon(
                          Icons.subtitles_outlined,
                          size: 20,
                        ),
                        title: Text(
                          item.lanDoc,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14),
                        ),
                        trailing:
                            source == LyricsSourceKind.subtitle &&
                                track != null &&
                                track.sameAs(item)
                            ? Icon(
                                Icons.check_rounded,
                                size: 20,
                                color: colorScheme.primary,
                              )
                            : null,
                        onTap: () {
                          Get.back();
                          unawaited(_c.selectSubtitleTrack(item));
                        },
                      ),
                    if (tracks.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            _c.status.value == LyricsLoadStatus.loading
                                ? '正在获取字幕轨…'
                                : '当前视频暂无可用字幕轨',
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.outline,
                            ),
                          ),
                        ),
                      ),
                    // 翻译 / 罗马音副行显示开关（全局记忆）
                    Obx(() {
                      final show = _c.showLyricTranslation.value;
                      return ListTile(
                        dense: true,
                        leading: const Icon(Icons.translate, size: 20),
                        title: const Text(
                          '显示翻译 / 罗马音',
                          style: TextStyle(fontSize: 14),
                        ),
                        trailing: Switch(
                          value: show,
                          onChanged: _c.setShowLyricTranslation,
                        ),
                        onTap: () => _c.setShowLyricTranslation(!show),
                      );
                    }),
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          TextButton.icon(
                            onPressed: () async {
                              Get.back();
                              if (!pageContext.mounted) return;
                              await showOnlineLyricSearchSheet(
                                pageContext,
                                _c,
                              );
                            },
                            icon: const Icon(Icons.search, size: 18),
                            label: const Text('搜索在线歌词'),
                          ),
                          TextButton.icon(
                            onPressed: () {
                              Get.back();
                              unawaited(_c.importLrc());
                            },
                            icon: const Icon(Icons.upload_file, size: 18),
                            label: Text(hasLrc ? '替换 LRC' : '导入 LRC'),
                          ),
                          if (_c.hasOnlineLyrics.value)
                            TextButton.icon(
                              onPressed: () {
                                Get.back();
                                unawaited(_c.deleteOnlineLyrics());
                              },
                              icon: Icon(
                                Icons.cloud_off_outlined,
                                size: 18,
                                color: colorScheme.error,
                              ),
                              label: Text(
                                '移除在线歌词',
                                style: TextStyle(color: colorScheme.error),
                              ),
                            ),
                          if (hasLrc)
                            TextButton.icon(
                              onPressed: () async {
                                Get.back();
                                await _confirmDeleteLrc(pageContext);
                              },
                              icon: Icon(
                                Icons.delete_outline,
                                size: 18,
                                color: colorScheme.error,
                              ),
                              label: Text(
                                '删除本地 LRC',
                                style: TextStyle(color: colorScheme.error),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
          ),
        );
      },
    );
  }

  Future<void> _confirmDeleteLrc(BuildContext pageContext) async {
    if (!pageContext.mounted) return;
    final ok = await showConfirmDialog(
      context: pageContext,
      title: const Text('删除本地 LRC'),
      content: const Text('将删除当前分 P 已导入的 LRC 歌词并回退到视频字幕，确定删除？'),
    );
    if (ok) unawaited(_c.deleteLrc());
  }

  Widget _buildBody(ColorScheme colorScheme) {
    return Obx(() {
      final status = _c.status.value;
      final active = _c.activeIndex.value;
      final revision = _c.lyricsRevision.value;
      final ktvEnabled = _c.ktvModeEnabled.value;
      final isPlaying = _c.isPlaying.value;
      final showTranslation = _c.showLyricTranslation.value;
      final lines = _c.lines;

      if (status == LyricsLoadStatus.loading ||
          status == LyricsLoadStatus.idle) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(height: 12),
              Text(
                '正在加载歌词…',
                style: TextStyle(fontSize: 13, color: colorScheme.outline),
              ),
            ],
          ),
        );
      }

      if (status == LyricsLoadStatus.error && lines.isEmpty) {
        return _centerScrollable(
          children: [
            Text(
              '字幕加载失败',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '可以重试，或直接导入本地 LRC 文件作为歌词',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: colorScheme.outline),
            ),
            const SizedBox(height: 14),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                TextButton.icon(
                  onPressed: _c.retry,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('重试'),
                ),
                TextButton.icon(
                  onPressed: () => unawaited(
                    showOnlineLyricSearchSheet(context, _c),
                  ),
                  icon: const Icon(Icons.search, size: 18),
                  label: const Text('搜索在线歌词'),
                ),
                ElevatedButton.icon(
                  onPressed: () => unawaited(_c.importLrc()),
                  icon: const Icon(Icons.upload_file, size: 18),
                  label: const Text('导入 LRC'),
                ),
              ],
            ),
          ],
        );
      }

      if (lines.isEmpty) {
        return _centerScrollable(
          children: [
            Icon(
              Icons.music_note_outlined,
              size: 40,
              color: colorScheme.outline,
            ),
            const SizedBox(height: 10),
            Text(
              '暂无可用字幕或歌词',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                '视频没有可用字幕时，可搜索在线歌词，或导入 UTF-8 编码的本地 LRC 文件',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: colorScheme.outline),
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  onPressed: () =>
                      unawaited(showOnlineLyricSearchSheet(context, _c)),
                  icon: const Icon(Icons.search, size: 18),
                  label: const Text('搜索在线歌词'),
                ),
                TextButton.icon(
                  onPressed: () => unawaited(_c.importLrc()),
                  icon: const Icon(Icons.upload_file, size: 18),
                  label: const Text('导入 LRC 歌词'),
                ),
              ],
            ),
          ],
        );
      }

      final activeStartMs = active >= 0 && active < lines.length
          ? lines[active].startMs
          : null;
      final activeGroupStart = active >= 0 && active < lines.length
          ? LyricParser.groupStartIndex(lines, active)
          : -1;
      // KTV 模式：歌词页可见时对非当前句压暗；仅播放中且未手动拖动歌词时叠加距焦模糊
      // （与 BiliPai 一致：暂停/拖动歌词时取消模糊，但非当前句保持压暗）
      final focusEffectEnabled = ktvEnabled && widget.isActive;
      final focusBlurEnabled =
          focusEffectEnabled && isPlaying && !_userDragging;

      return Stack(
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification is ScrollStartNotification &&
                  notification.dragDetails != null) {
                _resumeTimer?.cancel();
                if (!_userDragging) setState(() => _userDragging = true);
              } else if (notification is ScrollEndNotification &&
                  _userDragging) {
                _resumeTimer?.cancel();
                _resumeTimer = Timer(const Duration(milliseconds: 3500), () {
                  if (mounted && _userDragging) _resumeFollow();
                });
              }
              return false;
            },
            child: ListView.builder(
              key: ValueKey('lyrics_$revision'),
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(vertical: 120),
              itemCount: lines.length,
              itemBuilder: (context, index) {
                final line = lines[index];
                final highlighted =
                    activeStartMs != null && line.startMs == activeStartMs;
                Widget content = highlighted && ktvEnabled
                    ? _KaraokeLyricText(
                        key: ValueKey('karaoke_${revision}_$index'),
                        lines: lines,
                        index: index,
                        positionListenable: _c.karaokePosition,
                        color: colorScheme.primary,
                        fontSize: 18,
                        lineHeight: 1.45,
                        textAlign: TextAlign.center,
                      )
                    : Text(
                        line.text,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: highlighted ? 18 : 15,
                          height: 1.45,
                          fontWeight: highlighted
                              ? FontWeight.w700
                              : FontWeight.w400,
                          color: highlighted
                              ? colorScheme.primary
                              : colorScheme.onSurfaceVariant,
                        ),
                      );
                // 在线歌词翻译 / 罗马音副行：放在模糊包裹之前，使非当前句的副行也一起渐隐
                if (showTranslation &&
                    ((line.translation?.isNotEmpty ?? false) ||
                        (line.romanization?.isNotEmpty ?? false))) {
                  final tr = line.translation?.trim() ?? '';
                  final rm = line.romanization?.trim() ?? '';
                  content = Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      content,
                      if (tr.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            tr,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: highlighted ? 13 : 12,
                              height: 1.3,
                              color: highlighted
                                  ? colorScheme.primary.withValues(alpha: 0.8)
                                  : colorScheme.onSurfaceVariant.withValues(
                                      alpha: 0.85,
                                    ),
                            ),
                          ),
                        ),
                      if (rm.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            rm,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.25,
                              color: colorScheme.onSurfaceVariant.withValues(
                                alpha: 0.7,
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                }
                // KTV 模式：非当前句按与当前高亮句组的行距加距焦模糊与降透明
                if (ktvEnabled && !highlighted && activeGroupStart >= 0) {
                  final distance = index < activeGroupStart
                      ? activeGroupStart - index
                      : (index > active ? index - active : 0);
                  final focus = KaraokePolicy.focusStyleForDistance(
                    distance,
                    enabled: focusEffectEnabled,
                    blurEnabled: focusBlurEnabled,
                  );
                  content = _KaraokeFocusLine(
                    blurSigma: focus.blurSigma,
                    opacity: focus.opacity,
                    child: content,
                  );
                }
                return Padding(
                  key: _keyFor(index),
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: InkWell(
                    borderRadius: const BorderRadius.all(Radius.circular(8)),
                    onTap: () => _c.seekToLine(line),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      child: content,
                    ),
                  ),
                );
              },
            ),
          ),
          if (_userDragging)
            Positioned(
              right: 8,
              bottom: 8,
              child: ActionChip(
                avatar: const Icon(Icons.my_location, size: 16),
                label: const Text('回到当前句'),
                onPressed: _resumeFollow,
              ),
            ),
        ],
      );
    });
  }

  Widget _centerScrollable({required List<Widget> children}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: children,
            ),
          ),
        );
      },
    );
  }
}

// KTV 模式非当前句距焦模糊：模糊 sigma 与透明度随行距变化做 220ms 平滑过渡，
// 子节点通过 child 缓存，仅重建模糊/透明层本身。
class _KaraokeFocusLine extends StatelessWidget {
  const _KaraokeFocusLine({
    required this.blurSigma,
    required this.opacity,
    required this.child,
  });

  final double blurSigma;
  final double opacity;
  final Widget child;

  static const Duration _duration = Duration(milliseconds: 220);

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: opacity,
      duration: _duration,
      curve: Curves.easeOutCubic,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: blurSigma),
        duration: _duration,
        curve: Curves.easeOutCubic,
        child: child,
        builder: (context, sigma, child) {
          if (sigma <= 0.05 || child == null) return child!;
          return ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
              sigmaX: sigma,
              sigmaY: sigma,
              tileMode: ui.TileMode.decal,
            ),
            child: child,
          );
        },
      ),
    );
  }
}

// KTV 模式当前句渲染：按扫色进度把文本拆成少量同透明度 runs，
// 用 ValueListenableBuilder 只重建这一句，避免整页歌词逐帧刷新。
class _KaraokeLyricText extends StatefulWidget {
  const _KaraokeLyricText({
    super.key,
    required this.lines,
    required this.index,
    required this.positionListenable,
    required this.color,
    required this.fontSize,
    required this.lineHeight,
    required this.textAlign,
  });

  final List<LyricLine> lines;
  final int index;
  final ValueListenable<int> positionListenable;
  final Color color;
  final double fontSize;
  final double lineHeight;
  final TextAlign textAlign;

  @override
  State<_KaraokeLyricText> createState() => _KaraokeLyricTextState();
}

class _KaraokeLyricTextState extends State<_KaraokeLyricText> {
  List<KaraokeWord>? _words;

  @override
  void initState() {
    super.initState();
    _words = KaraokePolicy.wordsForLine(widget.lines, widget.index);
  }

  @override
  void didUpdateWidget(covariant _KaraokeLyricText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.lines != widget.lines || oldWidget.index != widget.index) {
      _words = KaraokePolicy.wordsForLine(widget.lines, widget.index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = _words ?? const <KaraokeWord>[];
    return ValueListenableBuilder<int>(
      valueListenable: widget.positionListenable,
      builder: (context, positionMs, _) {
        final runs = KaraokePolicy.runsForWords(words, positionMs);
        return Text.rich(
          TextSpan(
            children: [
              for (final run in runs)
                TextSpan(
                  text: run.text,
                  style: TextStyle(
                    color: widget.color.withValues(alpha: run.alpha),
                  ),
                ),
            ],
          ),
          textAlign: widget.textAlign,
          style: TextStyle(
            fontSize: widget.fontSize,
            height: widget.lineHeight,
            fontWeight: FontWeight.w700,
          ),
        );
      },
    );
  }
}
