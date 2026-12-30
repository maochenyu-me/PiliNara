# 功能改动记录

## 2026-12-30：听视频页歌词 Tab（视频字幕 / 本地 LRC / 歌词校准）

### 改动功能

- 在 Android 端 UGC 听视频页（`/audio`，`AudioPage`）顶部新增「听视频 | 歌词」两栏 Tab；默认仍展示原听视频界面，点击 Tab 或向左滑进入歌词页、点击 Tab 或向右滑回到听视频页，底部进度条/时间/控制栏两页共用，AppBar 与其余组件保持不变；`itemType != 1` 的纯音频条目及非 Android 平台不显示歌词 Tab。
- 歌词来源：本地 LRC 优先，其次视频字幕；无字幕时可在歌词页空态或来源面板导入本地 `.lrc` 文件（UTF-8 / UTF-8 BOM），支持替换、删除、在字幕轨与本地 LRC 之间手动切换；视频字幕按当前 `aid + cid` 调 `VideoHttp.playInfo` 获取字幕轨列表（未登录且无字幕时回退 `DmGrpc.dmView`），正文用 `VideoHttp.fetchSubtitleBody` 转为统一时间轴。
- 持久化：LRC 文件存于应用支持目录 `lyrics/<cid>.lrc`（临时文件写入后改名）；歌词来源、所选字幕轨、偏移量与 LRC 文件名按 `cid`（分 P）存于 `GStorage.localCache`（键 `lyricsMeta_<cid>`，不进设置导出/重置范围）。
- 歌词页：当前句高亮并自动滚动居中，同一时间戳多句（双语歌词）同组高亮；点击某句跳转到对应位置（本地 LRC 时叠加偏移）；手动拖动歌词列表时暂停自动跟随，3.5 秒后或点「回到当前句」恢复。
- 右上角「更多」菜单在当前分 P 有本地 LRC 时新增「歌词校准」：底部面板提供 ±0.1s / ±0.5s 步进、-10s ~ +10s 滑块与归零，正值延后歌词、负值提前歌词，实时生效并按分 P 持久化；偏移仅作用于本地 LRC，不影响视频字幕。
- 切歌/切分 P 以 `aid:cid:itemType` 媒体标识刷新歌词并取消旧请求防串台；`AudioController` 增加原始进度回调与媒体标识，不改动原有播放/菜单行为。
- 文档：新增根目录 `GLOSSARY.md` 记录听视频/歌词相关领域术语。

### 改动文件

- `lib/models/common/lyrics/lyric_line.dart`（新增歌词行纯数据模型）
- `lib/models/common/lyrics/lyric_source.dart`（新增歌词来源、字幕轨模型，偏好 JSON 编解码与来源解析）
- `lib/utils/lyrics/lyric_parser.dart`（新增 LRC/字幕解析、UTF-8 BOM 解码、时间轴匹配与偏移计算）
- `lib/utils/lyrics/lrc_storage.dart`（新增 LRC 文件与分 P 歌词偏好持久化）
- `lib/pages/audio/lyrics/controller.dart`（新增听视频歌词状态控制器）
- `lib/pages/audio/lyrics/view.dart`（新增歌词 Tab 视图：来源切换、导入/删除 LRC、滚动高亮）
- `lib/pages/audio/lyrics/calibration_sheet.dart`（新增歌词校准底部面板）
- `lib/pages/audio/controller.dart`（新增歌词媒体标识与原始进度回调）
- `lib/pages/audio/view.dart`（听视频页接入顶部 Tab、歌词页与更多菜单歌词校准入口）
- `test/utils/lyrics/lyric_parser_test.dart`（新增解析/匹配/来源选择单测 14 个）
- `GLOSSARY.md`（新增领域词汇表）
- `gongneng.md`（本记录）

### 验证记录

- `dart format`：本次新增/修改文件已格式化（未引入无关格式化改动）。
- `flutter test --no-pub test/utils/lyrics/lyric_parser_test.dart`：14 个测试全部通过。
- `flutter test --no-pub test/utils/comment_ai_block_policy_test.dart`：既有 12 个测试回归通过。
- `dart analyze lib/pages/audio/lyrics lib/utils/lyrics lib/models/common/lyrics lib/pages/audio/controller.dart`：`No issues found!`。
- `dart analyze lib/pages/audio/view.dart`：仅剩本地未打补丁 SDK 缺少 `MediaQuery.isPortraitOf` / `shortestSideOf` 的 5 个既有报错（均位于原有行，未新增报错）；UI 真机效果待在 CI/设备构建验证。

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
