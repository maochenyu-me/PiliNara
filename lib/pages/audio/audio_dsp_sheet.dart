// 听视频音效预设底部面板：原声直出 / 夜间人声 / 通勤人声 / 低频通透。
import 'dart:math' as math;

import 'package:PiliPlus/models/common/audio_dsp_preset.dart';
import 'package:PiliPlus/pages/audio/controller.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

Future<void> showAudioDspPresetSheet(
  BuildContext context,
  AudioController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    constraints: BoxConstraints(
      maxWidth: math.min(560, MediaQuery.sizeOf(context).width),
    ),
    builder: (context) {
      final colorScheme = ColorScheme.of(context);
      return SafeArea(
        child: Obx(() {
          final current = controller.audioDspPreset.value;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 14),
              Text(
                '音效预设',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '仅作用于当前听视频播放器；与系统「音频标准化」可能叠加',
                style: TextStyle(fontSize: 12, color: colorScheme.outline),
              ),
              const SizedBox(height: 8),
              for (final preset in AudioDspPreset.values)
                ListTile(
                  dense: true,
                  title: Text(preset.label),
                  subtitle: Text(
                    preset.description,
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: current == preset
                      ? Icon(Icons.check_circle, color: colorScheme.primary)
                      : null,
                  onTap: () {
                    controller.setAudioDspPreset(preset);
                  },
                ),
              const SizedBox(height: 10),
            ],
          );
        }),
      );
    },
  );
}
