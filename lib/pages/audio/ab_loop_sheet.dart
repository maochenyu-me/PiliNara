// 听视频 A-B 循环底部面板：以当前播放位置设置 A/B 点、回到 A 点或清除。
// 规则见 utils/audio/ab_loop_policy.dart（最小跨度 0.5 秒，切歌/切分 P 自动清空）。
import 'dart:math' as math;

import 'package:PiliPlus/pages/audio/controller.dart';
import 'package:PiliPlus/utils/audio/ab_loop_policy.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

Future<void> showAbLoopSheet(
  BuildContext context,
  AudioController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxWidth: math.min(560, MediaQuery.sizeOf(context).width),
    ),
    builder: (context) {
      final colorScheme = ColorScheme.of(context);
      String posText() {
        final ms =
            controller.player?.state.position.inMilliseconds ??
            controller.position.value * 1000;
        return AbLoopPolicy.formatTimeMs(ms);
      }

      return Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          bottom: MediaQuery.viewPaddingOf(context).bottom + 16,
        ),
        child: Obx(() {
          // 监听整秒进度用于刷新「当前位置」提示
          controller.position.value;
          final state = controller.abLoop.value;
          final aText = state.pointAMs != null
              ? AbLoopPolicy.formatTimeMs(state.pointAMs!)
              : '未设置';
          final bText = state.pointBMs != null
              ? AbLoopPolicy.formatTimeMs(state.pointBMs!)
              : '未设置';
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 10),
              Center(
                child: Container(
                  width: 32,
                  height: 3,
                  decoration: BoxDecoration(
                    color: colorScheme.outline,
                    borderRadius: const BorderRadius.all(Radius.circular(3)),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'A-B 循环',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: state.hasAnyPoint
                        ? controller.clearAbLoop
                        : null,
                    child: const Text('清除'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.45,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _PointChip(label: 'A 点', value: aText),
                    const Icon(Icons.arrow_forward, size: 18),
                    _PointChip(label: 'B 点', value: bText),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Text(
                state.isActive
                    ? '正在循环区间 ${AbLoopPolicy.formatSummary(state)}（当前位置 $posText）'
                    : state.hasAnyPoint
                    ? '再设置另一个端点（跨度至少 0.5 秒）即可开始循环；当前位置 $posText'
                    : '播放到想循环的起点时点「设 A」，再播到终点时点「设 B」。当前位置 $posText',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: colorScheme.outline),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: controller.setAbLoopPointA,
                      icon: const Icon(Icons.first_page, size: 18),
                      label: const Text('以当前位置设 A'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: controller.setAbLoopPointB,
                      icon: const Icon(Icons.last_page, size: 18),
                      label: const Text('以当前位置设 B'),
                    ),
                  ),
                ],
              ),
              if (state.pointAMs != null)
                TextButton.icon(
                  onPressed: () => controller.onSeek(
                    Duration(milliseconds: state.pointAMs!),
                  ),
                  icon: const Icon(Icons.play_arrow, size: 18),
                  label: const Text('立即跳到 A 点试听'),
                ),
              const SizedBox(height: 8),
              Text(
                '仅对当前曲目/分 P 生效，切歌或切换分 P 会自动清空；暂停或手动拖动进度条不会强制回跳。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: colorScheme.outline),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: ElevatedButton(
                  onPressed: Get.back,
                  child: const Text('完成'),
                ),
              ),
            ],
          );
        }),
      );
    },
  );
}

class _PointChip extends StatelessWidget {
  const _PointChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    return Column(
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 12, color: colorScheme.outline),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: colorScheme.primary,
          ),
        ),
      ],
    );
  }
}
