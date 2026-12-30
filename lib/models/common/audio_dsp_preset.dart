// 听视频音效预设（参考 BiliPai PlayerAudioEffectPreset，适配 mpv lavfi af 滤镜）。
// 纯 Dart 模型；每个滤镜参数单独作为一条 lavfi（不含逗号），通过独立 label 挂载/移除，
// 避免 mpv af 列表逗号分隔歧义，也避免 20kHz equalizer 逼近采样 Nyquist 的兼容问题。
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
    description: '削减低频轰鸣并平滑动态，人声更清晰、不怕突然爆音',
    filters: [
      '@pilinara_dsp_0:lavfi=[highpass=f=70]',
      '@pilinara_dsp_1:lavfi=[equalizer=f=150:w=1.2:t=q:g=-3]',
      '@pilinara_dsp_2:lavfi=[equalizer=f=3000:w=1.2:t=q:g=2.5]',
      '@pilinara_dsp_3:lavfi=[acompressor=threshold=0.1:ratio=3:attack=20:release=200:makeup=1.3]',
      '@pilinara_dsp_4:lavfi=[alimiter=limit=0.98:level=0]',
    ],
  ),
  commuteVoice(
    storageKey: 'commute_voice',
    label: '通勤人声',
    description: '更强调削减环境低频与提高语音频段，嘈杂环境小音量也听得清',
    filters: [
      '@pilinara_dsp_0:lavfi=[highpass=f=65]',
      '@pilinara_dsp_1:lavfi=[equalizer=f=120:w=1:t=q:g=-4.5]',
      '@pilinara_dsp_2:lavfi=[equalizer=f=2600:w=1.2:t=q:g=3]',
      '@pilinara_dsp_3:lavfi=[acompressor=threshold=0.08:ratio=3:attack=15:release=180:makeup=1.4]',
      '@pilinara_dsp_4:lavfi=[alimiter=limit=0.98:level=0]',
    ],
  ),
  bassAir(
    storageKey: 'bass_air',
    label: '低频通透',
    description: '适度提升低频弹性与高频空气感，适合听歌，带限幅防削波',
    filters: [
      '@pilinara_dsp_0:lavfi=[bass=g=3:f=110]',
      '@pilinara_dsp_1:lavfi=[treble=g=2:f=6500]',
      '@pilinara_dsp_2:lavfi=[alimiter=limit=0.95:level=0]',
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

  static AudioDspPreset fromStorageKey(String? raw) {
    for (final p in AudioDspPreset.values) {
      if (p.storageKey == raw) return p;
    }
    return AudioDspPreset.off;
  }

  static String labelOf(String storageKey) => fromStorageKey(storageKey).label;

  /// 所有可能挂载的标签（用于清理残留滤镜，忽略不存在时的返回码）。
  static const List<String> allLabels = [
    '@pilinara_dsp_0',
    '@pilinara_dsp_1',
    '@pilinara_dsp_2',
    '@pilinara_dsp_3',
    '@pilinara_dsp_4',
  ];
}
