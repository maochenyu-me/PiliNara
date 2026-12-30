// 听视频音效预设（适配 mpv 安卓裁剪版 ffmpeg 可用滤镜集）。
// 安卓内置 libmpv 仅编译了 alimiter/anull/aresample/dynaudnorm/equalizer/loudnorm 等少数
// libavfilter 音频滤镜（highpass、acompressor、bass、treble、pan 均未编译），因此预设统一只用
// 确定存在的 equalizer（多段 EQ）与 alimiter（限幅防爆音/防削波）。
// 每个滤镜参数单独作为一条 lavfi（不含逗号），通过独立 label 挂载/移除，避免 mpv af 分隔歧义。
enum AudioDspPreset {
  off(
    storageKey: 'off',
    label: '原声直出',
    description: '不做额外音效处理',
    filters: [],
  ),
  nightVoice(
    storageKey: 'night_voice',
    label: '夜间人声',
    description: '削减低频轰鸣并提升人声清晰度，限幅防止突然爆音',
    filters: [
      '@pilinara_dsp_0:lavfi=[equalizer=f=120:w=1:t=q:g=-4]',
      '@pilinara_dsp_1:lavfi=[equalizer=f=300:w=1.2:t=q:g=-2]',
      '@pilinara_dsp_2:lavfi=[equalizer=f=3000:w=1.4:t=q:g=3]',
      '@pilinara_dsp_3:lavfi=[equalizer=f=6000:w=1.2:t=q:g=1.5]',
      '@pilinara_dsp_4:lavfi=[alimiter=limit=0.85:level=0]',
    ],
  ),
  commuteVoice(
    storageKey: 'commute_voice',
    label: '通勤人声',
    description: '更强调削减低频环境轰鸣与强化语音频段，嘈杂环境小音量也听得清',
    filters: [
      '@pilinara_dsp_0:lavfi=[equalizer=f=100:w=1:t=q:g=-6]',
      '@pilinara_dsp_1:lavfi=[equalizer=f=220:w=1:t=q:g=-3]',
      '@pilinara_dsp_2:lavfi=[equalizer=f=1800:w=1.3:t=q:g=3]',
      '@pilinara_dsp_3:lavfi=[equalizer=f=3800:w=1.2:t=q:g=3.5]',
      '@pilinara_dsp_4:lavfi=[alimiter=limit=0.9:level=0]',
    ],
  ),
  bassAir(
    storageKey: 'bass_air',
    label: '低频通透',
    description: '适度提升低频弹性与高频空气感，适合听歌，带限幅防削波',
    filters: [
      '@pilinara_dsp_0:lavfi=[equalizer=f=80:w=1.2:t=q:g=3.5]',
      '@pilinara_dsp_1:lavfi=[equalizer=f=250:w=1:t=q:g=-1]',
      '@pilinara_dsp_2:lavfi=[equalizer=f=7000:w=1.2:t=q:g=2]',
      '@pilinara_dsp_3:lavfi=[alimiter=limit=0.92:level=0]',
    ],
  );

  const AudioDspPreset({
    required this.storageKey,
    required this.label,
    required this.description,
    required this.filters,
  });

  final String storageKey;
  final String label;
  final String description;
  final List<String> filters;

  /// 预设中允许使用的 lavfi 滤镜白名单（Android 内置 libmpv 已编译的滤镜子集）。
  static const Set<String> androidCompiledFilters = {'equalizer', 'alimiter'};

  /// 从单条 lavfi 滤镜参数中提取滤镜名（如 `...:lavfi=[equalizer=f=..]` -> `equalizer`）。
  static String filterNameOf(String spec) {
    final start = spec.indexOf('lavfi=[');
    if (start < 0) return '';
    final rest = spec.substring(start + 'lavfi=['.length);
    final eq = rest.indexOf('=');
    return eq > 0 ? rest.substring(0, eq) : rest;
  }

  static AudioDspPreset fromStorageKey(String? raw) {
    for (final p in AudioDspPreset.values) {
      if (p.storageKey == raw) return p;
    }
    return AudioDspPreset.off;
  }

  static String labelOf(String storageKey) => fromStorageKey(storageKey).label;

  /// 所有可能挂载的标签（用于清理残留滤镜，mpv 移除不存在 label 亦返回成功）。
  static const List<String> allLabels = [
    '@pilinara_dsp_0',
    '@pilinara_dsp_1',
    '@pilinara_dsp_2',
    '@pilinara_dsp_3',
    '@pilinara_dsp_4',
  ];
}
