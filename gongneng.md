# 功能改动记录

## 2026-12-30：Debug 工作流固定签名与完整 APK 产物上传

### 改动功能

- 修复 debug 包每次签名不同导致新旧 debug 版本不能直接覆盖安装的问题：GitHub Actions Runner 每次自动生成的 `~/.android/debug.keystore` 不同，且此前下载重建 APK 时临时生成的 debug key 也会变。
- 仓库 Actions Secrets 新增 `ANDROID_DEBUG_KEYSTORE_BASE64`（固定 debug 密钥 base64）与 `ANDROID_DEBUG_KEYSTORE_PASSWORD`（密钥口令）。
- `Android arm64-v8a Debug` 工作流在 APK 重命名后新增 `Re-sign Debug APK with fixed keystore` 步骤：使用固定密钥先做 16KB 页对齐 `zipalign -f -P 16 4`，再 `apksigner sign` 重签覆盖 Runner 随机 debug 签名，并在 CI 内执行 `apksigner verify --verbose --print-certs`。
- 上传 artifact 去掉 `archive: false`（恢复默认 `archive: true`），使 APK 作为完整文件打进 artifact 压缩包，避免平台把 APK 当 zip 解开丢失 APK Signing Block；下载后无需本地重签。

### 改动文件

- `.github/workflows/android_arm64_debug.yml`（新增固定密钥重签步骤；上传去掉 `archive: false`）
- `gongneng.md`（本记录）

## 2026-12-30：听视频 KTV 模式（卡拉 OK 逐字歌词高亮）

### 改动功能

- 在 Android 端 UGC 听视频页（`/audio`）右上角「更多」菜单新增「KTV 模式」开关项（`Switch` + 状态副标题），默认关闭；仅显示歌词 Tab 时展示，不影响听视频主界面与后台只播音频逻辑。
- 交互：开启时立即写入设置并自动关闭菜单、切换到「歌词」Tab 展示效果；关闭时仅关闭卡拉 OK 扫色、不强制切换当前 Tab（菜单内开关状态实时刷新）。
- 持久化：KTV 开关为全局设置（默认 `false`），存 `GStorage.setting` 键 `ktvMode`（`Pref.ktvMode`），重启保留并随现有设置导出/导入。
- 卡拉 OK 时间轴（参考 BiliPai）：优先使用增强 LRC 行内 `<mm:ss.xx>` 词级标签（支持 1~6 位小数毫秒，行尾最后的标签作为行结束时间，`[offset]` 同时作用于行与词级时间）；B 站字幕使用接口 `from`/`to` 作为行结束；普通 LRC 无词级时间时按 CJK 逐字、拉丁按空白成词均分有效行时长（`min(行结束, 下一不同时间戳起点)`，无结束且下一行则取下一句起点，兜底 4 秒），双语同时间戳句共享下一句起点。
- 扫色算法与渲染（参考 BiliPai）：单字透明度从 `0.38`（未唱）平滑过渡到 `1.0`（已唱），合并连续同透明度字符为少量 TextSpan（通常每行 1~3 段）；仅当前时间戳组的高亮句做扫色，保留居中滚动、点击跳句（LRC 叠加歌词校准偏移，字幕不叠加）。
- 平滑时钟：`AudioController` 增加播放状态回调；歌词控制器以 position 回调锚点 + 倍速插值推进扫色位置，并给当前句下标加 220ms 向后迟滞防抖动；只在歌词 Tab 可见且 KTV 开启、正在播放时运行 Ticker，暂停/切回听视频 Tab/关闭 KTV 即停表；暂停下 seek 与调整偏移也会立即刷新扫色位置。
- 卡拉 OK 跳转/高亮位置统一扣减当前来源有效偏移（仅本地 LRC 叠加偏移，字幕偏移为 0）。
- 非当前句距焦模糊（参考 BiliPai 失焦效果并更克制）：KTV 模式下非当前句按距当前高亮时间戳组的行距分 3 级——±1 行 `blurSigma 1.0` + 65% 透明度、±2 行 `2.5` + 42%、更远 `4.0` + 20%，220ms 过渡；当前高亮组保持清晰；仅在歌词 Tab 可见、播放中且未手动拖动歌词时生效，暂停、切回听视频 Tab 或手动拖动歌词时立即恢复清晰（拖动停手沿用原 3.5s 自动跟随恢复逻辑）；普通歌词模式不模糊。实现上用 `ImageFiltered`（`TileMode.decal`）+ `AnimatedOpacity` 包裹，模糊/透明层独立重建。
- 文档：`GLOSSARY.md` 补充「KTV 模式」术语定义。

### 改动文件

- `lib/models/common/lyrics/lyric_line.dart`（新增 `LyricSpan` 词级片段；`LyricLine` 增加可选 `endMs`、`spans`）
- `lib/utils/lyrics/lyric_parser.dart`（LRC 解析支持行内 `<...>` 词级标签与行尾结束标签、文件 offset 同步叠加；字幕记录 `to` 结束时间；新增向后迟滞的当前句匹配）
- `lib/utils/lyrics/karaoke_policy.dart`（新增卡拉 OK 词级时间归一化、纯文本拆分、字符透明度扫色与 runs 合并、倍速位置插值，以及非当前句距焦模糊参数计算）
- `lib/utils/storage_key.dart`、`lib/utils/storage_pref.dart`（新增 `ktvMode` 设置键与 `Pref.ktvMode` 读取）
- `lib/pages/audio/controller.dart`（新增播放/暂停状态回调给歌词页 KTV 时钟使用）
- `lib/pages/audio/lyrics/controller.dart`（新增 KTV 开关持久化、播放状态跟踪、扫色位置插值与刷新通知、当前句迟滞匹配）
- `lib/pages/audio/lyrics/view.dart`（新增 `isActive` 与 KTV 扫色 Ticker、当前句 `_KaraokeLyricText` 逐字扫色渲染）
- `lib/pages/audio/view.dart`（追踪当前歌词 Tab 状态传给歌词视图；「更多」菜单新增「KTV 模式」开关项）
- `test/utils/lyrics/lyric_parser_test.dart`（扩充增强 LRC、字幕结束时间、向后迟滞、卡拉 OK 策略与距焦模糊分级单测，共 27 个）
- `GLOSSARY.md`、`gongneng.md`（术语与改动记录）

### 验证记录

- `flutter test --no-pub test/utils/lyrics/lyric_parser_test.dart test/utils/comment_ai_block_policy_test.dart`：38 个全部通过。
- 定向 `dart analyze`（歌词目录、`lyric_parser`/`karaoke_policy`、歌词模型、听视频控制器、存储键与偏好）：`No issues found!`；`lib/pages/audio/view.dart` 仅有本地未打项目补丁 SDK 导致的 5 个既有 `MediaQuery` 方法缺失报错，无本次新增问题。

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
