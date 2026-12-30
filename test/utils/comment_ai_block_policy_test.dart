// 评论区 AI 人格账号屏蔽测试。
// 覆盖上游判定规则、四档强度、简繁、引用前缀与邮箱误判。
import 'package:PiliPlus/models/common/reply/comment_ai_block.dart';
import 'package:PiliPlus/utils/comment_ai_block_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  CommentAiBlockPolicy policy({
    bool enabled = true,
    CommentAiBlockStrength strength = CommentAiBlockStrength.standard,
    CommentAiBlockReplyMode replyMode = CommentAiBlockReplyMode.only,
  }) => CommentAiBlockPolicy(
    enabled: enabled,
    strength: strength,
    replyMode: replyMode,
  );

  group('CommentAiBlockPolicy', () {
    test('默认关闭时不命中任何评论', () {
      expect(
        policy(enabled: false).isBlocked(
          uname: '大肥鱼',
          message: '主人今天也在看呢',
        ),
        isFalse,
      );
      expect(policy(enabled: false).active, isFalse);
    });

    test('账号名含肥鱼最高优先级，不受档位影响', () {
      final standard = policy();
      final atOnly = policy(strength: CommentAiBlockStrength.atOnly);
      expect(standard.isBlocked(uname: '大肥鱼本鱼', message: '随便说说'), isTrue);
      expect(standard.isBlocked(uname: '肥魚二號', message: '随便说说'), isTrue);
      expect(atOnly.isBlocked(uname: '大肥鱼本鱼', message: '随便说说'), isTrue);
      expect(standard.isBlocked(uname: '小鲸鱼观察员', message: '随便说说'), isFalse);
    });

    test('小杯档匹配品牌词，且不处理 @', () {
      final cup = policy(strength: CommentAiBlockStrength.cup);
      expect(cup.isBlocked(uname: '路人', message: '本鲸来啦'), isTrue);
      expect(cup.isBlocked(uname: '路人', message: '大肥魚到此一游'), isTrue);
      expect(cup.isBlocked(uname: '路人', message: '主人今天也在看呢'), isTrue);
      expect(cup.isBlocked(uname: '路人', message: '这条视频不错@小明'), isFalse);
    });

    test('标准档增加真 @ 判定，单字鱼/鲸不命中', () {
      final standard = policy();
      expect(standard.isBlocked(uname: '路人', message: '@小明 你看这个'), isTrue);
      expect(standard.isBlocked(uname: '路人', message: '这条鱼烤得不错'), isFalse);
      expect(
        standard.isBlocked(uname: '路人', message: '12345@qq.com 是我的邮箱'),
        isFalse,
      );
      expect(
        standard.isBlocked(uname: '路人', message: 'QQ 邮箱见 12345@qq.com'),
        isFalse,
      );
    });

    test('自动回复引用前缀不算真 @', () {
      final standard = policy();
      expect(standard.isBlocked(uname: '路人', message: '回复 @小明 : 同意'), isFalse);
      expect(
        standard.isBlocked(uname: '路人', message: '回复 @小明 : 我也 @张三 一下'),
        isTrue,
      );
    });

    test('杀戮档增加单字鱼/鲸和全角标点', () {
      final kill = policy(strength: CommentAiBlockStrength.kill);
      expect(kill.isBlocked(uname: '路人', message: '这条鱼烤得不错'), isTrue);
      expect(kill.isBlocked(uname: '路人', message: '今天：来了'), isTrue);
      expect(kill.isBlocked(uname: '路人', message: '「引用」一下'), isTrue);
      expect(kill.isBlocked(uname: '路人', message: '前文——后文'), isTrue);
      expect(kill.isBlocked(uname: '路人', message: '普通 ASCII 逗号, 不算'), isFalse);
    });

    test('只屏蔽 @ 档忽略品牌词，只看真 @', () {
      final atOnly = policy(strength: CommentAiBlockStrength.atOnly);
      expect(atOnly.isBlocked(uname: '路人', message: '大肥鱼@小明'), isTrue);
      expect(atOnly.isBlocked(uname: '路人', message: '大肥鱼本鱼路过'), isFalse);
    });

    test('档位取值非法时回退默认档位', () {
      expect(
        CommentAiBlockStrength.fromValue(999),
        CommentAiBlockStrength.standard,
      );
      expect(
        CommentAiBlockReplyMode.fromValue(-1),
        CommentAiBlockReplyMode.only,
      );
    });
  });

  group('主楼预览楼中楼决策', () {
    bool isAi(String item) => item == 'AI';
    final previews = ['普通', 'AI', '普通二'];

    test('只删楼中楼只摘命中下标', () {
      final decision = policy().decidePreviews(
        previews,
        rootProtected: false,
        rootPinned: false,
        isBlocked: isAi,
      );
      expect(decision.removeRoot, isFalse);
      expect(decision.removedIndexes, {1});
    });

    test('整楼删除在预览命中时整楼移除', () {
      final decision =
          policy(
            replyMode: CommentAiBlockReplyMode.whole,
          ).decidePreviews(
            previews,
            rootProtected: false,
            rootPinned: false,
            isBlocked: isAi,
          );
      expect(decision.removeRoot, isTrue);
      expect(decision.removedIndexes, isEmpty);
    });

    test('整楼删除遇到受保护主楼时只清理命中的楼中楼', () {
      final decision =
          policy(
            replyMode: CommentAiBlockReplyMode.whole,
          ).decidePreviews(
            previews,
            rootProtected: true,
            rootPinned: false,
            isBlocked: isAi,
          );
      expect(decision.removeRoot, isFalse);
      expect(decision.removedIndexes, {1});
    });

    test('不管楼中楼、置顶主楼与关闭开关都不清理预览', () {
      final none =
          policy(
            replyMode: CommentAiBlockReplyMode.none,
          ).decidePreviews(
            previews,
            rootProtected: false,
            rootPinned: false,
            isBlocked: isAi,
          );
      expect(none.removeRoot, isFalse);
      expect(none.removedIndexes, isEmpty);

      final pinned =
          policy(
            replyMode: CommentAiBlockReplyMode.whole,
          ).decidePreviews(
            previews,
            rootProtected: true,
            rootPinned: true,
            isBlocked: isAi,
          );
      expect(pinned.removeRoot, isFalse);
      expect(pinned.removedIndexes, isEmpty);

      final disabled = policy(enabled: false).decidePreviews(
        previews,
        rootProtected: false,
        rootPinned: false,
        isBlocked: isAi,
      );
      expect(disabled.removeRoot, isFalse);
      expect(disabled.removedIndexes, isEmpty);
    });
  });
}
