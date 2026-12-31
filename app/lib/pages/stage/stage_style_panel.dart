import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import '../library/style_assembler_sheet.dart';

class StageStylePanel extends StatefulWidget {
  const StageStylePanel(
    this.controller,
    this.stage,
    this.onGuidance, {
    super.key,
  });
  final StageSessionController controller;
  final StageStateVm stage;
  final ValueChanged<String>? onGuidance;

  @override
  State<StageStylePanel> createState() => _StageStylePanelState();
}

class _StageStylePanelState extends State<StageStylePanel>
    with AutomaticKeepAliveClientMixin {
  StyleVm? draft;
  bool busy = false;
  @override
  bool get wantKeepAlive => true;

  @override
  void didUpdateWidget(StageStylePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = oldWidget.stage.session.snapshot;
    final current = widget.stage.session.snapshot;
    if (draft != null &&
        previous != current &&
        (busy ||
            previous?.styleId != current?.styleId ||
            jsonEncode(previous?.styleOverride) !=
                jsonEncode(current?.styleOverride))) {
      draft = null;
    }
  }

  Future<void> _apply({String? id, StyleVm? override}) async {
    setState(() => busy = true);
    try {
      final previous = widget.controller.activeStage;
      await widget.controller.updateIdentity(
        styleId: id,
        styleOverride: override,
      );
      if (mounted && previous != widget.controller.activeStage) draft = null;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _review() async {
    final controller = widget.controller;
    final epoch = controller.sessionEpoch;
    final value = await showVelaModal<String>(
      context: context,
      title: '文风审校',
      builder: (_) => _Review(controller, widget.stage.session.id),
    );
    if (mounted && value != null && epoch == controller.sessionEpoch) {
      widget.onGuidance?.call(value);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final snapshot = widget.stage.session.snapshot;
    final id = snapshot?.styleId;
    final style =
        draft ??
        widget.stage.activeStyle ??
        const StyleVm(
          id: '',
          name: '本局风格',
          group: '',
          summary: '',
          instructions: '',
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: VelaPaperCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 10),
              title: const Text('本局文风微调'),
              subtitle: Text(
                widget.stage.activeStyle?.name ?? '剧本默认',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '仅作用于本局，不改全局模板',
                    style: VelaTypography.ui(
                      fontSize: 12,
                      color: VelaTheme.of(context).inkSoft,
                    ),
                  ),
                ),
                if (style.axes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  IgnorePointer(
                    ignoring: busy,
                    child: StyleAxes(
                      style.axes,
                      (v) => setState(() => draft = style.copyWith(axes: v)),
                    ),
                  ),
                ],
                for (final (i, b) in style.blocks.indexed)
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(b.title),
                    value: b.enabled,
                    onChanged: busy
                        ? null
                        : (enabled) {
                            final blocks = [...style.blocks]
                              ..[i] = b.copyWith(enabled: enabled);
                            setState(
                              () => draft = style.copyWith(blocks: blocks),
                            );
                          },
                  ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    VelaPillButton(
                      label: '应用到本局',
                      variant: VelaButtonVariant.primary,
                      size: VelaButtonSize.sm,
                      onPressed: busy || draft == null
                          ? null
                          : () => _apply(override: style),
                    ),
                    if (snapshot?.styleOverride != null || draft != null)
                      VelaPillButton(
                        label: '恢复剧本默认',
                        size: VelaButtonSize.sm,
                        onPressed: busy ? null : () => _apply(id: ''),
                      ),
                  ],
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (id != null && id.isNotEmpty)
                    VelaPillButton(
                      label: '同步最新模板',
                      size: VelaButtonSize.sm,
                      onPressed: busy ? null : () => _apply(id: id),
                    ),
                  VelaPillButton(
                    key: const Key('vela_stage_style_review_btn'),
                    label: '文风审校',
                    icon: Icons.rate_review_outlined,
                    size: VelaButtonSize.sm,
                    onPressed: busy ? null : _review,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Review extends StatefulWidget {
  const _Review(this.controller, this.id);
  final StageSessionController controller;
  final String id;
  @override
  State<_Review> createState() => _ReviewState();
}

class _ReviewState extends State<_Review> {
  int turns = 5;
  int request = 0;
  bool busy = false;
  String? error;
  StyleReviewVm? result;
  final guidance = TextEditingController();

  @override
  void dispose() {
    if (busy) {
      unawaited(widget.controller.shell.stopMedia('review_style_drift'));
    }
    guidance.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final token = ++request;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final value = await widget.controller.reviewStyleDrift(
        widget.id,
        turns: turns,
      );
      if (!mounted || token != request) return;
      setState(() {
        result = value;
        guidance.text = value.nextGuidance;
        busy = false;
      });
    } catch (e) {
      if (mounted && token == request) {
        setState(() {
          error = '审校失败：$e';
          busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = result;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('抽查最近'),
            IgnorePointer(
              ignoring: busy,
              child: VelaSegmentedSwitch<int>(
                compact: true,
                value: turns,
                onChanged: (v) => setState(() {
                  turns = v;
                  result = null;
                }),
                options: [
                  for (final n in [3, 5, 8])
                    VelaSegmentOption(value: n, label: '$n 轮'),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (error != null)
          Text(error!, style: TextStyle(color: VelaTheme.of(context).danger)),
        if (report == null)
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              if (busy)
                VelaPillButton(
                  label: '取消',
                  onPressed: () {
                    request++;
                    unawaited(
                      widget.controller.shell.stopMedia('review_style_drift'),
                    );
                    setState(() => busy = false);
                  },
                ),
              VelaPillButton(
                label: '开始审校',
                loading: busy,
                variant: VelaButtonVariant.primary,
                onPressed: busy ? null : _run,
              ),
            ],
          )
        else ...[
          for (final (title, lines) in [
            ('总评', [report.summary]),
            ('值得保持', report.keep.isEmpty ? ['暂无建议'] : report.keep),
            (
              '发现问题',
              report.issues.isEmpty ? ['近期叙事稳定，未发现明显漂移'] : report.issues,
            ),
          ]) ...[
            VelaSectionTitle(title: title),
            for (final line in lines) Text(line),
            const SizedBox(height: 14),
          ],
          TextField(
            controller: guidance,
            minLines: 2,
            maxLines: 5,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: '下轮修正建议',
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 14),
          VelaPillButton(
            label: '填入下轮幕后导向',
            variant: VelaButtonVariant.primary,
            onPressed: guidance.text.trim().isEmpty
                ? null
                : () => Navigator.pop(context, guidance.text.trim()),
          ),
        ],
      ],
    );
  }
}
