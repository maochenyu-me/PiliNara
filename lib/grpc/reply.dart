import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/grpc/bilibili/pagination.pb.dart';
import 'package:PiliPlus/grpc/grpc_req.dart';
import 'package:PiliPlus/grpc/url.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/reply/comment_ai_block.dart';
import 'package:PiliPlus/utils/comment_ai_block_policy.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/user_whitelist.dart';
import 'package:fixnum/fixnum.dart';

abstract final class ReplyGrpc {
  static bool antiGoodsReply = Pref.antiGoodsReply;
  static var blockAtOnlyReply = Pref.blockAtOnlyReply;
  static var blockReplyAtCount = Pref.blockReplyAtCount;
  static List<RegExp> replyRegExp = Pref.compileBanWord(Pref.banWordForReply);
  static bool enableFilter = replyRegExp.isNotEmpty;
  static List<RegExp> replyUpNameRegExp = Pref.compileBanWord(
    Pref.banWordForReplyUpName,
  );
  static bool enableUpNameFilter = replyUpNameRegExp.isNotEmpty;
  static Map<int, String> replyBlockedMids = Pref.replyBlockedMids;
  static int replyMinLevel = Pref.replyMinLevel;
  static bool keepUpOwnerReply = Pref.keepUpOwnerReply;
  static bool keepUpTopReply = Pref.keepUpTopReply;
  static bool keepUpLikeReply = Pref.keepUpLikeReply;
  static bool keepUpReplyReply = Pref.keepUpReplyReply;

  // 评论区 AI 人格账号屏蔽状态（仅 Android 设置页可开启，默认关闭）。
  static bool commentAiBlockEnabled = Pref.commentAiBlock;
  static CommentAiBlockStrength commentAiBlockStrength =
      Pref.commentAiBlockStrength;
  static CommentAiBlockReplyMode commentAiBlockReplyMode =
      Pref.commentAiBlockReplyMode;

  /// 一页评论被过滤空后最多补取的页数，避免整页 AI 评论导致连续请求。
  static const int _maxFilteredPageRefills = 3;

  // static Future replyInfo({required int rpid}) {
  //   return _request(
  //     GrpcUrl.replyInfo,
  //     ReplyInfoReq(rpid: Int64(rpid)),
  //     ReplyInfoReply.fromBuffer,
  //     onSuccess: (response) => response.reply,
  //   );
  // }

  static bool _hasGoods(Url url) =>
      url.hasExtra() &&
      (url.extra.goodsCmControl == Int64.ONE ||
          url.extra.hasGoodsItemId() ||
          url.extra.hasGoodsPrefetchedCache());

  // ref BiliRoamingX
  @pragma('vm:prefer-inline')
  static bool _needRemoveGoodGrpc(ReplyInfo reply) {
    return (reply.content.urls.isNotEmpty &&
            reply.content.urls.values.any(_hasGoods)) ||
        reply.content.message.contains(Constants.goodsUrlPrefix);
  }

  static bool _blockAtOnlyReply(ReplyInfo reply) {
    if (!blockAtOnlyReply) return false;

    final content = reply.content;
    final atNameToMid = content.atNameToMid;
    if (atNameToMid.isEmpty) return false;
    if (content.emotes.isNotEmpty || content.pictures.isNotEmpty) return false;

    final message = content.message;
    final length = message.length;

    int i = 0;

    if (reply.root != reply.parent) {
      i = message.indexOf(':') + 1;
      if (i <= 0) return false;
    }

    var hasAt = false;
    while (i < length) {
      var c = message.codeUnitAt(i);

      if (c case 0x20 /* ` ` */ || 0x0A /* `\n` */ ) {
        i++;
        continue;
      }

      if (c != 0x40 /* `@` */ ) return false;

      i++;
      final nameStart = i;

      while (i < length) {
        c = message.codeUnitAt(i);
        if (c case 0x20 || 0x40 || 0x0A) {
          break;
        }
        i++;
      }

      if (i == nameStart) return false;
      final name = message.substring(nameStart, i);
      if (!atNameToMid.containsKey(name)) return false;

      hasAt = true;
    }

    return hasAt;
  }

  static bool _blockReplyAtCount(ReplyInfo reply) {
    return blockReplyAtCount != null &&
        reply.content.atNameToMid.length >= blockReplyAtCount!;
  }

  // —— 评论区 AI 人格账号屏蔽（「大肥鱼」类） ——
  // 改动功能：按上游 bilibili-dafeiyu-blocker v1.6.1（MIT，见
  // THIRD_PARTY_NOTICES.md）的判定结果过滤主楼与楼中楼；只做本地展示过滤。
  // 白名单、置顶与已开启的 UP 主保留规则豁免 AI 判定，黑名单仍优先。

  static bool _isProtectedFromAi(ReplyInfo reply, {Int64? upMid}) {
    if (UserWhitelist.contains(reply.mid.toInt())) return true;
    final replyControl = reply.replyControl;
    // 置顶评论始终豁免 AI 判定（含预览楼中楼），与上游和 bdFun 一致。
    if (replyControl.isUpTop) return true;
    if (keepUpOwnerReply && upMid != null && reply.mid == upMid) return true;
    if (keepUpLikeReply && replyControl.upLike) return true;
    if (keepUpReplyReply && replyControl.upReply) return true;
    return false;
  }

  /// 只判断 AI 屏蔽是否命中单条评论，不包含黑名单/等级/关键词等既有规则。
  static bool _isAiBlocked(ReplyInfo reply, {Int64? upMid}) {
    if (!commentAiBlockEnabled) return false;
    if (_isProtectedFromAi(reply, upMid: upMid)) return false;
    return CommentAiBlockPolicy(
      enabled: true,
      strength: commentAiBlockStrength,
      replyMode: commentAiBlockReplyMode,
    ).isBlocked(
      uname: reply.member.name,
      message: reply.content.message,
    );
  }

  /// 过滤主评论列表里的一条主楼；返回 true 表示整条主楼需要移除。
  /// 改动范围：主楼自身按全规则过滤；楼中楼预览按 AI 楼中楼模式处理，
  /// 其余既有过滤规则保持原有行为。仅置顶主楼整条豁免 AI 判定。
  static bool filterMainReply(ReplyInfo root, {Int64? upMid}) {
    if (needRemoveGrpc(root, upMid: upMid)) return true;

    final previews = root.replies;
    if (previews.isEmpty) return false;

    final decision =
        CommentAiBlockPolicy(
          enabled: commentAiBlockEnabled,
          strength: commentAiBlockStrength,
          replyMode: commentAiBlockReplyMode,
        ).decidePreviews(
          previews,
          rootProtected: _isProtectedFromAi(root, upMid: upMid),
          rootPinned: root.replyControl.isUpTop,
          isBlocked: (item) => _isAiBlocked(item, upMid: upMid),
        );
    if (decision.removeRoot) return true;

    if (decision.removedIndexes.isNotEmpty) {
      // 倒序删除，避免索引移动；同时按实际摘掉的 AI 预览扣减回复数。
      final indexes = decision.removedIndexes.toList()
        ..sort((a, b) => b.compareTo(a));
      for (final index in indexes) {
        root.replies.removeAt(index);
      }
      final remain = root.count.toInt() - indexes.length;
      root.count = Int64(remain < 0 ? 0 : remain);
    }

    if (previews.isNotEmpty) {
      previews.removeWhere(
        (item) => needRemoveGrpc(item, upMid: upMid, applyAi: false),
      );
    }
    return false;
  }

  static bool needRemoveGrpc(
    ReplyInfo reply, {
    Int64? upMid,
    bool applyAi = true,
  }) {
    final mid = reply.mid.toInt();
    if (replyBlockedMids.isNotEmpty && replyBlockedMids.containsKey(mid)) {
      return true;
    }
    // fork 白名单优先于一切屏蔽规则（含全局黑名单）
    if (UserWhitelist.contains(mid)) return false;
    if (GlobalData().blackMids.contains(mid)) return true;
    if (_blockReplyAtCount(reply)) return true;
    if (_blockAtOnlyReply(reply)) return true;
    if (antiGoodsReply && _needRemoveGoodGrpc(reply)) return true;
    final replyControl = reply.replyControl;
    if (keepUpOwnerReply && upMid != null && reply.mid == upMid) return false;
    if (keepUpTopReply && replyControl.isUpTop) return false;
    if (keepUpLikeReply && replyControl.upLike) return false;
    if (keepUpReplyReply && replyControl.upReply) return false;
    // AI 判定放在白名单/置顶/UP 主保留规则之后、等级和关键词过滤之前。
    if (applyAi && _isAiBlocked(reply, upMid: upMid)) return true;
    return (replyMinLevel > 0 && reply.member.level.toInt() < replyMinLevel) ||
        (enableFilter && replyRegExp.hasMatch(reply.content.message)) ||
        (enableUpNameFilter &&
            reply.member.name.isNotEmpty &&
            replyUpNameRegExp.hasMatch(reply.member.name));
  }

  static Future<LoadingState<MainListReply>> mainList({
    required int type,
    required int oid,
    Int64? rpid,
    required Mode mode,
    required String? offset,
    // Int64? cursorNext,
    int filteredPageRefills = 0,
  }) async {
    final res = await GrpcReq.request(
      GrpcUrl.mainList,
      MainListReq(
        oid: Int64(oid),
        type: Int64(type),
        rpid: rpid,
        // cursor: CursorReq(
        //   mode: mode,
        //   next: cursorNext,
        // ),
        mode: mode,
        pagination: offset == null ? null : FeedPagination(offset: offset),
      ),
      MainListReply.fromBuffer,
    );
    if (res case Success(:final response)) {
      final upMid = response.subjectControl.upMid;
      // keyword filter
      if (response.hasUpTop()) {
        final topReply = response.upTop;
        // 置顶评论（含其预览楼中楼）豁免 AI 屏蔽，既有过滤不变。
        if (needRemoveGrpc(topReply, upMid: upMid, applyAi: false)) {
          response.clearUpTop();
        } else {
          topReply.replies.removeWhere(
            (item) => needRemoveGrpc(item, upMid: upMid, applyAi: false),
          );
        }
      }

      if (response.replies.isNotEmpty) {
        response.replies.removeWhere(
          (item) => filterMainReply(item, upMid: upMid),
        );
      }

      if (response.replies.isEmpty && !response.hasUpTop()) {
        final offset = response.paginationReply.nextOffset;
        // 整页被过滤空时最多补取 3 页，避免 AI 杀戮档等场景连续请求。
        if (offset.isNotEmpty &&
            !response.cursor.isEnd &&
            filteredPageRefills < _maxFilteredPageRefills) {
          return mainList(
            type: type,
            oid: oid,
            rpid: rpid,
            mode: mode,
            offset: offset,
            filteredPageRefills: filteredPageRefills + 1,
          );
        }
      }
    }
    return res;
  }

  static Future<LoadingState<DetailListReply>> detailList({
    required int type,
    required int oid,
    required int root,
    required int rpid,
    required Mode mode,
    required String? offset,
    Map<Int64, ReplyInfo>? removed,
  }) async {
    final res = await GrpcReq.request(
      GrpcUrl.detailList,
      DetailListReq(
        oid: Int64(oid),
        type: Int64(type),
        root: Int64(root),
        rpid: Int64(rpid),
        scene: DetailListScene.REPLY,
        mode: mode,
        pagination: offset == null ? null : FeedPagination(offset: offset),
      ),
      DetailListReply.fromBuffer,
    );
    if (res case Success(:final response)) {
      final upMid = response.subjectControl.upMid;
      response.root.replies.removeWhere((item) {
        final flag = needRemoveGrpc(item, upMid: upMid);
        if (flag) removed?[item.id] = item;
        return flag;
      });
    }
    return res;
  }

  static Future<LoadingState<FoldListResp>> foldList({
    required int type,
    required int oid,
    required FeedPagination pagination,
  }) async {
    final res = await GrpcReq.request(
      GrpcUrl.foldList,
      FoldListReq(
        oid: Int64(oid),
        type: Int64(type),
        pagination: pagination,
      ),
      FoldListResp.fromBuffer,
    );
    return res..dataOrNull?.replies.removeWhere(needRemoveGrpc);
  }

  static Future<LoadingState<DialogListReply>> dialogList({
    required int type,
    required int oid,
    required int root,
    required int dialog,
    required String? offset,
  }) async {
    final res = await GrpcReq.request(
      GrpcUrl.dialogList,
      DialogListReq(
        oid: Int64(oid),
        type: Int64(type),
        root: Int64(root),
        dialog: Int64(dialog),
        pagination: offset == null ? null : FeedPagination(offset: offset),
      ),
      DialogListReply.fromBuffer,
    );
    if (res case Success(:final response)) {
      final upMid = response.subjectControl.upMid;
      response.replies.removeWhere((item) {
        return needRemoveGrpc(item, upMid: upMid);
      });
    }
    return res;
  }

  static Future<LoadingState<SearchItemReply>> searchItem({
    required int page,
    required SearchItemType itemType,
    required int oid,
    required int type,
    String? keyword,
  }) {
    return GrpcReq.request(
      GrpcUrl.searchItem,
      SearchItemReq(
        cursor: SearchItemCursorReq(
          next: Int64(page),
          itemType: itemType,
        ),
        oid: Int64(oid),
        type: Int64(type),
        keyword: keyword,
      ),
      SearchItemReply.fromBuffer,
    );
  }

  static Future<LoadingState<TranslateReplyResp>> translateReply({
    required Int64 type,
    required Int64 oid,
    required Int64 rpid,
  }) {
    return GrpcReq.request(
      GrpcUrl.translateReply,
      TranslateReplyReq(
        type: type,
        oid: oid,
        rpids: [rpid],
      ),
      TranslateReplyResp.fromBuffer,
    );
  }
}
