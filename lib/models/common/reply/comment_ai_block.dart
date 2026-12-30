// 评论区 AI 人格账号（「大肥鱼」类）屏蔽设置枚举。
// 改动范围：仅 Android 端「设置 → 评论设置」展示；数值与上游脚本 tier 对齐。
import 'package:PiliPlus/models/common/enum_with_label.dart';

/// 屏蔽强度，顺序对应上游 tier（1 小杯 / 2 标准 / 3 杀戮 / 4 只屏蔽 @）。
enum CommentAiBlockStrength implements EnumWithLabel {
  cup('小杯', 1),
  standard('标准', 2),
  kill('杀戮', 3),
  atOnly('只屏蔽 @', 4);

  @override
  final String label;

  /// 持久化到 Hive 的数值，和上游脚本设置保持可对读。
  final int value;

  const CommentAiBlockStrength(this.label, this.value);

  static CommentAiBlockStrength fromValue(int? value) {
    for (final strength in values) {
      if (strength.value == value) return strength;
    }
    return CommentAiBlockStrength.standard;
  }
}

/// 主楼预览中命中 AI 的楼中楼处理方式。
enum CommentAiBlockReplyMode implements EnumWithLabel {
  only('只删楼中楼', 0),
  whole('整楼删除', 1),
  none('不管楼中楼', 2);

  @override
  final String label;

  /// 持久化到 Hive 的数值，和上游脚本 sub 设置保持可对读。
  final int value;

  const CommentAiBlockReplyMode(this.label, this.value);

  static CommentAiBlockReplyMode fromValue(int? value) {
    for (final mode in values) {
      if (mode.value == value) return mode;
    }
    return CommentAiBlockReplyMode.only;
  }
}
