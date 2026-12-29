import 'package:flutter/material.dart';

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/vela_controls.dart';
import '../../design/vela_surface.dart';
import 'karaoke_sweep_text.dart';

/// 贴底纤薄迷你播控条状态模型（纯 Dart，零外部 SDK 依赖）。
@immutable
class MiniAudioPlaybackState {
  const MiniAudioPlaybackState({
    required this.speakerName,
    required this.currentLineText,
    this.expressiveText,
    this.emotion,
    this.direction,
    this.playbackRate = 1.0,
    this.speakerAvatar,
    this.voiceName,
    this.isPlaying = false,
    this.isLoading = false,
    this.continuousPlay = true,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.currentIndex,
    this.totalCount,
  });

  final String speakerName;

  /// 纯净台词（`spokenText`），原位主播控条始终只渲染此文本。
  final String currentLineText;

  /// 可选表现标签台词（带 Fish Audio / MiMo 标记），仅在句尾小抽屉查看微调。
  final String? expressiveText;
  final String? emotion;
  final String? direction;
  final double playbackRate;
  final ImageProvider? speakerAvatar;
  final String? voiceName;
  final bool isPlaying;
  final bool isLoading;
  final bool continuousPlay;
  final Duration position;
  final Duration duration;
  final int? currentIndex;
  final int? totalCount;

  double get progress {
    if (duration <= Duration.zero) return 0;
    return (position.inMicroseconds / duration.inMicroseconds).clamp(0.0, 1.0);
  }
}

/// 贴合底部输入舱上方的纤薄磨砂迷你播控条：
/// - 播放/暂停、说话人微头像、当前句纯净台词、连续播控开关、重配/切声线入口、句尾表现台词小抽屉、关闭
/// - 作为正常流内纤薄条贴合输入舱上方，绝不遮挡阅读正文
class MiniAudioBar extends StatefulWidget {
  const MiniAudioBar({
    super.key,
    required this.state,
    required this.onTogglePlayPause,
    required this.onClose,
    this.clockController,
    this.onToggleContinuous,
    this.onRegenerate,
    this.onSwitchVoice,
    this.onSaveExpressiveText,
    this.maxWidth = 700,
  });

  final MiniAudioPlaybackState state;
  final KaraokeClockController? clockController;
  final VoidCallback onTogglePlayPause;
  final VoidCallback onClose;
  final VoidCallback? onToggleContinuous;
  final VoidCallback? onRegenerate;
  final VoidCallback? onSwitchVoice;
  final void Function(String expressiveText, {bool resynthesize})?
  onSaveExpressiveText;
  final double maxWidth;

  @override
  State<MiniAudioBar> createState() => _MiniAudioBarState();
}

class _MiniAudioBarState extends State<MiniAudioBar> {
  bool _drawerOpen = false;
  late final TextEditingController _expressiveCtrl;

  MiniAudioPlaybackState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _expressiveCtrl = TextEditingController(
      text: widget.state.expressiveText ?? widget.state.currentLineText,
    );
  }

  @override
  void didUpdateWidget(MiniAudioBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.currentLineText != widget.state.currentLineText ||
        oldWidget.state.expressiveText != widget.state.expressiveText) {
      final next = widget.state.expressiveText ?? widget.state.currentLineText;
      if (_expressiveCtrl.text != next) {
        _expressiveCtrl.text = next;
      }
    }
  }

  @override
  void dispose() {
    _expressiveCtrl.dispose();
    super.dispose();
  }

  Widget _buildProgressHairline(VelaTheme theme) {
    Widget barFor(double value) => SizedBox(
      height: 2,
      child: ColoredBox(
        color: theme.border.withValues(alpha: 0.45),
        child: FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: value.clamp(0.0, 1.0),
          child: ColoredBox(color: theme.teaGold),
        ),
      ),
    );

    final ctrl = widget.clockController;
    if (ctrl == null) {
      return barFor(state.progress);
    }
    return AnimatedBuilder(
      animation: ctrl,
      builder: (_, _) => barFor(ctrl.progress),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final speaker = state.speakerName.trim().isEmpty
        ? VelaL10n.stage.narrationLabel
        : state.speakerName.trim();
    final hasCounter =
        state.currentIndex != null &&
        state.totalCount != null &&
        state.totalCount! > 1;
    final hasExpressive =
        state.expressiveText != null && state.expressiveText!.trim().isNotEmpty;

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widget.maxWidth),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final showVoiceLabel = constraints.maxWidth >= 460;

            return VelaFrostedBar(
              key: const Key('vela_mini_audio_bar'),
              padding: EdgeInsets.zero,
              borderRadius: VelaRadius.lg,
              blurSigma: 12,
              borderColor: state.isPlaying ? theme.teaGoldBorder : theme.border,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _buildProgressHairline(theme),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 6, 6),
                    child: Row(
                      children: <Widget>[
                        // 播放 / 暂停按钮
                        Tooltip(
                          message: state.isPlaying
                              ? VelaL10n.audio.pause
                              : VelaL10n.audio.play,
                          child: Material(
                            color: state.isPlaying
                                ? theme.teaGoldSoft
                                : theme.surfaceAlt,
                            shape: CircleBorder(
                              side: BorderSide(
                                color: state.isPlaying
                                    ? theme.teaGoldBorder
                                    : theme.border,
                              ),
                            ),
                            child: InkWell(
                              key: const Key('vela_mini_audio_play_pause'),
                              customBorder: const CircleBorder(),
                              onTap: state.isLoading
                                  ? null
                                  : widget.onTogglePlayPause,
                              child: SizedBox(
                                width: 32,
                                height: 32,
                                child: Center(
                                  child: state.isLoading
                                      ? SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 1.8,
                                            color: theme.teaGold,
                                          ),
                                        )
                                      : Icon(
                                          state.isPlaying
                                              ? Icons.pause_rounded
                                              : Icons.play_arrow_rounded,
                                          size: 18,
                                          color: state.isPlaying
                                              ? theme.teaGold
                                              : theme.ink,
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        // 说话人微头像
                        VelaPortraitFrame(
                          name: speaker,
                          image: state.speakerAvatar,
                          width: 28,
                          height: 28,
                          shape: VelaPortraitShape.circle,
                          goldRim: state.isPlaying,
                        ),
                        const SizedBox(width: 9),
                        // 说话人与当前纯净朗读句片段（严格渲染 spokenText）
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Flexible(
                                    child: Text(
                                      speaker,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: VelaTypography.ui(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        height: 1.2,
                                        color: theme.ink,
                                      ),
                                    ),
                                  ),
                                  if (hasCounter) ...<Widget>[
                                    const SizedBox(width: 6),
                                    Text(
                                      VelaL10n.gallery.compactCounter(
                                        state.currentIndex! + 1,
                                        state.totalCount!,
                                      ),
                                      style: VelaTypography.tabular(
                                        fontSize: 10.5,
                                        color: theme.inkFaint,
                                      ),
                                    ),
                                  ],
                                  if ((state.playbackRate - 1.0).abs() >
                                      0.01) ...<Widget>[
                                    const SizedBox(width: 6),
                                    Text(
                                      '${state.playbackRate.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}x',
                                      style: VelaTypography.tabular(
                                        fontSize: 10.5,
                                        color: theme.teaGold,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 1),
                              Text(
                                state.currentLineText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: VelaTypography.ui(
                                  fontSize: 12,
                                  height: 1.25,
                                  color: theme.inkSoft,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        // 连续播控开关
                        if (widget.onToggleContinuous != null)
                          _MiniAudioIconButton(
                            key: const Key('vela_mini_audio_continuous'),
                            icon: Icons.playlist_play_rounded,
                            tooltip: state.continuousPlay
                                ? VelaL10n.audio.continuousOn
                                : VelaL10n.audio.continuousOff,
                            active: state.continuousPlay,
                            onTap: widget.onToggleContinuous!,
                          ),
                        // 句尾表现台词小抽屉入口（查看/微调带 Fish/MiMo 标签的 expressiveText）
                        if (widget.onSaveExpressiveText != null || hasExpressive)
                          _MiniAudioIconButton(
                            key: const Key('vela_mini_audio_expressive_toggle'),
                            icon: Icons.graphic_eq_rounded,
                            tooltip: VelaL10n.audio.expressiveDrawer,
                            active: _drawerOpen || hasExpressive,
                            onTap: () =>
                                setState(() => _drawerOpen = !_drawerOpen),
                          ),
                        // 重配入口
                        if (widget.onRegenerate != null)
                          _MiniAudioIconButton(
                            key: const Key('vela_mini_audio_regenerate'),
                            icon: Icons.refresh_rounded,
                            tooltip: VelaL10n.audio.regenerateVoice,
                            onTap: widget.onRegenerate!,
                          ),
                        // 切声线入口
                        if (widget.onSwitchVoice != null)
                          showVoiceLabel &&
                                  state.voiceName != null &&
                                  state.voiceName!.trim().isNotEmpty
                              ? Tooltip(
                                  message: VelaL10n.audio.switchVoice,
                                  child: InkWell(
                                    key: const Key(
                                      'vela_mini_audio_switch_voice',
                                    ),
                                    borderRadius: VelaRadius.pillAll,
                                    onTap: widget.onSwitchVoice,
                                    child: Container(
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 2,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: theme.surfaceAlt,
                                        borderRadius: VelaRadius.pillAll,
                                        border: Border.all(color: theme.border),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: <Widget>[
                                          Icon(
                                            Icons.record_voice_over_outlined,
                                            size: 13,
                                            color: theme.teaGold,
                                          ),
                                          const SizedBox(width: 4),
                                          ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              maxWidth: 72,
                                            ),
                                            child: Text(
                                              state.voiceName!,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: VelaTypography.ui(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w500,
                                                height: 1.2,
                                                color: theme.inkSoft,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                )
                              : _MiniAudioIconButton(
                                  key: const Key(
                                    'vela_mini_audio_switch_voice',
                                  ),
                                  icon: Icons.record_voice_over_outlined,
                                  tooltip: VelaL10n.audio.switchVoice,
                                  onTap: widget.onSwitchVoice!,
                                ),
                        // 关闭播控条
                        _MiniAudioIconButton(
                          key: const Key('vela_mini_audio_close'),
                          icon: Icons.close_rounded,
                          tooltip: VelaL10n.audio.stopPlayback,
                          onTap: widget.onClose,
                        ),
                      ],
                    ),
                  ),
                  if (_drawerOpen) ...<Widget>[
                    Divider(height: 1, color: theme.border),
                    Container(
                      key: const Key('vela_mini_audio_expressive_drawer'),
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                      color: theme.surfaceAlt.withValues(alpha: 0.45),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: <Widget>[
                              Text(
                                '表现台词（含 Fish / MiMo 标签，原文保持纯净）',
                                style: VelaTypography.ui(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: theme.inkSoft,
                                ),
                              ),
                              if (state.emotion != null &&
                                  state.emotion!.trim().isNotEmpty)
                                VelaStatusBadge(
                                  label: state.emotion!.trim(),
                                  tone: VelaBadgeTone.gold,
                                ),
                              if (state.direction != null &&
                                  state.direction!.trim().isNotEmpty)
                                Text(
                                  state.direction!.trim(),
                                  style: VelaTypography.ui(
                                    fontSize: 11,
                                    color: theme.inkFaint,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            key: const Key('vela_mini_audio_expressive_field'),
                            controller: _expressiveCtrl,
                            minLines: 1,
                            maxLines: 3,
                            style: VelaTypography.mono(
                              fontSize: 12,
                              color: theme.ink,
                            ),
                            decoration: const InputDecoration(
                              isDense: true,
                              hintText: '如：[soft tone] 台词… 或 (轻声) 台词… [sigh]',
                            ),
                          ),
                          if (widget.onSaveExpressiveText != null) ...<Widget>[
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: <Widget>[
                                VelaPillButton(
                                  key: const Key(
                                    'vela_mini_audio_expressive_save',
                                  ),
                                  label: '保存标注',
                                  size: VelaButtonSize.sm,
                                  variant: VelaButtonVariant.secondary,
                                  onPressed: () {
                                    widget.onSaveExpressiveText!(
                                      _expressiveCtrl.text.trim(),
                                      resynthesize: false,
                                    );
                                  },
                                ),
                                const SizedBox(width: 6),
                                VelaPillButton(
                                  key: const Key(
                                    'vela_mini_audio_expressive_resynth',
                                  ),
                                  label: '保存并重配',
                                  icon: Icons.refresh_rounded,
                                  size: VelaButtonSize.sm,
                                  variant: VelaButtonVariant.gold,
                                  onPressed: () {
                                    widget.onSaveExpressiveText!(
                                      _expressiveCtrl.text.trim(),
                                      resynthesize: true,
                                    );
                                  },
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _MiniAudioIconButton extends StatelessWidget {
  const _MiniAudioIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: VelaRadius.pillAll,
        onTap: onTap,
        child: Container(
          width: 30,
          height: 30,
          decoration: active
              ? BoxDecoration(
                  color: theme.teaGoldSoft,
                  shape: BoxShape.circle,
                  border: Border.all(color: theme.teaGoldBorder),
                )
              : null,
          child: Icon(
            icon,
            size: 16,
            color: active ? theme.teaGold : theme.inkSoft,
          ),
        ),
      ),
    );
  }
}
