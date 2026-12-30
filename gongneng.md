# 功能改动记录

## 2026-12-30：评论区 AI 人格账号屏蔽（「大肥鱼」屏蔽）

### 改动功能

- 参考 `E:\github_maochenyu_me\bdFun` 和上游 `ybyz2/bilibili-dafeiyu-blocker`（v1.6.1，提交 `e19566e384eef5996ad0dccf66e0c706520832eb`，MIT）接入评论区 AI 人格账号识别，仅做客户端本地展示过滤。
- 仅 Android 端在「设置 → 评论设置」展示配置，总开关默认关闭：
  - `「大肥鱼」屏蔽`：默认关闭；开启后显示子选项。
  - `AI 屏蔽强度`：小杯 / 标准 / 杀戮 / 只屏蔽 @，默认「标准」。
  - `AI 楼中楼处理`：只删楼中楼 / 整楼删除 / 不管楼中楼，默认「只删楼中楼」。
- 判定规则与上游一致：账号名含「肥鱼」→ 品牌词 → 真 @ → 单字「鱼/鲸」→ 全角标点；支持「鱼/鲸」简繁字符类；判 @ 前剥掉 `回复 @xxx :` 引用前缀，`12345@qq.com` 这类邮箱不计为 @。
- 过滤范围：主评论和楼中楼都过滤。
  - `mainList`：主楼命中 AI 时移除；楼中楼预览按楼中楼处理模式过滤并同步扣减 `count`；置顶主楼整条豁免 AI（含其预览楼中楼）。
  - `detailList` / `dialogList` / `foldList`：通过 `needRemoveGrpc` 过滤楼中楼详情；被过滤的回复沿用现有「已屏蔽」占位机制（`removedReply`）以保持回复树结构。
  - 「不管楼中楼」按 bdFun 语义：只跳过主楼预览的 AI 判定，打开楼中楼详情仍过滤 AI 评论；主楼自身命中 AI 仍移除。
- 优先级：评论黑名单/全局黑名单、白名单、`@`、带货等既有规则顺序不变；AI 判定放在「保留 UP 主自己的评论 / 置顶 / 觉得很赞 / 参与回复」之后、等级和关键词过滤之前。白名单、置顶与已开启的 UP 主保留规则豁免 AI 判定；「整楼删除」不作用于受保护的主楼，只清理其中命中的预览楼中楼。
- 整页过滤空补页上限：一页评论全部被过滤且还有下一页时最多继续补取 3 页（对齐 bdFun，防止杀戮档 / 只屏蔽 @ 等场景连续请求）。该上限作用于 `mainList` 的整页过滤补页逻辑。
- 未接入：删除评论、拉黑用户、自定义屏蔽词/用户名、已清条数横幅和上游浏览器面板。设置项会随现有设置导出/导入逻辑一并导出。
- 正式版发布：版本号由 `0.0.2+1` 升至 `0.0.3+1`，通过 `Android arm64-v8a` 工作流构建并发布 `0.0.3` 正式包（Android arm64-v8a release APK）。

### 改动文件

- `lib/models/common/reply/comment_ai_block.dart`（新增：屏蔽强度与楼中楼处理枚举及持久化数值转换）
- `lib/utils/comment_ai_block_policy.dart`（新增：纯判定内核、正则预编译与主楼预览过滤决策）
- `lib/grpc/reply.dart`（接入 `needRemoveGrpc`、主楼/预览楼中楼过滤、置顶与保留规则豁免、最多补取 3 页）
- `lib/utils/storage_key.dart`（新增 3 个设置键）
- `lib/utils/storage_pref.dart`（新增 3 个设置读取方法及默认值）
- `lib/pages/setting/models/reply_settings.dart`（新增 Android 评论设置项，支持总开关联动子选项显示）
- `lib/pages/setting/reply_setting.dart`（动态构建列表以响应开关变化，并补充说明文字）
- `test/utils/comment_ai_block_policy_test.dart`（新增判定规则与楼中楼预览决策单测）
- `THIRD_PARTY_NOTICES.md`（新增上游 MIT 许可证与来源说明）
- `pubspec.yaml`（版本号升至 `0.0.3+1`）
- `gongneng.md`（本记录）

### 验证记录

- `dart format`：本次新增/修改的 Dart 文件已格式化。
- `flutter test --no-pub test/utils/comment_ai_block_policy_test.dart`：12 个测试全部通过。
- `dart analyze`（本次改动的源码与测试文件）：`No issues found!`。
- 说明：本机 `/e/flutter-sdk/flutter` 与 `pub-cache` 未执行 `lib/scripts/patch.ps1`（该脚本会重置本地 Flutter SDK 并修改全局 pub-cache，故未直接执行）。运行拉入项目 UI 组件的全量测试时，未打补丁的 SDK 会因缺少项目自定义 `MediaQuery` / `BottomSheet` 等 API 而编译失败；该问题与本次改动无关。完整打包或全量 UI 测试需在打补丁的构建环境中进行。
