import 'dart:convert';

import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import 'media_atelier_widgets.dart';

/// 5 家官方 TTS 语音配置工坊（OpenAI / Fish Audio / MiMo TTS / MiniMax / GPT-SoVITS）
/// + 旁白独立音色 `narratorVoiceId` + STT 语音转写。
class TtsStudioSection extends StatefulWidget {
  const TtsStudioSection({
    super.key,
    required this.settingsController,
    required this.onAddStt,
    this.onEditStt,
    this.isMobileCompact = false,
  });

  final SettingsController settingsController;
  final VoidCallback onAddStt;
  final ValueChanged<ProviderVm>? onEditStt;
  final bool isMobileCompact;

  @override
  State<TtsStudioSection> createState() => _TtsStudioSectionState();
}

class _TtsStudioSectionState extends State<TtsStudioSection> {
  TtsProfileVm? _editing;
  bool _creating = false;

  TtsProfileVm _templateFor(TtsProviderKindVm kind) {
    return switch (kind) {
      TtsProviderKindVm.openAi => const TtsProfileVm(
        id: '',
        name: 'OpenAI TTS',
        providerKind: TtsProviderKindVm.openAi,
        baseUrl: 'https://api.openai.com/v1',
        model: 'gpt-4o-mini-tts',
        voiceId: 'coral',
        narratorVoiceId: 'sage',
        openaiParams: OpenAiTtsParamsVm(model: 'gpt-4o-mini-tts'),
      ),
      TtsProviderKindVm.fishAudio => const TtsProfileVm(
        id: '',
        name: 'Fish Audio S3',
        providerKind: TtsProviderKindVm.fishAudio,
        baseUrl: 'https://api.fish.audio/v1',
        voiceId: '',
        narratorVoiceId: '',
        fishAudioParams: FishAudioParamsVm(
          model: FishAudioModelVm.s3ProFree,
          latency: FishAudioLatencyVm.normal,
          normalize: true,
          emotionTags: true,
        ),
      ),
      TtsProviderKindVm.miMo => const TtsProfileVm(
        id: '',
        name: 'MiMo V2.5 TTS',
        providerKind: TtsProviderKindVm.miMo,
        baseUrl: 'https://api.xiaomimimo.com/v1',
        voiceId: 'mimo_default',
        narratorVoiceId: '白桦',
        mimoParams: MimoParamsVm(
          model: MimoModelVm.mimoV25Tts,
          styleInstruction: '',
          emotionTags: true,
        ),
      ),
      TtsProviderKindVm.miniMax => const TtsProfileVm(
        id: '',
        name: 'MiniMax Speech',
        providerKind: TtsProviderKindVm.miniMax,
        baseUrl: 'https://api.minimax.chat/v1',
        voiceId: 'female-shaonv',
        narratorVoiceId: 'male-qn-qingse',
        minimaxParams: MiniMaxParamsVm(
          model: 'speech-2.8-hd',
          sampleRate: 32000,
          bitrate: 128000,
        ),
      ),
      TtsProviderKindVm.gptSovits => const TtsProfileVm(
        id: '',
        name: 'GPT-SoVITS 本地',
        providerKind: TtsProviderKindVm.gptSovits,
        baseUrl: 'http://127.0.0.1:9880',
        format: AudioFormatVm.wav,
        gptsovitsParams: GptSovitsParamsVm(
          textLang: 'zh',
          promptLang: 'zh',
          textSplitMethod: 'cut5',
        ),
      ),
    };
  }

  void _openTtsPresetSheet(BuildContext context) {
    final kinds = TtsProviderKindVm.values;
    showVelaSideSheet<void>(
      context: context,
      title: '添加语音引擎',
      subtitle: '选择 5 家官方 TTS 引擎之一快速创建方案',
      width: 400,
      builder: (sheetCtx) {
        final theme = VelaTheme.of(sheetCtx);
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (var i = 0; i < kinds.length; i += 2) ...<Widget>[
                if (i > 0) const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    for (var j = i; j < i + 2; j++) ...<Widget>[
                      if (j > i) const SizedBox(width: 10),
                      if (j < kinds.length)
                        Expanded(
                          child: Material(
                            color: theme.surfaceAlt.withValues(alpha: 0.55),
                            borderRadius: VelaRadius.mdAll,
                            child: InkWell(
                              key: Key('vela_tts_preset_${kinds[j].name}'),
                              borderRadius: VelaRadius.mdAll,
                              onTap: () {
                                final kind = kinds[j];
                                Navigator.of(sheetCtx).pop();
                                setState(() {
                                  _creating = true;
                                  _editing = _templateFor(kind);
                                });
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: VelaRadius.mdAll,
                                  border: Border.all(color: theme.border),
                                ),
                                child: Text(
                                  kinds[j].label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: VelaTypography.ui(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: theme.ink,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      else
                        const Expanded(child: SizedBox.shrink()),
                    ],
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildProfileTile(
    AtelierPalette p,
    TtsProfileVm prof, {
    required bool flat,
  }) {
    final row = Row(
      children: <Widget>[
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: p.fieldFill,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.fieldBorder),
          ),
          child: Icon(Icons.graphic_eq_rounded, size: 18, color: p.amber),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text(
                    prof.name,
                    style: VelaTypography.ui(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: p.ink,
                    ),
                  ),
                  if (prof.isDefault)
                    const VelaStatusBadge(
                      label: '默认朗读',
                      tone: VelaBadgeTone.gold,
                    ),
                  if (prof.hasSecret)
                    const VelaStatusBadge(
                      label: '凭据已存',
                      tone: VelaBadgeTone.success,
                    ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                prof.summaryLine,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: VelaTypography.ui(fontSize: 12, color: p.mutedInk),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Icon(Icons.chevron_right_rounded, size: 18, color: p.mutedInk),
      ],
    );

    if (flat) {
      return Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: Key('vela_tts_profile_card_${prof.id}'),
          onTap: () => setState(() {
            _creating = false;
            _editing = prof;
          }),
          child: Padding(padding: const EdgeInsets.all(12), child: row),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: p.activeTileBg,
        borderRadius: VelaRadius.mdAll,
        child: InkWell(
          key: Key('vela_tts_profile_card_${prof.id}'),
          borderRadius: VelaRadius.mdAll,
          onTap: () => setState(() {
            _creating = false;
            _editing = prof;
          }),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: VelaRadius.mdAll,
              border: Border.all(
                color: prof.isDefault ? p.amberBorder : p.fieldBorder,
                width: prof.isDefault ? 1.2 : 1.0,
              ),
            ),
            child: row,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    final theme = VelaTheme.of(context);
    final ctrl = widget.settingsController;
    final profiles = ctrl.ttsProfiles;
    final sttProviders = ctrl.providersOf(ProviderKind.stt);

    if (_editing != null) {
      return Container(
        key: const Key('vela_tts_studio_panel'),
        decoration: BoxDecoration(
          color: p.paperBg,
          borderRadius: widget.isMobileCompact
              ? BorderRadius.circular(16)
              : VelaRadius.lgAll,
          border: Border.all(color: p.fieldBorder),
        ),
        padding: EdgeInsets.all(widget.isMobileCompact ? 14 : 16),
        child: _TtsProfileEditor(
          key: ValueKey<String>(_creating ? 'new_tts' : _editing!.id),
          initial: _editing!,
          isNew: _creating,
          settingsController: ctrl,
          onBack: () => setState(() {
            _editing = null;
            _creating = false;
          }),
          onSave: (profile, secret) async {
            final saved = await ctrl.saveTtsProfile(
              profile,
              secretPlaintext: secret,
            );
            if (saved != null && mounted) {
              setState(() {
                _editing = null;
                _creating = false;
              });
              return true;
            }
            return false;
          },
          onDelete: _creating
              ? null
              : () async {
                  final target = _editing!;
                  final confirmed = await showVelaConfirmModal(
                    context: context,
                    title: '删除语音方案？',
                    message: '将永久删除「${target.name}」，此操作不可撤销。',
                    confirmLabel: '确认删除',
                    isDanger: true,
                  );
                  if (!confirmed || !mounted) return;
                  final ok = await ctrl.deleteTtsProfile(target.id);
                  if (ok && mounted) {
                    setState(() {
                      _editing = null;
                      _creating = false;
                    });
                  }
                },
        ),
      );
    }

    if (widget.isMobileCompact) {
      return Column(
        key: const Key('vela_tts_studio_panel'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 2, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '语音与 TTS',
                    style: VelaTypography.ui(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: theme.inkSoft,
                    ),
                  ),
                ),
                VelaPillButton(
                  key: const Key('vela_tts_mobile_add_btn'),
                  label: '+ 添加语音',
                  size: VelaButtonSize.sm,
                  variant: VelaButtonVariant.gold,
                  onPressed: () => _openTtsPresetSheet(context),
                ),
              ],
            ),
          ),
          Material(
            color: theme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: theme.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (profiles.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      '尚未配置语音朗读方案',
                      style: VelaTypography.ui(
                        fontSize: 12.5,
                        color: theme.inkSoft,
                      ),
                    ),
                  )
                else
                  for (var i = 0; i < profiles.length; i++) ...<Widget>[
                    if (i > 0) const VelaHairlineDivider(indent: 14),
                    _buildProfileTile(p, profiles[i], flat: true),
                  ],
                const VelaHairlineDivider(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              '语音输入转写 (STT)',
                              style: VelaTypography.ui(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: theme.inkSoft,
                              ),
                            ),
                          ),
                          VelaPillButton(
                            label: '+ 添加 STT',
                            size: VelaButtonSize.sm,
                            variant: VelaButtonVariant.ghost,
                            onPressed: widget.onAddStt,
                          ),
                        ],
                      ),
                      if (sttProviders.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 6),
                        ...sttProviders.map(
                          (s) => Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    '${s.name} · ${s.modelId}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: VelaTypography.ui(
                                      fontSize: 12.5,
                                      color: theme.ink,
                                    ),
                                  ),
                                ),
                                VelaStatusBadge(
                                  label: s.enabled ? '已启用' : '已停用',
                                  tone: s.enabled
                                      ? VelaBadgeTone.success
                                      : VelaBadgeTone.neutral,
                                  dot: s.enabled,
                                ),
                                if (widget.onEditStt != null) ...<Widget>[
                                  const SizedBox(width: 4),
                                  VelaPillButton(
                                    key: Key('vela_provider_edit_${s.id}'),
                                    label: '编辑',
                                    size: VelaButtonSize.sm,
                                    variant: VelaButtonVariant.ghost,
                                    onPressed: () => widget.onEditStt!(s),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return Container(
      key: const Key('vela_tts_studio_panel'),
      decoration: BoxDecoration(
        color: p.paperBg,
        borderRadius: VelaRadius.lgAll,
        border: Border.all(color: p.fieldBorder),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '语音与 TTS（5 家引擎）',
                      style: VelaTypography.editorialTitle(
                        fontSize: 16,
                        color: p.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'OpenAI · Fish Audio · MiMo TTS · MiniMax · GPT-SoVITS，均支持旁白独立音色',
                      style: VelaTypography.ui(fontSize: 12, color: p.mutedInk),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: TtsProviderKindVm.values.map((kind) {
              return VelaPillButton(
                key: Key('vela_tts_preset_${kind.name}'),
                label: '+ ${kind.label}',
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.secondary,
                onPressed: () => setState(() {
                  _creating = true;
                  _editing = _templateFor(kind);
                }),
              );
            }).toList(growable: false),
          ),
          const SizedBox(height: 14),
          if (profiles.isEmpty)
            const VelaEmptyState(
              icon: Icons.record_voice_over_outlined,
              title: '尚未配置语音朗读方案',
              description: '轻点上方任一引擎按钮创建 TTS 方案。',
            )
          else
            ...profiles.map((prof) => _buildProfileTile(p, prof, flat: false)),
          const SizedBox(height: 8),
          Divider(height: 1, color: p.divider),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '语音输入转写 (STT)',
                  style: VelaTypography.ui(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: p.labelInk,
                  ),
                ),
              ),
              VelaPillButton(
                label: '+ 添加 STT',
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.ghost,
                onPressed: widget.onAddStt,
              ),
            ],
          ),
          if (sttProviders.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            ...sttProviders.map(
              (s) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: p.fieldFill,
                    borderRadius: VelaRadius.smAll,
                    border: Border.all(color: p.fieldBorder),
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '${s.name} · ${s.modelId}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: VelaTypography.ui(fontSize: 12.5, color: p.ink),
                        ),
                      ),
                      VelaStatusBadge(
                        label: s.enabled ? '已启用' : '已停用',
                        tone: s.enabled
                            ? VelaBadgeTone.success
                            : VelaBadgeTone.neutral,
                        dot: s.enabled,
                      ),
                      if (widget.onEditStt != null) ...<Widget>[
                        const SizedBox(width: 4),
                        VelaPillButton(
                          key: Key('vela_provider_edit_${s.id}'),
                          label: '编辑',
                          size: VelaButtonSize.sm,
                          variant: VelaButtonVariant.ghost,
                          onPressed: () => widget.onEditStt!(s),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TtsProfileEditor extends StatefulWidget {
  const _TtsProfileEditor({
    super.key,
    required this.initial,
    required this.isNew,
    required this.settingsController,
    required this.onBack,
    required this.onSave,
    this.onDelete,
  });

  final TtsProfileVm initial;
  final bool isNew;
  final SettingsController settingsController;
  final VoidCallback onBack;
  final Future<bool> Function(TtsProfileVm profile, String? secretPlaintext)
  onSave;
  final Future<void> Function()? onDelete;

  @override
  State<_TtsProfileEditor> createState() => _TtsProfileEditorState();
}

class _TtsProfileEditorState extends State<_TtsProfileEditor> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _baseUrlCtrl;
  final TextEditingController _secretCtrl = TextEditingController();
  late final TextEditingController _voiceIdCtrl;
  late final TextEditingController _narratorVoiceIdCtrl;
  late final TextEditingController _speedCtrl;
  late final TextEditingController _volumeCtrl;
  late final TextEditingController _instructionsCtrl;

  // OpenAI TTS
  late final TextEditingController _oaiModelCtrl;
  late final TextEditingController _oaiInstructionsCtrl;
  late final TextEditingController _oaiExtraCtrl;

  // MiMo
  late final TextEditingController _mimoStyleCtrl;

  // MiniMax
  late final TextEditingController _mmGroupIdCtrl;
  late final TextEditingController _mmModelCtrl;
  late final TextEditingController _mmSampleRateCtrl;
  late final TextEditingController _mmBitrateCtrl;
  late final TextEditingController _mmLangBoostCtrl;

  // GPT-SoVITS
  late final TextEditingController _sovTextLangCtrl;
  late final TextEditingController _sovPromptLangCtrl;
  late final TextEditingController _sovRefPathCtrl;
  late final TextEditingController _sovPromptTextCtrl;
  late final TextEditingController _sovSplitMethodCtrl;
  late final TextEditingController _sovTopKCtrl;
  late final TextEditingController _sovTopPCtrl;
  late final TextEditingController _sovTempCtrl;

  late TtsProviderKindVm _providerKind;
  late AudioFormatVm _format;
  late bool _isDefault;
  late FishAudioParamsVm _fish;
  late MimoParamsVm _mimo;
  bool _mimoTargetNarrator = false;
  bool _saving = false;
  final VelaDirtyTracker _dirty = VelaDirtyTracker();
  bool _confirmingBack = false;

  String _currentSnapshot() => jsonEncode(<Object?>[
    _providerKind.name,
    _format.name,
    _isDefault,
    _fish.model.name,
    _fish.latency.name,
    _fish.normalize,
    _fish.emotionTags,
    _mimo.model.name,
    _mimo.emotionTags,
    _nameCtrl.text,
    _baseUrlCtrl.text,
    _secretCtrl.text,
    _voiceIdCtrl.text,
    _narratorVoiceIdCtrl.text,
    _speedCtrl.text,
    _volumeCtrl.text,
    _instructionsCtrl.text,
    _oaiModelCtrl.text,
    _oaiInstructionsCtrl.text,
    _oaiExtraCtrl.text,
    _mimoStyleCtrl.text,
    _mmGroupIdCtrl.text,
    _mmModelCtrl.text,
    _mmSampleRateCtrl.text,
    _mmBitrateCtrl.text,
    _mmLangBoostCtrl.text,
    _sovTextLangCtrl.text,
    _sovPromptLangCtrl.text,
    _sovRefPathCtrl.text,
    _sovPromptTextCtrl.text,
    _sovSplitMethodCtrl.text,
    _sovTopKCtrl.text,
    _sovTopPCtrl.text,
    _sovTempCtrl.text,
  ]);

  Future<bool> _confirmLeave() async {
    if (!_dirty.isDirty) return true;
    if (_confirmingBack || !mounted) return false;
    _confirmingBack = true;
    try {
      final discard = await confirmVelaDiscardChanges(context);
      if (discard) {
        _dirty.markClean();
      }
      return discard;
    } finally {
      _confirmingBack = false;
    }
  }

  Future<void> _requestBack() async {
    if (await _confirmLeave() && mounted) {
      widget.onBack();
    }
  }

  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    _providerKind = i.providerKind;
    _format = i.format;
    _isDefault = i.isDefault;
    _fish = i.fishAudioParams;
    _mimo = i.mimoParams;

    _nameCtrl = TextEditingController(text: i.name);
    _baseUrlCtrl = TextEditingController(
      text: i.baseUrl.isNotEmpty ? i.baseUrl : i.providerKind.defaultBaseUrl,
    );
    _voiceIdCtrl = TextEditingController(text: i.voiceId);
    _narratorVoiceIdCtrl = TextEditingController(text: i.narratorVoiceId ?? '');
    _speedCtrl = TextEditingController(text: _fmt(i.speed));
    _volumeCtrl = TextEditingController(text: _fmt(i.volume));
    _instructionsCtrl = TextEditingController(text: i.instructions);

    _oaiModelCtrl = TextEditingController(text: i.openaiParams.model);
    _oaiInstructionsCtrl = TextEditingController(
      text: i.openaiParams.instructions,
    );
    _oaiExtraCtrl = TextEditingController(text: i.openaiParams.extraBodyJson);

    _mimoStyleCtrl = TextEditingController(text: _mimo.styleInstruction);

    _mmGroupIdCtrl = TextEditingController(text: i.minimaxParams.groupId);
    _mmModelCtrl = TextEditingController(text: i.minimaxParams.model);
    _mmSampleRateCtrl = TextEditingController(
      text: '${i.minimaxParams.sampleRate}',
    );
    _mmBitrateCtrl = TextEditingController(text: '${i.minimaxParams.bitrate}');
    _mmLangBoostCtrl = TextEditingController(
      text: i.minimaxParams.languageBoost,
    );

    _sovTextLangCtrl = TextEditingController(text: i.gptsovitsParams.textLang);
    _sovPromptLangCtrl = TextEditingController(
      text: i.gptsovitsParams.promptLang,
    );
    _sovRefPathCtrl = TextEditingController(
      text: i.gptsovitsParams.refAudioPath,
    );
    _sovPromptTextCtrl = TextEditingController(
      text: i.gptsovitsParams.promptText,
    );
    _sovSplitMethodCtrl = TextEditingController(
      text: i.gptsovitsParams.textSplitMethod,
    );
    _sovTopKCtrl = TextEditingController(text: '${i.gptsovitsParams.topK}');
    _sovTopPCtrl = TextEditingController(text: _fmt(i.gptsovitsParams.topP));
    _sovTempCtrl = TextEditingController(
      text: _fmt(i.gptsovitsParams.temperature),
    );
    _dirty.bindSnapshot(_currentSnapshot);
    widget.settingsController.registerInlineEditorGuard(_confirmLeave);
  }

  static String _fmt(double v) => v == v.roundToDouble()
      ? v.round().toString()
      : v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

  @override
  void dispose() {
    widget.settingsController.unregisterInlineEditorGuard(_confirmLeave);
    _nameCtrl.dispose();
    _baseUrlCtrl.dispose();
    _secretCtrl.dispose();
    _voiceIdCtrl.dispose();
    _narratorVoiceIdCtrl.dispose();
    _speedCtrl.dispose();
    _volumeCtrl.dispose();
    _instructionsCtrl.dispose();
    _oaiModelCtrl.dispose();
    _oaiInstructionsCtrl.dispose();
    _oaiExtraCtrl.dispose();
    _mimoStyleCtrl.dispose();
    _mmGroupIdCtrl.dispose();
    _mmModelCtrl.dispose();
    _mmSampleRateCtrl.dispose();
    _mmBitrateCtrl.dispose();
    _mmLangBoostCtrl.dispose();
    _sovTextLangCtrl.dispose();
    _sovPromptLangCtrl.dispose();
    _sovRefPathCtrl.dispose();
    _sovPromptTextCtrl.dispose();
    _sovSplitMethodCtrl.dispose();
    _sovTopKCtrl.dispose();
    _sovTopPCtrl.dispose();
    _sovTempCtrl.dispose();
    super.dispose();
  }

  bool get _secretBindingInvalidated {
    if (widget.isNew || !widget.initial.hasSecret) return false;
    return _providerKind != widget.initial.providerKind ||
        hasEndpointOriginChanged(widget.initial.baseUrl, _baseUrlCtrl.text);
  }

  Future<void> _submit() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty || _saving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _saving = true);
    try {
      final rawSecret = _secretCtrl.text;
      final clearOldSecret = _secretBindingInvalidated && rawSecret.isEmpty;
      final speed = (double.tryParse(_speedCtrl.text.trim()) ?? 1.0).clamp(
        0.25,
        3.0,
      );
      final volume = (double.tryParse(_volumeCtrl.text.trim()) ?? 1.0).clamp(
        0.1,
        2.0,
      );
      final narrator = _narratorVoiceIdCtrl.text.trim();

      final modelField = switch (_providerKind) {
        TtsProviderKindVm.openAi => _oaiModelCtrl.text.trim(),
        TtsProviderKindVm.fishAudio => _fish.model.wireValue,
        TtsProviderKindVm.miMo => _mimo.model.wireValue,
        TtsProviderKindVm.miniMax => _mmModelCtrl.text.trim(),
        TtsProviderKindVm.gptSovits => 'GPT-SoVITS',
      };

      final next = widget.initial.copyWith(
        name: name,
        providerKind: _providerKind,
        baseUrl: _baseUrlCtrl.text.trim(),
        model: modelField,
        voiceId: _voiceIdCtrl.text.trim(),
        narratorVoiceId: narrator,
        clearNarratorVoiceId: narrator.isEmpty,
        format: _format,
        speed: speed,
        volume: volume,
        instructions: _instructionsCtrl.text.trim(),
        hasSecret: rawSecret.isNotEmpty
            ? true
            : (clearOldSecret ? false : widget.initial.hasSecret),
        secretMask: rawSecret.isNotEmpty
            ? '系统凭据已存'
            : (clearOldSecret ? '' : widget.initial.secretMask),
        isDefault: _isDefault,
        openaiParams: OpenAiTtsParamsVm(
          model: _oaiModelCtrl.text.trim().isEmpty
              ? 'gpt-4o-mini-tts'
              : _oaiModelCtrl.text.trim(),
          instructions: _oaiInstructionsCtrl.text.trim(),
          extraBodyJson: _oaiExtraCtrl.text.trim(),
        ),
        fishAudioParams: _fish,
        mimoParams: _mimo.copyWith(styleInstruction: _mimoStyleCtrl.text.trim()),
        minimaxParams: MiniMaxParamsVm(
          groupId: _mmGroupIdCtrl.text.trim(),
          model: _mmModelCtrl.text.trim().isEmpty
              ? 'speech-2.8-hd'
              : _mmModelCtrl.text.trim(),
          sampleRate: int.tryParse(_mmSampleRateCtrl.text.trim()) ?? 32000,
          bitrate: int.tryParse(_mmBitrateCtrl.text.trim()) ?? 128000,
          languageBoost: _mmLangBoostCtrl.text.trim(),
        ),
        gptsovitsParams: GptSovitsParamsVm(
          textLang: _sovTextLangCtrl.text.trim().isEmpty
              ? 'zh'
              : _sovTextLangCtrl.text.trim(),
          promptLang: _sovPromptLangCtrl.text.trim().isEmpty
              ? 'zh'
              : _sovPromptLangCtrl.text.trim(),
          refAudioPath: _sovRefPathCtrl.text.trim(),
          promptText: _sovPromptTextCtrl.text.trim(),
          topK: int.tryParse(_sovTopKCtrl.text.trim()) ?? 5,
          topP: double.tryParse(_sovTopPCtrl.text.trim()) ?? 1.0,
          temperature: double.tryParse(_sovTempCtrl.text.trim()) ?? 1.0,
          textSplitMethod: _sovSplitMethodCtrl.text.trim().isEmpty
              ? 'cut5'
              : _sovSplitMethodCtrl.text.trim(),
        ),
      );
      final savingSnapshot = _dirty.captureSnapshot();
      final ok = await widget.onSave(next, rawSecret.isEmpty ? null : rawSecret);
      if (ok) {
        _dirty.commitSnapshot(savingSnapshot);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    return Column(
      key: const Key('vela_tts_profile_editor'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            InkWell(
              key: const Key('vela_tts_editor_back'),
              borderRadius: VelaRadius.smAll,
              onTap: _saving ? null : _requestBack,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.chevron_left_rounded,
                      size: 19,
                      color: p.labelInk,
                    ),
                    Text(
                      '返回',
                      style: VelaTypography.ui(fontSize: 13.5, color: p.labelInk),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              width: 1,
              height: 26,
              margin: const EdgeInsets.symmetric(horizontal: 10),
              color: p.divider,
            ),
            Expanded(
              child: Text(
                widget.isNew ? '新建语音方案' : '编辑语音方案',
                style: VelaTypography.editorialTitle(fontSize: 16, color: p.ink),
              ),
            ),
            if (widget.onDelete != null)
              VelaPillButton(
                key: const Key('vela_tts_profile_delete_btn'),
                label: '删除',
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.danger,
                onPressed: _saving ? null : widget.onDelete,
              ),
          ],
        ),
        const SizedBox(height: 14),
        AbsorbPointer(
          absorbing: _saving,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AtelierTextField(
                fieldKey: const Key('vela_tts_name_field'),
                label: '方案名称',
                controller: _nameCtrl,
              ),
        const SizedBox(height: 12),
        AtelierCardTraySelector<TtsProviderKindVm>(
          label: 'TTS 语音引擎',
          value: _providerKind,
          onChanged: (next) {
            setState(() {
              _providerKind = next;
              if (_baseUrlCtrl.text.trim().isEmpty ||
                  TtsProviderKindVm.values.any(
                    (k) => k.defaultBaseUrl == _baseUrlCtrl.text.trim(),
                  )) {
                _baseUrlCtrl.text = next.defaultBaseUrl;
              }
            });
          },
          options: TtsProviderKindVm.values
              .map(
                (k) => AtelierCardChoice<TtsProviderKindVm>(
                  key: Key('vela_tts_kind_${k.name}'),
                  value: k,
                  title: k.label,
                ),
              )
              .toList(growable: false),
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_tts_baseurl_field'),
          label: '接口地址 (Base URL)',
          controller: _baseUrlCtrl,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_tts_secret_field'),
          label: _secretBindingInvalidated
              ? 'API 密钥（服务或主机已变更，请重新填写新密钥）'
              : (widget.initial.hasSecret
                    ? 'API 密钥（已存系统凭据库，留空不改）'
                    : 'API 密钥（写入系统凭据库，本地 GPT-SoVITS 可留空）'),
          controller: _secretCtrl,
          obscureText: true,
          onChanged: (_) => setState(() {}),
        ),
        if (_secretBindingInvalidated && _secretCtrl.text.isEmpty) ...<Widget>[
          const SizedBox(height: 6),
          Container(
            key: const Key('vela_tts_secret_rebind_notice'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: p.activeTileBg,
              borderRadius: VelaRadius.smAll,
              border: Border.all(color: p.amber.withValues(alpha: 0.45)),
            ),
            child: Row(
              children: <Widget>[
                Icon(Icons.key_off_rounded, size: 15, color: p.amber),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '已切换语音引擎或接口主机，保存时将自动解除原密钥绑定，请按需填写新服务密钥。',
                    style: VelaTypography.ui(fontSize: 11.5, color: p.labelInk),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        AtelierResponsiveRow(
          children: <Widget>[
            AtelierTextField(
              fieldKey: const Key('vela_tts_voice_id_field'),
              label: _providerKind == TtsProviderKindVm.miMo &&
                      _mimo.model == MimoModelVm.mimoV25TtsVoicedesign
                  ? '默认角色音色描述'
                  : '默认角色音色 (voiceId)',
              controller: _voiceIdCtrl,
              hintText: _providerKind == TtsProviderKindVm.fishAudio
                  ? 'Fish Reference ID'
                  : '音色 ID',
            ),
            AtelierTextField(
              fieldKey: const Key('vela_tts_narrator_voice_field'),
              label: '旁白独立音色 (narratorVoiceId)',
              controller: _narratorVoiceIdCtrl,
              hintText: '留空则沿用默认音色',
            ),
          ],
        ),
        const SizedBox(height: 12),
        AtelierResponsiveRow(
          breakpoint: 480,
          children: <Widget>[
            AtelierDropdownField<AudioFormatVm>(
              fieldKey: const Key('vela_tts_format_dropdown'),
              label: '音频格式',
              value: _format,
              items: AudioFormatVm.values
                  .map(
                    (f) => DropdownMenuItem<AudioFormatVm>(
                      value: f,
                      child: Text(f.label),
                    ),
                  )
                  .toList(growable: false),
              onChanged: (v) {
                if (v != null) {
                  setState(() => _format = v);
                }
              },
            ),
            AtelierTextField(
              fieldKey: const Key('vela_tts_speed_field'),
              label: '语速 (speed)',
              controller: _speedCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
            ),
            AtelierTextField(
              fieldKey: const Key('vela_tts_volume_field'),
              label: '音量 (volume)',
              controller: _volumeCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Divider(height: 1, color: p.divider),
        const SizedBox(height: 14),

        // 5 家专属参数区
        switch (_providerKind) {
          TtsProviderKindVm.fishAudio => _buildFishParams(p),
          TtsProviderKindVm.miMo => _buildMimoParams(p),
          TtsProviderKindVm.miniMax => _buildMiniMaxParams(p),
          TtsProviderKindVm.gptSovits => _buildGptSovitsParams(p),
          TtsProviderKindVm.openAi => _buildOpenAiTtsParams(p),
        },

        const SizedBox(height: 12),
        AtelierSwitchRow(
          switchKey: const Key('vela_tts_default_switch'),
          title: '设为默认朗读方案',
          value: _isDefault,
          onChanged: (v) {
            setState(() => _isDefault = v);
          },
        ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            TextButton(
              key: const Key('vela_tts_editor_cancel'),
              onPressed: _saving ? null : _requestBack,
              child: Text(
                '取消',
                style: VelaTypography.ui(fontSize: 13.5, color: p.labelInk),
              ),
            ),
            const SizedBox(width: 10),
            AtelierGoldActionButton(
              key: const Key('vela_tts_save_btn'),
              label: '保存语音方案',
              loading: _saving,
              onPressed: _submit,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildFishParams(AtelierPalette p) {
    return Column(
      key: const Key('vela_tts_fish_params'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'Fish Audio 专属参数',
          style: VelaTypography.ui(
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
            color: p.ink,
          ),
        ),
        const SizedBox(height: 12),
        AtelierDropdownField<FishAudioModelVm>(
          fieldKey: const Key('vela_fish_model_dropdown'),
          label: '语音模型',
          value: _fish.model,
          items: FishAudioModelVm.values
              .map(
                (m) => DropdownMenuItem<FishAudioModelVm>(
                  value: m,
                  child: Text(m.label),
                ),
              )
              .toList(growable: false),
          onChanged: (v) {
            if (v != null) {
              setState(() => _fish = _fish.copyWith(model: v));
            }
          },
        ),
        const SizedBox(height: 12),
        AtelierDropdownField<FishAudioLatencyVm>(
          fieldKey: const Key('vela_fish_latency_dropdown'),
          label: '延迟模式 (latency)',
          value: _fish.latency,
          items: FishAudioLatencyVm.values
              .map(
                (l) => DropdownMenuItem<FishAudioLatencyVm>(
                  value: l,
                  child: Text(l.label),
                ),
              )
              .toList(growable: false),
          onChanged: (v) {
            if (v != null) {
              setState(() => _fish = _fish.copyWith(latency: v));
            }
          },
        ),
        const SizedBox(height: 8),
        AtelierSwitchRow(
          switchKey: const Key('vela_fish_emotion_tags_switch'),
          title: '启用情绪表现标签 (emotionTags)',
          subtitle: '向 Fish 发送 [soft tone]、[sigh]、<whisper>...</whisper> 等表现控制',
          value: _fish.emotionTags,
          onChanged: (v) {
            setState(() => _fish = _fish.copyWith(emotionTags: v));
          },
        ),
        AtelierSwitchRow(
          switchKey: const Key('vela_fish_normalize_switch'),
          title: '文本正则化 (normalize)',
          value: _fish.normalize,
          onChanged: (v) {
            setState(() => _fish = _fish.copyWith(normalize: v));
          },
        ),
      ],
    );
  }

  Widget _buildMimoParams(AtelierPalette p) {
    return Column(
      key: const Key('vela_tts_mimo_params'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'MiMo TTS 专属参数',
          style: VelaTypography.ui(
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
            color: p.ink,
          ),
        ),
        const SizedBox(height: 12),
        AtelierDropdownField<MimoModelVm>(
          fieldKey: const Key('vela_mimo_model_dropdown'),
          label: 'MiMo 模型',
          value: _mimo.model,
          items: MimoModelVm.values
              .map(
                (m) => DropdownMenuItem<MimoModelVm>(
                  value: m,
                  child: Text(
                    m.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(growable: false),
          onChanged: (v) {
            if (v != null) {
              setState(() => _mimo = _mimo.copyWith(model: v));
            }
          },
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '9 款官方预设音色快选',
                style: VelaTypography.ui(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: p.labelInk,
                ),
              ),
            ),
            VelaSegmentedSwitch<bool>(
              compact: true,
              value: _mimoTargetNarrator,
              onChanged: (v) => setState(() => _mimoTargetNarrator = v),
              options: const <VelaSegmentOption<bool>>[
                VelaSegmentOption(value: false, label: '填入角色'),
                VelaSegmentOption(value: true, label: '填入旁白'),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: kMimoPresetVoices.map((voice) {
            final targetText = _mimoTargetNarrator
                ? _narratorVoiceIdCtrl.text.trim()
                : _voiceIdCtrl.text.trim();
            final selected = targetText == voice.$1;
            return VelaPillButton(
              key: Key('vela_mimo_voice_${voice.$1}'),
              label: voice.$2,
              size: VelaButtonSize.sm,
              variant: selected
                  ? VelaButtonVariant.gold
                  : VelaButtonVariant.secondary,
              onPressed: () {
                setState(() {
                  if (_mimoTargetNarrator) {
                    _narratorVoiceIdCtrl.text = voice.$1;
                  } else {
                    _voiceIdCtrl.text = voice.$1;
                  }
                });
              },
            );
          }).toList(growable: false),
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_mimo_style_instruction'),
          label: '风格与音色指令 (styleInstruction)',
          controller: _mimoStyleCtrl,
          minLines: 2,
          maxLines: 4,
          hintText: '如「温润克制，略带气声，语速偏缓」',
        ),
        const SizedBox(height: 8),
        AtelierSwitchRow(
          switchKey: const Key('vela_mimo_emotion_tags_switch'),
          title: '启用情绪表现标签 (emotionTags)',
          subtitle: '允许 (轻声)、[sigh]、[pause] 等 MiMo 表现标签与情绪提示',
          value: _mimo.emotionTags,
          onChanged: (v) {
            setState(() => _mimo = _mimo.copyWith(emotionTags: v));
          },
        ),
      ],
    );
  }

  Widget _buildMiniMaxParams(AtelierPalette p) {
    return Column(
      key: const Key('vela_tts_minimax_params'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'MiniMax 专属参数',
          style: VelaTypography.ui(
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
            color: p.ink,
          ),
        ),
        const SizedBox(height: 12),
        AtelierResponsiveRow(
          children: <Widget>[
            AtelierTextField(
              fieldKey: const Key('vela_minimax_model_field'),
              label: '模型 (model)',
              controller: _mmModelCtrl,
              hintText: 'speech-2.8-hd',
            ),
            AtelierTextField(
              fieldKey: const Key('vela_minimax_groupid_field'),
              label: 'Group ID',
              controller: _mmGroupIdCtrl,
              hintText: '可选 GroupId 查询参数',
            ),
          ],
        ),
        const SizedBox(height: 12),
        AtelierResponsiveRow(
          children: <Widget>[
            AtelierTextField(
              fieldKey: const Key('vela_minimax_samplerate_field'),
              label: '采样率 (Hz)',
              controller: _mmSampleRateCtrl,
              keyboardType: TextInputType.number,
              helperText: '默认 32000',
            ),
            AtelierTextField(
              fieldKey: const Key('vela_minimax_bitrate_field'),
              label: '比特率 (bps)',
              controller: _mmBitrateCtrl,
              keyboardType: TextInputType.number,
              helperText: '默认 128000',
            ),
          ],
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_minimax_langboost_field'),
          label: '语种增强 (languageBoost)',
          controller: _mmLangBoostCtrl,
          hintText: '可选，如 Chinese / Japanese / auto',
        ),
      ],
    );
  }

  Widget _buildGptSovitsParams(AtelierPalette p) {
    return Column(
      key: const Key('vela_tts_gptsovits_params'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'GPT-SoVITS 专属参数',
          style: VelaTypography.ui(
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
            color: p.ink,
          ),
        ),
        const SizedBox(height: 12),
        AtelierResponsiveRow(
          children: <Widget>[
            AtelierTextField(
              fieldKey: const Key('vela_sovits_text_lang'),
              label: '正文语种 (textLang)',
              controller: _sovTextLangCtrl,
              hintText: 'zh / ja / en',
            ),
            AtelierTextField(
              fieldKey: const Key('vela_sovits_prompt_lang'),
              label: '参考音频语种 (promptLang)',
              controller: _sovPromptLangCtrl,
              hintText: 'zh / ja / en',
            ),
          ],
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_sovits_ref_audio'),
          label: '参考音频路径 (refAudioPath)',
          controller: _sovRefPathCtrl,
          monospace: true,
          hintText: '/path/to/reference.wav',
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_sovits_prompt_text'),
          label: '参考音频文本 (promptText)',
          controller: _sovPromptTextCtrl,
          maxLines: 2,
        ),
        const SizedBox(height: 12),
        AtelierResponsiveRow(
          children: <Widget>[
            AtelierTextField(
              label: '切句方式',
              controller: _sovSplitMethodCtrl,
              hintText: 'cut5',
            ),
            AtelierTextField(
              label: 'Top-K',
              controller: _sovTopKCtrl,
              keyboardType: TextInputType.number,
            ),
          ],
        ),
        const SizedBox(height: 12),
        AtelierResponsiveRow(
          children: <Widget>[
            AtelierTextField(
              label: 'Top-P',
              controller: _sovTopPCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
            ),
            AtelierTextField(
              label: 'Temperature',
              controller: _sovTempCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildOpenAiTtsParams(AtelierPalette p) {
    return Column(
      key: const Key('vela_tts_openai_params'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'OpenAI TTS 专属参数',
          style: VelaTypography.ui(
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
            color: p.ink,
          ),
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_oai_tts_model_field'),
          label: '模型 (model)',
          controller: _oaiModelCtrl,
          hintText: 'gpt-4o-mini-tts',
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_oai_tts_instructions_field'),
          label: '朗读语气指令 (instructions)',
          controller: _oaiInstructionsCtrl,
          minLines: 2,
          maxLines: 4,
          hintText: '如「温和克制的叙述腔调，自然停顿」',
        ),
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_oai_tts_extra_field'),
          label: '扩展请求体 JSON (extraBodyJson)',
          controller: _oaiExtraCtrl,
          monospace: true,
          minLines: 2,
          maxLines: 4,
        ),
      ],
    );
  }
}
