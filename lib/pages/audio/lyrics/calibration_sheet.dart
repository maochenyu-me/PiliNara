// 歌词校准面板：调整当前歌词来源（本地 LRC 或字幕轨）的偏移，实时生效并按分 P+来源独立持久化。
import 'dart:math' show min;

import 'package:PiliPlus/pages/audio/lyrics/controller.dart';
import 'package:PiliPlus/utils/lyrics/lyric_parser.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

Future<void> showLyricCalibrationSheet(
  BuildContext context,
  AudioLyricsController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxWidth: min(560, MediaQuery.sizeOf(context).width),
    ),
    builder: (context) {
      final colorScheme = ColorScheme.of(context);
      String formatOffset(int ms) => '${ms > 0 ? '+' : ''}$ms ms';

      OutlinedButton stepButton(String label, int deltaMs) => OutlinedButton(
        onPressed: () => controller.adjustOffset(deltaMs),
        child: Text(label),
      );

      return Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          bottom: MediaQuery.viewPaddingOf(context).bottom + 16,
        ),
        child: Obx(() {
          final offset = controller.offsetMs.value;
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
                      '歌词校准',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: controller.resetOffset,
                    child: const Text('归零'),
                  ),
                ],
              ),
              Text(
                formatOffset(offset),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: colorScheme.primary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${controller.calibrationSourceLabel}；正数延后歌词，负数提前歌词',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: colorScheme.outline),
              ),
              Slider(
                min: LyricParser.minOffsetMs.toDouble(),
                max: LyricParser.maxOffsetMs.toDouble(),
                divisions:
                    (LyricParser.maxOffsetMs - LyricParser.minOffsetMs) ~/ 100,
                value: offset.toDouble(),
                label: formatOffset(offset),
                onChanged: (value) => controller.setOffsetMs(value.round()),
              ),
              const Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('-10s', style: TextStyle(fontSize: 11)),
                  Text('0', style: TextStyle(fontSize: 11)),
                  Text('+10s', style: TextStyle(fontSize: 11)),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  stepButton('-0.5s', -500),
                  stepButton('-0.1s', -100),
                  stepButton('+0.1s', 100),
                  stepButton('+0.5s', 500),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '建议停在「歌词」页边听边调，上方歌词高亮会实时变化；LRC、字幕轨与在线歌词的偏移各自独立保存。',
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
