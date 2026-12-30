// 听视频睡眠定时底部面板：预设倒计时 / 播完当前 / 自定义分钟 + 柔和淡出时长选择。
import 'dart:math' as math;

import 'package:PiliPlus/pages/audio/controller.dart';
import 'package:PiliPlus/utils/audio/sleep_fade_policy.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

Future<void> showAudioSleepTimerSheet(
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
      var customMinutes = 30.0;
      return StatefulBuilder(
        builder: (context, setModalState) {
          return Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              bottom: MediaQuery.viewPaddingOf(context).bottom + 16,
            ),
            child: Obx(() {
              final active = controller.sleepTimerActive.value;
              final afterCurrent = controller.sleepAfterCurrent.value;
              final remaining = controller.sleepRemainingSeconds.value;
              final fadeSec = controller.sleepFadeSeconds.value;
              return SingleChildScrollView(
                child: Column(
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
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '睡眠定时关闭',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (active)
                          TextButton(
                            onPressed: () => controller.cancelSleepTimer(),
                            child: const Text('取消定时'),
                          ),
                      ],
                    ),
                    Text(
                      active
                          ? afterCurrent
                                ? '当前状态：播完当前内容后暂停'
                                : '当前状态：剩余 ${SleepFadePolicy.formatRemaining(remaining)}（最后 ${fadeSec}s 渐弱）'
                          : '未开启；到点前最后几秒会把音量平缓降到 0 再暂停',
                      style: TextStyle(
                        fontSize: 13,
                        color: active
                            ? colorScheme.primary
                            : colorScheme.outline,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '淡出时长（默认 12 秒）',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final s in SleepFadePolicy.fadeSecondPresets)
                          ChoiceChip(
                            label: Text('$s 秒'),
                            selected: fadeSec == s,
                            onSelected: (_) =>
                                controller.setSleepFadeSeconds(s),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '快捷定时',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final m in SleepFadePolicy.minutePresets)
                          ActionChip(
                            label: Text('$m 分钟'),
                            onPressed: () =>
                                controller.startSleepTimerMinutes(m),
                          ),
                        ActionChip(
                          avatar: const Icon(Icons.done_all, size: 16),
                          label: const Text('播完当前'),
                          onPressed: controller.startSleepAfterCurrent,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Text(
                          '自定义 ${customMinutes.round()} 分钟',
                          style: TextStyle(
                            fontSize: 13,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        Expanded(
                          child: Slider(
                            min: 5,
                            max: 180,
                            divisions: 35,
                            value: customMinutes,
                            onChanged: (v) =>
                                setModalState(() => customMinutes = v),
                          ),
                        ),
                        TextButton(
                          onPressed: () => controller.startSleepTimerMinutes(
                            customMinutes.round(),
                          ),
                          child: const Text('设置'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '听视频内切歌不会打断倒计时；离开听视频页销毁播放器时会自动取消并恢复音量。不影响视频页的定时设置。',
                      style: TextStyle(
                        fontSize: 12,
                        color: colorScheme.outline,
                      ),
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
                ),
              );
            }),
          );
        },
      );
    },
  );
}
