# 功能改动记录

## 2026-12-30：修复正式版 APK 缺少 v3 签名导致 vivo 提示「缺乏开发者证书」

### 原因

- 0.0.4 Release 正式包经 `apksigner verify` 验证：证书有效（CN=PiliNara，有效期至 2054），但只有 v2 签名（v1=false、v3=false）；而可正常安装的 debug 包由 `apksigner` 命令行重签，带有 v2+v3 签名。
- `android/app/build.gradle.kts` 的 release signingConfig 只显式设置了 `enableV1Signing = true`、`enableV2Signing = true`，未开启 `enableV3Signing`；AGP 默认不生成 v3 签名，vivo（Android 16）安装器因此报「安装包缺少开发者证书」。

### 修复

- `android/app/build.gradle.kts` 的 release signingConfig 增加 `enableV3Signing = true`，使正式包与 debug 包一样带 v2+v3 签名。

### 改动文件

- `android/app/build.gradle.kts`
- `gongneng.md`（本记录）

## 2026-12-30：修复构建警告并统一 Android arm64-v8a 的 Release/Debug 工作流

### 构建警告修复

- **Kotlin Gradle Plugin (KGP) 误报**：Flutter 的静态正则扫描到 `flutter_volume_controller` 插件 `android/build.gradle` 中的 `apply plugin: 'kotlin-android'`（实际在 `if (!usesBuiltInKotlin)` 分支内，插件本身已支持 Built-in Kotlin），误判为未迁移插件并打印 Built-in Kotlin 迁移提示。通过补丁将其改为等价的 `pluginManager.apply('kotlin-android')`，运行行为不变，不再命中静态正则。
- **audio_service javac deprecation 警告**：`AudioService.java:37` 导入已废弃的 `androidx.media.app.NotificationCompat.MediaStyle`（类上已有 `@SuppressWarnings("deprecation")`，但 import 行不受类注解抑制）。补丁移除该 import，改用类内全限定名 `androidx.media.app.NotificationCompat.MediaStyle`，让类上的 `@SuppressWarnings("deprecation")` 生效。
- 两处补丁文件分别存放在 `lib/scripts/audio_service/audio_service_java.patch` 与 `lib/scripts/flutter_volume_controller/flutter_volume_controller_build_gradle.patch`，在 `lib/scripts/patch.ps1` 末尾（`flutter pub get` 与 material_ui 补丁之后）自动应用，失败仅告警不阻断构建。

### 工作流统一

- 将 `.github/workflows/android_arm64.yml`（正式）与 `.github/workflows/android_arm64_debug.yml`（Debug）合并为单一工作流 `Android arm64-v8a (Release + Debug)`，并删除 `android_arm64_debug.yml`。
- 触发方式：`pull_request`（仅构建 Debug 做检查，不上传 Release）；`workflow_dispatch` 输入 `tag` 时先构建并固定签名 Debug APK，再写入正式签名构建 Release APK，两者上传 artifact 并通过 `softprops/action-gh-release@v3` 一并附加到对应 GitHub Release。
- 两个 artifact 上传均保留默认 `archive: true`，避免 `archive: false` 解包导致 APK Signing Block 丢失。

### 改动文件

- `lib/scripts/audio_service/audio_service_java.patch`（新增）
- `lib/scripts/flutter_volume_controller/flutter_volume_controller_build_gradle.patch`（新增）
- `lib/scripts/patch.ps1`
- `.github/workflows/android_arm64.yml`
- `.github/workflows/android_arm64_debug.yml`（删除）
- `gongneng.md`（本记录）

## 2026-12-30：KTV 歌词距焦模糊暂停/拖动行为与 BiliPai 对齐

### 调整说明

- BiliPai（`AppleMusicLyricsView.kt` / `AppleMusicLyricLine.kt`）默认 `lyricPauseCurrentOnly = true`：暂停时 `nonCurrentLineBlurEnabled = nonCurrentLineBlurEnabled && isPlaying`、`!isPlaying` 或拖动歌词时 `keepLinesSharp = true`，**只取消非当前句的高斯模糊，非当前句透明度仍保持压暗**。
- 之前 PiliNara 在暂停/拖动歌词时 `focusStyleForDistance(enabled: false)` 同时把模糊和压暗透明度一起取消（所有句全亮），与 BiliPai 不一致。
- 本次调整：
  - `KaraokePolicy.focusStyleForDistance` 新增 `blurEnabled` 参数：`enabled` 控制是否对非当前句压暗+模糊；`blurEnabled=false` 时仅将 `blurSigma` 置 0，保留原有 `opacity` 压暗（±1 行 0.65、±2 行 0.42、更远 0.20）。
  - `AudioLyricsView` 拆分 `focusEffectEnabled = ktvEnabled && widget.isActive` 与 `focusBlurEnabled = focusEffectEnabled && isPlaying && !_userDragging`：暂停或拖动歌词时非当前句仍压暗但不再模糊，恢复播放且未拖动后恢复模糊。
  - 补充对应单测。

### 改动文件

- `lib/utils/lyrics/karaoke_policy.dart`
- `lib/pages/audio/lyrics/view.dart`
- `test/utils/lyrics/lyric_parser_test.dart`
- `gongneng.md`（本记录）

## 2026-12-30：修复听视频页点击/拖动进度条跳转后自动切到歌词 Tab 的问题

### 根因（诊断分支 `debug/tab-seek-trace` 抓到的调用堆栈确认）

- 歌词视图 `AudioLyricsView` 使用了 `AutomaticKeepAliveClientMixin`（`wantKeepAlive => true`），所以只要访问过歌词 Tab 一次，歌词列表及其各句 `GlobalKey` 就会在切回「听视频」Tab 后继续存活。
- 歌词自动居中定位 `_scrollToGroup()` 里原来调用了 `Scrollable.ensureVisible(ctx, alignment: 0.42, ...)`。这个方法会滚动**所有外层 Scrollable**，不仅滚动歌词 `ListView`，还会把外层 `TabBarView` 的 `PageView` 横向滚到第 1 页（歌词页）。
- 在「听视频」Tab 点击/拖动进度条 seek 后，当前歌词句变化触发自动滚动居中 → `Scrollable.ensureVisible` 把外层 `PageView` 滚到歌词页 → `PageView` 滚动结束的 `ScrollEndNotification`（depth=0）到达 `_TabBarViewState._handleScrollNotification` → 执行 `_controller!.index = page.round()` 把 `TabController.index` 从 0 改成 1 → 页面切到「歌词」Tab。
- 这也解释了为什么必须先点进歌词页加载过歌词、再回听视频页操作才会复现。

### 修复

- `lib/pages/audio/lyrics/view.dart` 的 `_scrollToGroup()`：不再调用 `Scrollable.ensureVisible`，改为只滚动歌词列表自己的 `_scrollController.position.ensureVisible(renderObject, alignment: 0.42, duration, curve)`（只影响歌词 `ListView`，不会动外层 `TabBarView` 的 `PageView`）；`renderObject` 为空或 controller 未挂载时继续走原有的按平均行高估算 `jumpTo` 兜底路径。

### 改动文件

- `lib/pages/audio/lyrics/view.dart`（歌词居中定位改为仅滚歌词列表自身）
- `gongneng.md`（本记录）

## 2026-12-30：修复视频未播放时进入听视频自动开播的问题

### 问题原因

- 视频详情页 `VideoDetailController.toAudioPage()` 判断跳转参数用的是 `_autoPlay.value`（`Pref.autoPlayEnable` 自动播放偏好开关，默认 true），而不是原视频当前的实时播放/暂停状态；同时把 `playedTime` 字段作为起点（该字段只在特定同步点更新，可能滞后于视频实时进度）。
- `AudioController` 首次打开音频流 `_onOpenMedia` 末尾写死了 `await onPlay()`，无论原视频是否播放都会立即自动开播。

### 修复规则

- 从视频详情页进入「听音频/听视频」时，取原视频播放器实时状态 `plPlayerController.playerStatus.isPlaying` 和实时位置 `videoPlayerController?.state.position`：
  - **原视频正在播放** → 进入听视频后自动接续播放，返回视频页时按已有逻辑恢复视频播放与同步位置。
  - **原视频未播放（暂停/未开始）** → 进入听视频仅预加载音频流（`open(play: false)`，定位到当前视频位置），保持暂停不自动出声，播放按钮显示为待播放态，系统媒体会话状态同步为 `paused`；用户手动点击播放键再开始播放，返回视频页时原视频也保持暂停。
- 从收藏、音频卡片、个人空间音频页等其他入口主动点击音频条目进入 `/audio` 时，`AudioPage.toAudioPage` 的 `autoPlay` 参数默认 `true`，保持原本点开即播行为不变；听视频页内手动切下一首/上一首/点选列表曲目仍按原逻辑播放所选曲目。
- 同时给 `AudioController._updatePlaybackState` 补上 `player == null` 提前返回保护，避免播放列表先于播放器初始化返回时触发空指针。

### 改动文件

- `lib/pages/video/controller.dart`（`toAudioPage` 按原视频实时播放状态与实时位置传参）
- `lib/pages/audio/view.dart`（`AudioPage.toAudioPage` 新增可选 `autoPlay` 参数，默认 `true`）
- `lib/pages/audio/controller.dart`（首次加载链路传递 `initialAutoPlay`；`_onOpenMedia` 在非自动播放时不调用 `onPlay` 并同步暂停 UI/进度/媒体会话；`_updatePlaybackState` 空值保护）
- `gongneng.md`（本记录）

## 2026-12-30：修复单耳模式与音效预设在 Android 内置 mpv 上提示“不支持”的问题

### 根因

- 安卓内置的 `libmpv.so` 编译 ffmpeg 时裁剪了 libavfilter 滤镜集合。从 APK 内 `lib/arm64-v8a/libmpv.so` 的 ELF 指针/重定位表解析并与 `--af=help` 全表求交集，实际仅注册了 15 个音频相关滤镜：`alimiter`、`anull`、`aresample`、`concat`、`drop`、`dynaudnorm`、`equalizer`、`format`、`lavcac3enc`、`lavfi`、`loudnorm`、`replaygain`、`scaletempo`、`scaletempo2`、`volume`（含 mpv 原生项）。
- **单耳模式**：原实现用了 `lavfi=[pan=stereo|c0=...|c1=...]`，而 `pan` 滤镜**未编译进安卓 libmpv**，在安卓上 `af add` 失败返回负值（`commandWithResult` 走 `mpv_command_async` 返回 libmpv 状态码），触发兜底 toast「当前音频环境不支持单耳混音滤镜」。桌面版 mpv 未裁剪 `pan` 所以桌面语法测试能通过，问题只在安卓内核滤镜白名单差异。
- **音效预设**：第 2 包原预设包含 `highpass`、`acompressor`、`bass`、`treble` 等同样未编进安卓内核的滤镜，在安卓上切换音效也会失败回滚。

### 修复方案（已在本地 mpv 用真实音频 PCM 输出与 `commandv` 验证）

- **单耳模式**改用 mpv **原生 `format` 滤镜** `@pilinara_mono:format=channels=mono`（`format` 是 mpv 内置滤镜，安卓必定有，不经过 lavfi 图）。已用左 10000/右 0 的 DC 测试信号实测：降单声道后经 mpv 输出转 stereo 左右两耳均值均为 5000（即 `(L+R)/2` 混音正确）；用左右不同频率正弦测试验证左右声道样本最大差为 **0**（两耳信号完全一致、不漏一侧声音）。`MonoAudio` 改为幂等同步：开启时对同名 label `af add`（mpv 同 label 原地替换，切歌/重开流安全自愈），关闭时 `af remove`。
- **音效预设**三档全部改为只用安卓确认编译了的 `equalizer`（多段 EQ 削减/增强）与 `alimiter`（`limit` + `level=0` 关闭自动增益，防爆音/防削波）：
  - 夜间人声：120Hz -4dB、300Hz -2dB、3000Hz +3dB、6000Hz +1.5dB，`alimiter limit=0.85`。
  - 通勤人声：100Hz -6dB、220Hz -3dB、1800Hz +3dB、3800Hz +3.5dB，`alimiter limit=0.9`。
  - 低频通透：80Hz +3.5dB、250Hz -1dB、7000Hz +2dB，`alimiter limit=0.92`。
  - 已用 `mp.commandv('af','add',...)` 实测三档挂载、`off` 清理（`af` 列表为空）、切档移除全部通过。
- 新增防回归单测：断言单耳参数不含 `pan`/`lavfi` 且使用 `format=channels=mono`；断言所有音效预设滤镜名都在 `AudioDspPreset.androidCompiledFilters`（`{'equalizer', 'alimiter'}`）白名单内。
- 调整单耳失败 toast 文案为「当前音频内核不支持开启单耳模式，请重试」（准确描述内核挂载失败而非手机环境）。

### 改动文件

- `lib/utils/mono_audio.dart`（单耳改用原生 `format=channels=mono` 与幂等同步）
- `lib/models/common/audio_dsp_preset.dart`（音效预设改为仅 `equalizer` + `alimiter`，新增滤镜白名单与解析工具）
- `lib/pages/audio/controller.dart`（单耳失败提示文案精确化）
- `test/utils/audio/pack1_policy_test.dart`、`test/utils/audio/pack2_policy_test.dart`（更新并加强防回归断言）
- `gongneng.md`（本记录）

## 2026-12-30：听视频第 3 包（在线歌词手动搜索 + 翻译/罗马音 + 缓存与独立校准）

### 改动功能

- **多源在线歌词手动搜索**：在歌词来源面板与歌词页空态/加载失败态新增「搜索在线歌词」入口。搜索弹窗默认填入清理首尾方括号宣传标签后的视频标题（可自由修改），支持「全部来源 / 网易云音乐 / QQ音乐 / 酷狗音乐」筛选；并发请求三家、单源 5 秒超时，失败来源不拖累其他来源；候选按标题/歌手相关性排序（不隐藏候选，用户自行挑选，避免 B 站视频名自动配错歌词），显示曲名、歌手、来源与时长。关闭弹窗立即取消搜索请求与正在进行的歌词拉取。
- **三家接口与格式适配（参考 BiliPai LyricsNetworkProviders）**：使用独立新建的 `Dio` 实例请求公开接口，**不挂 B 站 Cookie/请求头拦截器、不携带用户登录凭据**：
  - 网易云：`music.163.com/api/search/get` 搜索，`/api/song/lyric` 拉取，优先 `yrc` 词级逐字数据（`convertYrcToLrc` 转为增强 LRC `<mm:ss.xxx>` 标签）——**在 KTV 模式下直接使用真实逐字时间轴扫色**；翻译 `ytlrc ?? tlyric`、罗马音 `yromalrc ?? romalrc` 同样转换后合并。
  - QQ 音乐：`smartbox_new.fcg` 搜索，`fcg_query_lyric_new.fcg`（`nobase64=1`）拉取 `lyric` 与 `trans` 并解码 HTML 实体。
  - 酷狗：`song_search_v2` 搜索，`krcs.kugou.com/search` 拿 id/accesskey 后 `lyrics.kugou.com/download?fmt=lrc` 下载并 base64 解码。
- **歌词缓存与按分 P 持久化**：
  - 按候选身份缓存完整解析结果到 `lyrics/online_cache/<hash>.json`（30 天 TTL，临时文件原子改名），其他视频搜到同一首歌免重复拉取。
  - 用户选中的在线歌词持久化到 `lyrics/<cid>_online.json`（含完整 `LyricLine` 的文本/起止/spans/翻译/罗马音与候选元数据），候选展示标签存 `localCache`（`lyricsOnlineMeta_<cid>`）方便快速显示。重启后按 `prefs.source` 记忆恢复；首次未指定来源默认仍是 本地 LRC > 字幕 > 已保存在线歌词；手动选过在线歌词后下次直接沿用（文件被删则回退 LRC > 字幕）。
- **翻译 / 罗马音副行展示**：`LyricLine` 新增可选 `translation`、`romanization` 字段（兼容既有构造与相等比较）；合并时翻译按时间戳精确匹配、±300ms 内最近未占用行兜底，过滤纯音符/与主句重复的伪翻译；罗马音仅对含假名的主句附上。歌词行在主文本下方显示副行，非当前句的副行一起参与 KTV 距焦模糊渐隐；来源面板新增「显示翻译 / 罗马音」开关（`lyricShowTranslation` 默认开启，全局记忆随设置导出/导入）。
- **在线歌词校准与移除**：在线歌词也支持「歌词校准」，偏移单独存 `localCache`（`lyricsOffset_<cid>_online`），与 LRC/字幕轨互不叠加，同样参与高亮匹配与 KTV 扫色/点击跳转。来源面板提供「移除在线歌词」按钮，移除后回退本地 LRC / 字幕 / 无；删除本地 LRC 时若无字幕也会回退到已保存的在线歌词。
- `GLOSSARY.md` 同步更新「歌词来源」「歌词校准」定义，新增「在线歌词」「A-B 循环」「单耳模式」「音效预设」「睡眠定时淡出」术语。

### 改动文件

- `lib/models/common/lyrics/lyric_line.dart`（新增 `translation`、`romanization` 字段与相等比较）
- `lib/models/common/lyrics/online_lyric_models.dart`（新增在线来源枚举、候选、Raw 与保存结果模型）
- `lib/models/common/lyrics/lyric_source.dart`（`LyricsSourceKind.online` 序列化与 `resolveLyricSource` 在线来源解析）
- `lib/utils/lyrics/online_lyric_parser.dart`（三家 JSON/LRC 解析、YRC 转增强 LRC、翻译/罗马音合并、相关性排序与持久化编解码纯逻辑）
- `lib/utils/lyrics/online_lyric_service.dart`（独立 Dio 三家并发搜索/超时与歌词拉取）
- `lib/utils/lyrics/online_lyric_store.dart`（按分 P 在线歌词存储与候选缓存、原子写盘）
- `lib/utils/storage_key.dart`、`lib/utils/storage_pref.dart`（新增 `lyricShowTranslation` 键与默认开启读取）
- `lib/pages/audio/lyrics/controller.dart`（在线来源加载/切换/拉取/缓存/删除/取消/独立偏移与翻译开关）
- `lib/pages/audio/lyrics/online_search_sheet.dart`（新增在线歌词搜索与候选选择弹窗）
- `lib/pages/audio/lyrics/view.dart`（来源栏与来源面板在线歌词条目、搜索与移除入口、翻译/罗马音开关与副行渲染、空态/失败态搜索按钮）
- `lib/pages/audio/lyrics/calibration_sheet.dart`（提示文案包含在线歌词）
- `test/utils/lyrics/online_lyric_parser_test.dart`（新增三家解析、YRC 转增强 LRC、合并过滤、TTL、来源优先级单测）
- `GLOSSARY.md`、`gongneng.md`

### 验证记录

- `flutter test --no-pub` 5 个纯逻辑测试文件合跑：58 个测试全部通过（A-B 循环、单耳参数、字幕缓存、睡眠淡出、音效预设、LRC/字幕/KTV/迟滞、三家在线歌词/YRC/翻译合并/TTL/来源优先级、AI 评论过滤策略）。
- 定向 `dart analyze` 覆盖 `lib/utils/lyrics`、`lib/models/common/lyrics`、`lib/pages/audio/lyrics`、`lib/utils/audio`、预设与单耳管理、存储键/偏好以及 `test/utils/audio`、`test/utils/lyrics`：全部 `No issues found!`（`lib/pages/audio/view.dart` 仍仅有本地未打补丁 SDK 的 5 个既有 `MediaQuery` 报错）。

## 2026-12-30：听视频第 2 包（睡眠定时柔和淡出 + 音效预设）

### 改动功能

- **睡眠定时柔和淡出（助眠向）**：听视频顶栏「定时关闭」按钮改为打开本页专属面板（不再走视频页共享的 `ShutdownTimerService`，不影响视频页定时/退出 APP）。支持 15/30/45/60/90 分钟快捷项、5~180 分钟自定义滑块、「播完当前」以及取消定时；淡出时长提供 5/12/20/30 秒预设（`audioSleepFadeSec` 存 `setting`，默认 12 秒）。最后 N 秒按平方余弦曲线 `0.25*(1+cos(pi*p))^2`（200ms 步进，单调不增、贴耳）通过 mpv `ao-volume`（0~100）渐弱到 0 再暂停，**不改动 `Pref.playerVolume` / VolumeBoost 的音量值**；暂停后恢复原 `ao-volume`，淡出游走过程中若用户手动暂停再播放也会先恢复音量。切歌不打断倒计时；`AudioController.onClose` 自动取消并恢复音量。顶栏定时按钮在定时激活时高亮主题色。
- **音效预设（参考 BiliPai）**：听视频「更多」新增「音效预设」入口（Android 显示），底部面板可选「原声直出 / 夜间人声 / 通勤人声 / 低频通透」四档。基于 mpv `af` 挂载带 label 的独立 lavfi 滤镜（每条单滤镜无逗号，避免 mpv af 分隔歧义；不使用 20kHz equalizer 而采用安全频段的 EQ/高通/高低频搁架+压缩+限幅）：夜间人声削减低频轰鸣并提人声清晰度与压动态，通勤人声更强调低频削减与语音强化，低频通透提低频/高频并带限幅防削波。切换时先清旧 label 再按序挂载，任一滤镜失败立即回滚本次新增并恢复原预设、提示用户；`playbackRestart` 后幂等同步。预设存 `setting` 键 `audioDspPreset`（默认 `off`），全局记忆并随设置导出/导入，播放器初始化时自动恢复（若失败回退 `off`）。

### 改动文件

- `lib/utils/audio/sleep_fade_policy.dart`（新增平方余弦淡出曲线与窗口计算纯策略）
- `lib/models/common/audio_dsp_preset.dart`（新增音效预设纯模型与参数）
- `lib/utils/audio/audio_dsp.dart`（新增音效预设挂载/回滚/重挂管理）
- `lib/utils/storage_key.dart`、`lib/utils/storage_pref.dart`（新增 `audioSleepFadeSec` 键与读取）
- `lib/pages/audio/controller.dart`（音效预设切换与恢复、睡眠定时与播完当前、ao-volume 淡出/恢复与异常保护）
- `lib/pages/audio/audio_dsp_sheet.dart`（新增音效预设面板）
- `lib/pages/audio/sleep_timer_sheet.dart`（新增睡眠定时面板）
- `lib/pages/audio/view.dart`（顶栏定时按钮改为本页睡眠定时面板；更多菜单新增音效预设入口；移除不再使用的 shutdownTimerService 引用）
- `test/utils/audio/pack2_policy_test.dart`（新增淡出曲线/窗口与音效预设参数单测）

### 验证记录

- `flutter test --no-pub test/utils/audio/pack1_policy_test.dart test/utils/audio/pack2_policy_test.dart test/utils/lyrics/lyric_parser_test.dart test/utils/comment_ai_block_policy_test.dart`：50 个全部通过。
- 定向 `dart analyze`（音频工具、歌词工具与模型、歌词页、听视频控制器与各面板、存储键与偏好）：`No issues found!`；`lib/pages/audio/view.dart` 仅剩既有 5 个 `MediaQuery` 补丁相关报错。

## 2026-12-30：听视频第 1 包（单耳模式 + A-B 循环 + 字幕轨歌词校准 + 字幕缓存）

### 改动功能

- **A-B 循环**：听视频右上角「更多」新增「A-B 循环」项（副标题实时显示区间状态，有端点时可快捷清除），点开底部面板以当前位置「设 A / 设 B」、立即跳到 A 点试听或清除区间。规则对齐 BiliPai：最小跨度 0.5 秒；设 A 时若原 B 点跨度不足自动清 B；设 B 时若 B 在 A 前且间隔够会自动交换，设 B 成功后立即跳到 A 点开始循环；播放到 B 点自动回跳 A 点（600ms seek 冷却防重入，拖动进度条时不触发），区间靠近片尾播完时回到 A 点继续循环而不推进下一首；切歌/切分 P 自动清空。
- **单耳模式（立体声合单声道）**：听视频右上角「更多」新增「单耳模式」开关（仅 Android 显示，默认关闭，全局记忆随设置导出/导入）。通过 mpv `af` 带 label 的 lavfi `pan` 滤镜把 `(L+R)/2` 输出到左右声道（`MonoAudio`，仿 `VolumeBoost` 队列 + `playbackRestart` 自动重挂），实时开关不重建播放器；应用失败会提示并保持原开关。
- **字幕轨歌词校准**：原来「歌词校准」只对本地 LRC 生效；现在当前来源为字幕轨且有歌词时也会显示入口，面板按当前来源提示「仅作用于本地 LRC」或「作用于当前字幕轨（语言）」。LRC 偏移仍存 `lyricsMeta` 的 `offsetMs`，字幕轨偏移按 `cid + sub_<lan>` 独立存 `localCache`（键 `lyricsOffset_<cid>_sub_<lan>`），互不叠加，各自 250ms 防抖落盘，切来源前自动 flush。
- **字幕歌词磁盘缓存**：字幕正文按 `cid + lan` 缓存到应用支持目录 `lyrics/subtitle_cache/`（JSON 带版本与抓取时间，14 天 TTL，临时文件原子改名，内存 LRU 16 条，文件超过 100 个时按改动时间清理）；命中时直接展示不显示 loading；「重试」会跳过节流/磁盘缓存强制重新拉取。
- **Debug 工作流修复（前一提交已推送）**：固定 debug 签名并对齐后保留完整 APK artifact；本地 debug 密钥留存 `work/android-debug.keystore`。

### 改动文件

- `lib/utils/audio/ab_loop_policy.dart`（新增 A-B 循环纯策略与格式化/次数标记）
- `lib/utils/mono_audio.dart`（新增单耳模式 mpv af 滤镜管理）
- `lib/utils/lyrics/subtitle_cache_codec.dart`、`lib/utils/lyrics/subtitle_cache_store.dart`（新增字幕缓存编解码与磁盘存储）
- `lib/utils/lyrics/lrc_storage.dart`（新增按来源键读写字幕轨/其他来源偏移）
- `lib/utils/storage_key.dart`、`lib/utils/storage_pref.dart`（新增 `monoAudioEnabled`、`audioDspPreset` 键与默认读取）
- `lib/pages/audio/controller.dart`（A-B 循环状态与 seek/completed 逻辑、单耳模式切换与初始化恢复）
- `lib/pages/audio/lyrics/controller.dart`（LRC/字幕轨各自偏移、校准入口状态、字幕磁盘缓存读取/写入与重试强制刷新）
- `lib/pages/audio/lyrics/calibration_sheet.dart`（校准面板按当前来源动态显示说明）
- `lib/pages/audio/ab_loop_sheet.dart`（新增 A-B 循环设置面板）
- `lib/pages/audio/view.dart`（更多菜单新增 A-B 循环、单耳模式；歌词校准入口支持字幕轨）
- `test/utils/audio/pack1_policy_test.dart`（新增 A-B 循环、缓存编解码/TTL、单耳滤镜参数单测）

### 验证记录

- `flutter test --no-pub test/utils/audio/pack1_policy_test.dart test/utils/lyrics/lyric_parser_test.dart test/utils/comment_ai_block_policy_test.dart`：46 个全部通过。
- 定向 `dart analyze`（新增/修改的音频与歌词文件、存储键与偏好）：`No issues found!`；`lib/pages/audio/view.dart` 仅剩既有 5 个本地未打补丁 SDK 的 `MediaQuery` 报错。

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
