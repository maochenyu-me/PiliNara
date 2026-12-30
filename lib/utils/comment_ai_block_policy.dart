// 评论区 AI 人格账号（「大肥鱼」类）判定内核。
// 改动功能：移植 ybyz2/bilibili-dafeiyu-blocker v1.6.1 的纯判定规则，
// 上游提交 e19566e384eef5996ad0dccf66e0c706520832eb（MIT，见
// THIRD_PARTY_NOTICES.md）。只做本地展示过滤，不包含删除/拉黑、自定义词
// 或浏览器端 UI；主楼与楼中楼共用本判定，是否过滤由调用方决定。
import 'package:PiliPlus/models/common/reply/comment_ai_block.dart';

/// 主楼预览过滤的纯决策：是否整楼移除，以及需要移除的预览下标。
typedef CommentAiPreviewDecision = ({
  bool removeRoot,
  Set<int> removedIndexes,
});

/// 预编译正则的判定器；正则只构建一次，一页评论共用。
class CommentAiBlockPolicy {
  const CommentAiBlockPolicy({
    this.enabled = false,
    this.strength = CommentAiBlockStrength.standard,
    this.replyMode = CommentAiBlockReplyMode.only,
  });

  final bool enabled;
  final CommentAiBlockStrength strength;
  final CommentAiBlockReplyMode replyMode;

  bool get active => enabled;

  /// 判定一条评论是否命中。顺序与上游一致：
  /// 账号名含「肥鱼」→ 品牌词 → 真 @ → 单字「鱼/鲸」→ 全角标点。
  bool isBlocked({required String uname, required String message}) {
    if (!active) return false;

    if (uname.isNotEmpty && _nameWords.hasMatch(uname)) return true;

    final full = message;
    if (strength == CommentAiBlockStrength.atOnly) {
      return _hasRealMention(full);
    }
    if (_brandWords.hasMatch(full)) return true;
    if (strength == CommentAiBlockStrength.cup) return false;
    if (_hasRealMention(full)) return true;
    if (strength == CommentAiBlockStrength.standard) return false;
    if (_charWords.hasMatch(full)) return true;
    return _killPunct.hasMatch(full);
  }

  /// 计算主楼预览中因 AI 需要删除的下标。
  ///
  /// 改动范围：只处理楼中楼预览；主楼自身命中 AI 是否删除由调用方先判。
  /// 置顶主楼整条豁免 AI；受白名单/保留规则保护的主楼不整楼删除，
  /// 只清理命中的楼中楼。调用方按返回下标删除预览并同步扣减回复数。
  CommentAiPreviewDecision decidePreviews<T>(
    List<T> previews, {
    required bool rootProtected,
    required bool rootPinned,
    required bool Function(T item) isBlocked,
  }) {
    if (!active ||
        previews.isEmpty ||
        rootPinned ||
        replyMode == CommentAiBlockReplyMode.none) {
      return (removeRoot: false, removedIndexes: <int>{});
    }

    if (replyMode == CommentAiBlockReplyMode.whole) {
      final hasHit = previews.any(isBlocked);
      if (hasHit && !rootProtected) {
        return (removeRoot: true, removedIndexes: <int>{});
      }
    }

    final removed = <int>{};
    for (var i = 0; i < previews.length; i++) {
      if (isBlocked(previews[i])) removed.add(i);
    }
    return (removeRoot: false, removedIndexes: removed);
  }

  /// 简繁不做文本转换，只把「鱼/鲸」扩成字符类，与上游一致。
  static String _expand(String word) {
    final buffer = StringBuffer();
    for (final rune in word.runes) {
      final char = String.fromCharCode(rune);
      if (char == '鱼') {
        buffer.write('[鱼魚]');
      } else if (char == '鲸') {
        buffer.write('[鲸鯨]');
      } else {
        buffer.write(RegExp.escape(char));
      }
    }
    return buffer.toString();
  }

  static RegExp _wordsRegex(List<String> words) => RegExp(
    words.map(_expand).join('|'),
    caseSensitive: false,
  );

  /// 判 @ 前剥掉 B 站自动拼的引用前缀；关键词仍看完整原文。
  static bool _hasRealMention(String text) {
    var body = text;
    if (body.startsWith('回复')) {
      final quote = _quotePrefix.firstMatch(body);
      if (quote != null) body = body.substring(quote.end);
    }
    return body.contains('@') && _realMention.hasMatch(body);
  }

  /// 账号名只认「肥鱼」，优先级最高且不受档位影响。
  static final RegExp _nameWords = _wordsRegex(const ['肥鱼']);
  static final RegExp _brandWords = _wordsRegex(const [
    '大肥鱼',
    '肥鱼',
    '鲸鱼',
    '大肥鲸',
    '鲸鱼娘',
    '本鲸',
    '本鱼',
    '本肥鱼',
    '主人',
  ]);
  static final RegExp _charWords = _wordsRegex(const ['鱼', '鲸']);
  static final RegExp _killPunct = RegExp(
    r'[：；「」]|[\u2014\u2015\u2500]|--',
  );
  static final RegExp _quotePrefix = RegExp(
    r'^回复\s*@[\s\S]{0,40}?\s*[:：]\s*',
  );
  static final RegExp _realMention = RegExp(
    r'(?:^|[^\w.+-])@[\w\u4e00-\u9fa5\u3040-\u30ff\uac00-\ud7af-]',
  );
}
