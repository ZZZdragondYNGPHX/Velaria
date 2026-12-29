import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:interactive_client/interactive_client.dart' show ApiFailure;

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import '../../widgets/director_widgets.dart';
import '../../widgets/extension_slot_sheet.dart';
import 'media_atelier_widgets.dart';
import 'model_slot_binding_row.dart';
import 'plugin_manager.dart';

class ExtensionsScriptsSection extends StatefulWidget {
  const ExtensionsScriptsSection({
    super.key,
    required this.settingsController,
    this.isMobileCompact = false,
  });

  final SettingsController settingsController;
  final bool isMobileCompact;

  @override
  State<ExtensionsScriptsSection> createState() =>
      _ExtensionsScriptsSectionState();
}

class _ExtensionsScriptsSectionState extends State<ExtensionsScriptsSection> {
  SettingsController get settingsController => widget.settingsController;
  bool _advanced = false;

  Future<void> _openExtensionEditor(
    BuildContext context, {
    ExtensionPackVm? editing,
  }) {
    final dirty = VelaDirtyTracker();
    return showVelaModal<void>(
      context: context,
      title: editing == null ? '新建界面扩展' : '编辑界面扩展',
      maxWidth: 620,
      isDirty: () => dirty.isDirty,
      builder: (modalCtx) => _ExtensionEditorModalBody(
        safe: settingsController.safeMode,
        editing: editing,
        dirtyTracker: dirty,
        onSave: settingsController.saveExtension,
        onSaved: () {
          dirty.markClean();
          Navigator.of(modalCtx).pop();
        },
        onCancel: () => Navigator.of(modalCtx).maybePop(),
      ),
    );
  }

  Future<void> _confirmDeleteExtension(
    BuildContext context,
    ExtensionPackVm ext,
  ) async {
    final confirmed = await showVelaConfirmModal(
      context: context,
      title: '删除界面扩展？',
      message: '将永久删除扩展「${ext.name}」，此操作不可撤销。',
      confirmLabel: '确认删除',
      isDanger: true,
    );
    if (!confirmed) return;
    await settingsController.deleteExtension(ext.id);
  }

  Future<void> _confirmDeleteHook(
    BuildContext context,
    LifecycleHookVm hook,
  ) async {
    final confirmed = await showVelaConfirmModal(
      context: context,
      title: '删除本地脚本 Hook？',
      message: '将永久删除 Hook「${hook.name}」，此操作不可撤销。',
      confirmLabel: '确认删除',
      isDanger: true,
    );
    if (!confirmed) return;
    await settingsController.deleteLifecycleHook(hook.id);
  }

  Future<void> _openImportExtensionModal(BuildContext context) {
    return showVelaModal<void>(
      context: context,
      title: '导入扩展包 JSON',
      subtitle: '粘贴含 name / slot / entryHtml 的 JSON，或从本地文件读取',
      maxWidth: 560,
      builder: (modalCtx) => _ImportExtensionModalBody(
        onImport: settingsController.saveExtension,
        onImported: () => Navigator.of(modalCtx).maybePop(),
        onCancel: () => Navigator.of(modalCtx).maybePop(),
      ),
    );
  }

  Future<void> _openExportExtensionModal(
    BuildContext context,
    ExtensionPackVm extension,
  ) {
    final encoded = extension.toExportJson();
    return showVelaModal<void>(
      context: context,
      title: '导出扩展 JSON · ${extension.name}',
      maxWidth: 560,
      builder: (modalCtx) {
        final theme = VelaTheme.of(modalCtx);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Container(
              constraints: const BoxConstraints(maxHeight: 280),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.surfaceAlt,
                borderRadius: VelaRadius.mdAll,
                border: Border.all(color: theme.border),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  encoded,
                  key: const Key('vela_ext_export_json_text'),
                  style: VelaTypography.mono(fontSize: 11.5, color: theme.ink),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                VelaPillButton(
                  label: VelaL10n.common.close,
                  variant: VelaButtonVariant.ghost,
                  size: VelaButtonSize.sm,
                  onPressed: () => Navigator.of(modalCtx).maybePop(),
                ),
                VelaPillButton(
                  key: const Key('vela_ext_export_copy_btn'),
                  label: '复制 JSON',
                  icon: Icons.copy_rounded,
                  variant: VelaButtonVariant.primary,
                  size: VelaButtonSize.sm,
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: encoded));
                    settingsController.shell.showNotice('已复制扩展 JSON');
                  },
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Future<void> _openHookEditor(
    BuildContext context, {
    LifecycleHookVm? editing,
  }) {
    final dirty = VelaDirtyTracker();
    final form = GlobalKey<_LifecycleHookModalBodyState>();
    bool saving = false;
    String? error;
    return showVelaModal<void>(
      context: context,
      title: editing == null ? '添加本地脚本 Hook' : '编辑本地脚本 Hook',
      maxWidth: 600,
      isDirty: () => dirty.isDirty,
      builder: (_) => _LifecycleHookModalBody(
        key: form,
        safe: settingsController.safeMode,
        editing: editing,
        dirtyTracker: dirty,
        onSave: settingsController.saveLifecycleHook,
      ),
      actionsBuilder: (ctx) => [
        StatefulBuilder(
          builder: (ctx, update) => Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              if (error != null)
                Text(
                  error!,
                  key: const Key('vela_hook_save_error'),
                  style: VelaTypography.ui(
                    fontSize: 12,
                    color: VelaTheme.of(ctx).danger,
                  ),
                ),
              VelaPillButton(
                label: VelaL10n.common.cancel,
                variant: VelaButtonVariant.ghost,
                size: VelaButtonSize.sm,
                onPressed: saving ? null : () => Navigator.of(ctx).maybePop(),
              ),
              VelaPillButton(
                key: const Key('vela_hook_save_confirm'),
                label: VelaL10n.common.save,
                variant: VelaButtonVariant.primary,
                size: VelaButtonSize.sm,
                loading: saving,
                onPressed: saving
                    ? null
                    : () async {
                        if (saving) return;
                        update(() => saving = true);
                        final result = await form.currentState!._submit();
                        if (!ctx.mounted) return;
                        update(() {
                          saving = false;
                          error = result;
                        });
                        if (result == null &&
                            !dirty.isDirty &&
                            ModalRoute.of(ctx)?.isCurrent == true) {
                          Navigator.of(ctx).pop();
                        }
                      },
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      key: const Key('vela_settings_extensions_section'),
      padding: widget.isMobileCompact
          ? const EdgeInsets.fromLTRB(14, 14, 14, 96)
          : const EdgeInsets.fromLTRB(22, 18, 22, 40),
      children: [
        _OfficialModules(settingsController),
        const SizedBox(height: 20),
        _thirdParty(),
      ],
    );
  }

  Widget _thirdParty() {
    final extensions = settingsController.extensions;
    final hooks = settingsController.lifecycleHooks;
    final safe = settingsController.safeMode;
    final safety = VelaPaperCard(
      padding: const EdgeInsets.all(12),
      child: SwitchListTile.adaptive(
        key: const Key('vela_safe_mode'),
        contentPadding: EdgeInsets.zero,
        title: Text(safe ? '安全模式已开启' : '安全模式已关闭'),
        subtitle: Text(
          safe ? '暂停插件、本地脚本和本地 MCP。' : '插件可联网、运行脚本并访问应用数据。请只启用可信插件。',
        ),
        value: safe,
        onChanged: settingsController.savingSafety
            ? null
            : settingsController.setSafeMode,
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const VelaSectionTitle(title: '第三方插件'),
        const SizedBox(height: 10),
        safety,
        const SizedBox(height: 18),
        PluginManager(controller: settingsController),
        const SizedBox(height: 16),
        AtelierDisclosureCapsule(
          toggleKey: const Key('vela_plugins_advanced'),
          summary: '高级 · 界面扩展与脚本 Hook',
          expanded: _advanced,
          onToggle: () => setState(() => _advanced = !_advanced),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  VelaPillButton(
                    key: const Key('vela_ext_new_btn'),
                    label: '+ 新建扩展',
                    size: VelaButtonSize.sm,
                    onPressed: () => _openExtensionEditor(context),
                  ),
                  VelaPillButton(
                    key: const Key('vela_ext_import_btn'),
                    label: '导入 JSON',
                    size: VelaButtonSize.sm,
                    onPressed: () => _openImportExtensionModal(context),
                  ),
                  VelaPillButton(
                    key: const Key('vela_ext_load_sample_btn'),
                    label: '载入示例扩展',
                    size: VelaButtonSize.sm,
                    variant: VelaButtonVariant.ghost,
                    onPressed: settingsController.installSampleExtension,
                  ),
                ],
              ),
              if (extensions.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('暂无界面扩展', key: Key('vela_ext_empty_hint')),
                ),
              for (final ext in extensions)
                _ExtensionCard(
                  safe: safe,
                  extension: ext,
                  onToggleEnabled: (v) =>
                      settingsController.toggleExtensionEnabled(ext, v),
                  onPreview: () => showExtensionSlotSheet(
                    context: context,
                    settingsController: settingsController,
                    extensions: [ext],
                    title: '扩展预览 · ${ext.name}',
                  ),
                  onEdit: () => _openExtensionEditor(context, editing: ext),
                  onExport: () => _openExportExtensionModal(context, ext),
                  onDelete: () => _confirmDeleteExtension(context, ext),
                ),
              const VelaHairlineDivider(),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: VelaPillButton(
                  key: const Key('vela_hook_add_btn'),
                  label: '+ 添加 Hook',
                  size: VelaButtonSize.sm,
                  variant: VelaButtonVariant.gold,
                  onPressed: () => _openHookEditor(context),
                ),
              ),
              if (hooks.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('暂无脚本 Hook', key: Key('vela_hook_empty_hint')),
                ),
              for (final hook in hooks)
                _LifecycleHookCard(
                  safe: safe,
                  hook: hook,
                  onToggleEnabled: (v) =>
                      settingsController.toggleLifecycleHookEnabled(hook, v),
                  onEdit: () => _openHookEditor(context, editing: hook),
                  onDelete: () => _confirmDeleteHook(context, hook),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _ChangeLogs(controller: settingsController),
      ],
    );
  }
}

class _ExtensionCard extends StatelessWidget {
  final bool safe;
  const _ExtensionCard({
    required this.safe,
    required this.extension,
    required this.onToggleEnabled,
    required this.onPreview,
    required this.onEdit,
    required this.onExport,
    required this.onDelete,
  });

  final ExtensionPackVm extension;
  final ValueChanged<bool> onToggleEnabled;
  final VoidCallback onPreview;
  final VoidCallback onEdit;
  final VoidCallback onExport;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final palette = AtelierPalette.of(context);
    final metaParts = <String>[
      if (extension.version.trim().isNotEmpty) 'v${extension.version.trim()}',
      if (extension.author.trim().isNotEmpty) extension.author.trim(),
    ];

    return Padding(
      key: Key('vela_ext_card_${extension.id}'),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      extension.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: VelaTypography.ui(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: theme.ink,
                      ),
                    ),
                    if (metaParts.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        metaParts.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: VelaTypography.tabular(
                          fontSize: 11.5,
                          color: theme.inkSoft,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              VelaStatusBadge(
                label: extension.slot.label,
                tone: extension.slot == ExtensionSlotVm.sidebarPage
                    ? VelaBadgeTone.gold
                    : VelaBadgeTone.entity,
              ),
              const SizedBox(width: 6),
              Switch.adaptive(
                key: Key('vela_ext_switch_${extension.id}'),
                value: extension.enabled,
                activeTrackColor: palette.amber,
                onChanged: safe
                    ? null
                    : (v) {
                        VelaHaptics.selection();
                        onToggleEnabled(v);
                      },
              ),
            ],
          ),
          if (extension.description.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              extension.description.trim(),
              style: VelaTypography.ui(fontSize: 12, color: theme.inkSoft),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              VelaPillButton(
                key: Key('vela_ext_preview_${extension.id}'),
                label: '打开预览',
                icon: Icons.play_circle_outline_rounded,
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.gold,
                onPressed: safe ? null : onPreview,
              ),
              VelaPillButton(
                key: Key('vela_ext_edit_${extension.id}'),
                label: '编辑',
                icon: Icons.edit_outlined,
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.secondary,
                onPressed: onEdit,
              ),
              VelaPillButton(
                key: Key('vela_ext_export_${extension.id}'),
                label: '导出 JSON',
                icon: Icons.file_download_outlined,
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.ghost,
                onPressed: onExport,
              ),
              VelaPillButton(
                key: Key('vela_ext_delete_${extension.id}'),
                label: '删除',
                icon: Icons.delete_outline_rounded,
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.danger,
                onPressed: onDelete,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LifecycleHookCard extends StatelessWidget {
  final bool safe;
  const _LifecycleHookCard({
    required this.safe,
    required this.hook,
    required this.onToggleEnabled,
    required this.onEdit,
    required this.onDelete,
  });

  final LifecycleHookVm hook;
  final ValueChanged<bool> onToggleEnabled;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final palette = AtelierPalette.of(context);
    return Padding(
      key: Key('vela_hook_card_${hook.id}'),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  hook.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.ui(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: theme.ink,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Switch.adaptive(
                key: Key('vela_hook_switch_${hook.id}'),
                value: hook.enabled,
                activeTrackColor: palette.amber,
                onChanged: safe
                    ? null
                    : (v) {
                        VelaHaptics.selection();
                        onToggleEnabled(v);
                      },
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              VelaStatusBadge(
                label: hook.event.label,
                tone: hook.event == HookEventVm.beforeLlmRequest
                    ? VelaBadgeTone.gold
                    : VelaBadgeTone.entity,
              ),
              VelaStatusBadge(label: '顺序 ${hook.order}'),
              VelaStatusBadge(
                label: hook.transport.shortTag,
                tone: VelaBadgeTone.neutral,
              ),
              VelaStatusBadge(
                label: '${hook.timeoutMs} ms',
                tone: VelaBadgeTone.neutral,
              ),
            ],
          ),
          if (hook.targetSummary.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              hook.targetSummary.trim(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: VelaTypography.mono(fontSize: 11.5, color: theme.inkSoft),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              VelaPillButton(
                key: Key('vela_hook_edit_${hook.id}'),
                label: '编辑',
                icon: Icons.edit_outlined,
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.secondary,
                onPressed: onEdit,
              ),
              VelaPillButton(
                key: Key('vela_hook_delete_${hook.id}'),
                label: '删除',
                icon: Icons.delete_outline_rounded,
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.danger,
                onPressed: onDelete,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ExtensionEditorModalBody extends StatefulWidget {
  final bool safe;
  const _ExtensionEditorModalBody({
    required this.safe,
    this.editing,
    required this.onSave,
    required this.onSaved,
    required this.onCancel,
    this.dirtyTracker,
  });

  final ExtensionPackVm? editing;
  final Future<String?> Function(ExtensionPackVm extension) onSave;
  final VoidCallback onSaved;
  final VoidCallback onCancel;
  final VelaDirtyTracker? dirtyTracker;

  @override
  State<_ExtensionEditorModalBody> createState() =>
      _ExtensionEditorModalBodyState();
}

class _ExtensionEditorModalBodyState extends State<_ExtensionEditorModalBody> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _versionCtrl;
  late final TextEditingController _authorCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _htmlCtrl;
  late ExtensionSlotVm _slot;
  late bool _enabled;
  bool _saving = false;
  String? _error;

  String _currentSnapshot() => jsonEncode(<Object?>[
    _nameCtrl.text,
    _versionCtrl.text,
    _authorCtrl.text,
    _descCtrl.text,
    _htmlCtrl.text,
    _slot.name,
    _enabled,
  ]);

  @override
  void initState() {
    super.initState();
    final e = widget.editing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _versionCtrl = TextEditingController(text: e?.version ?? '1.0.0');
    _authorCtrl = TextEditingController(text: e?.author ?? '');
    _descCtrl = TextEditingController(text: e?.description ?? '');
    _htmlCtrl = TextEditingController(
      text:
          e?.entryHtml ??
          '<!DOCTYPE html>\n<html>\n<body>\n  <h3>自定义扩展</h3>\n</body>\n</html>',
    );
    _slot = e?.slot ?? ExtensionSlotVm.sidebarPage;
    _enabled = !widget.safe && (e?.enabled ?? true);
    widget.dirtyTracker?.bindSnapshot(_currentSnapshot);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _versionCtrl.dispose();
    _authorCtrl.dispose();
    _descCtrl.dispose();
    _htmlCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请填写扩展名称');
      return;
    }
    if (_htmlCtrl.text.trim().isEmpty) {
      setState(() => _error = '请填写扩展入口 HTML');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final savingSnap = widget.dirtyTracker?.captureSnapshot() ?? '';
    final err = await widget.onSave(
      ExtensionPackVm(
        id: widget.editing?.id ?? '',
        pluginId: widget.editing?.pluginId ?? '',
        assetIds: widget.editing?.assetIds ?? const [],
        modelSlots: widget.editing?.modelSlots ?? const [],
        name: name,
        version: _versionCtrl.text.trim().isEmpty
            ? '1.0.0'
            : _versionCtrl.text.trim(),
        author: _authorCtrl.text.trim(),
        description: _descCtrl.text.trim(),
        slot: _slot,
        enabled: _enabled,
        entryHtml: _htmlCtrl.text,
      ),
    );
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _saving = false;
        _error = err;
      });
      return;
    }
    widget.dirtyTracker?.commitSnapshot(savingSnap);
    widget.onSaved();
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AtelierTextField(
          fieldKey: const Key('vela_ext_name_field'),
          label: '扩展名称',
          controller: _nameCtrl,
          hintText: '例如：剧情统计工坊',
        ),
        const SizedBox(height: 10),
        AtelierResponsiveRow(
          breakpoint: 360,
          spacing: 10,
          runSpacing: 10,
          children: <Widget>[
            AtelierTextField(
              fieldKey: const Key('vela_ext_version_field'),
              label: '版本',
              controller: _versionCtrl,
              hintText: '1.0.0',
            ),
            AtelierTextField(
              fieldKey: const Key('vela_ext_author_field'),
              label: '作者',
              controller: _authorCtrl,
              hintText: '可选',
            ),
          ],
        ),
        const SizedBox(height: 10),
        AtelierCardTraySelector<ExtensionSlotVm>(
          label: '挂载槽位',
          value: _slot,
          onChanged: (next) {
            setState(() => _slot = next);
          },
          options: ExtensionSlotVm.values
              .map(
                (s) => AtelierCardChoice<ExtensionSlotVm>(
                  key: Key('vela_ext_slot_${s.name}'),
                  value: s,
                  title: s.label,
                ),
              )
              .toList(growable: false),
        ),
        const SizedBox(height: 10),
        AtelierTextField(
          fieldKey: const Key('vela_ext_desc_field'),
          label: '简介',
          controller: _descCtrl,
          hintText: '一句话说明扩展用途（可选）',
        ),
        const SizedBox(height: 10),
        AtelierTextField(
          fieldKey: const Key('vela_ext_html_field'),
          label: '入口 HTML / JS',
          controller: _htmlCtrl,
          monospace: true,
          minLines: 5,
          maxLines: 9,
          hintText: '支持调用 window.Velaria.dispatch(request)',
        ),
        const SizedBox(height: 8),
        if (widget.safe)
          const Text('安全模式下不可启用')
        else
          AtelierSwitchRow(
            switchKey: const Key('vela_ext_enabled_switch'),
            title: '立即启用该扩展',
            value: _enabled,
            onChanged: (v) {
              setState(() => _enabled = v);
            },
          ),
        if (_error != null) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            _error!,
            key: const Key('vela_ext_save_error'),
            style: VelaTypography.ui(fontSize: 12, color: theme.danger),
          ),
        ],
        const SizedBox(height: 14),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            VelaPillButton(
              label: VelaL10n.common.cancel,
              variant: VelaButtonVariant.ghost,
              size: VelaButtonSize.sm,
              onPressed: _saving ? null : widget.onCancel,
            ),
            VelaPillButton(
              key: const Key('vela_ext_save_confirm'),
              label: VelaL10n.common.save,
              variant: VelaButtonVariant.primary,
              size: VelaButtonSize.sm,
              onPressed: _saving ? null : _submit,
            ),
          ],
        ),
      ],
    );
  }
}

class _ImportExtensionModalBody extends StatefulWidget {
  const _ImportExtensionModalBody({
    required this.onImport,
    required this.onImported,
    required this.onCancel,
  });

  final Future<String?> Function(ExtensionPackVm extension) onImport;
  final VoidCallback onImported;
  final VoidCallback onCancel;

  @override
  State<_ImportExtensionModalBody> createState() =>
      _ImportExtensionModalBodyState();
}

class _ImportExtensionModalBodyState extends State<_ImportExtensionModalBody> {
  final TextEditingController _jsonCtrl = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _jsonCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    try {
      final file = await openFile(
        acceptedTypeGroups: const <XTypeGroup>[
          XTypeGroup(label: 'JSON', extensions: <String>['json']),
        ],
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final text = utf8.decode(bytes, allowMalformed: true);
      if (!mounted) return;
      setState(() {
        _jsonCtrl.text = text;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '读取文件失败：$e');
    }
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final raw = _jsonCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = '请粘贴扩展 JSON 或选择文件');
      return;
    }
    ExtensionPackVm parsed;
    try {
      parsed = ExtensionPackVm.fromImportJson(raw);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
      return;
    } catch (e) {
      setState(() => _error = 'JSON 格式无效：$e');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final err = await widget.onImport(parsed);
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _submitting = false;
        _error = err;
      });
      return;
    }
    widget.onImported();
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Align(
          alignment: Alignment.centerLeft,
          child: VelaPillButton(
            key: const Key('vela_ext_import_file_btn'),
            label: '选择 JSON 文件',
            icon: Icons.folder_open_outlined,
            size: VelaButtonSize.sm,
            variant: VelaButtonVariant.secondary,
            onPressed: _submitting ? null : _pickFile,
          ),
        ),
        const SizedBox(height: 10),
        AtelierTextField(
          fieldKey: const Key('vela_ext_import_json_field'),
          label: '扩展 JSON',
          controller: _jsonCtrl,
          monospace: true,
          minLines: 6,
          maxLines: 10,
          hintText: '{"name": "舞台速记", "slot": "stage_panel", "entryHtml": "<div>...</div>"}',
        ),
        if (_error != null) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            _error!,
            key: const Key('vela_ext_import_error'),
            style: VelaTypography.ui(fontSize: 12, color: theme.danger),
          ),
        ],
        const SizedBox(height: 14),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            VelaPillButton(
              label: VelaL10n.common.cancel,
              variant: VelaButtonVariant.ghost,
              size: VelaButtonSize.sm,
              onPressed: _submitting ? null : widget.onCancel,
            ),
            VelaPillButton(
              key: const Key('vela_ext_import_confirm'),
              label: '导入',
              variant: VelaButtonVariant.primary,
              size: VelaButtonSize.sm,
              onPressed: _submitting ? null : _submit,
            ),
          ],
        ),
      ],
    );
  }
}

class _LifecycleHookModalBody extends StatefulWidget {
  final bool safe;
  const _LifecycleHookModalBody({
    super.key,
    required this.safe,
    this.editing,
    required this.onSave,
    this.dirtyTracker,
  });

  final LifecycleHookVm? editing;
  final Future<String?> Function(LifecycleHookVm hook) onSave;
  final VelaDirtyTracker? dirtyTracker;

  @override
  State<_LifecycleHookModalBody> createState() =>
      _LifecycleHookModalBodyState();
}

class _LifecycleHookModalBodyState extends State<_LifecycleHookModalBody> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _scriptCtrl;
  late final TextEditingController _commandCtrl;
  late final TextEditingController _argsCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _pluginIdCtrl;
  late final TextEditingController _orderCtrl;
  late final TextEditingController _timeoutCtrl;
  late HookEventVm _event;
  late HookTransportVm _transport;
  late bool _enabled;

  String _currentSnapshot() => jsonEncode(<Object?>[
    _nameCtrl.text,
    _scriptCtrl.text,
    _commandCtrl.text,
    _argsCtrl.text,
    _urlCtrl.text,
    _pluginIdCtrl.text,
    _orderCtrl.text,
    _timeoutCtrl.text,
    _event.name,
    _transport.name,
    _enabled,
  ]);

  @override
  void initState() {
    super.initState();
    final h = widget.editing;
    _nameCtrl = TextEditingController(text: h?.name ?? '');
    _scriptCtrl = TextEditingController(text: h?.script ?? '');
    _commandCtrl = TextEditingController(text: h?.command ?? '');
    _argsCtrl = TextEditingController(
      text: (h == null || h.args.isEmpty) ? '' : h.args.join('\n'),
    );
    _urlCtrl = TextEditingController(text: h?.url ?? '');
    _pluginIdCtrl = TextEditingController(text: h?.pluginId ?? '');
    _orderCtrl = TextEditingController(text: '${h?.order ?? 0}');
    _timeoutCtrl = TextEditingController(text: '${h?.timeoutMs ?? 5000}');
    _event = h?.event ?? HookEventVm.beforeLlmRequest;
    _transport = h?.transport ?? HookTransportVm.command;
    _enabled = !widget.safe && (h?.enabled ?? true);
    widget.dirtyTracker?.bindSnapshot(_currentSnapshot);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _scriptCtrl.dispose();
    _commandCtrl.dispose();
    _argsCtrl.dispose();
    _urlCtrl.dispose();
    _pluginIdCtrl.dispose();
    _orderCtrl.dispose();
    _timeoutCtrl.dispose();
    super.dispose();
  }

  void _selectTransport(HookTransportVm next) {
    if (next == HookTransportVm.script && _timeoutCtrl.text == '5000') {
      _timeoutCtrl.text = '2000';
    }
    _transport = next;
  }

  static List<String> _parseArgs(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const <String>[];
    return raw
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);
  }

  Future<String?> _submit() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      return '请填写 Hook 名称';
    }
    final pluginId = _pluginIdCtrl.text.trim();
    if (pluginId.isNotEmpty && !isValidPluginId(pluginId)) {
      return '插件 ID 仅支持 1–128 位字母、数字、点、下划线和连字符，首尾不能为点';
    }
    final orderText = _orderCtrl.text.trim();
    final order = orderText.isEmpty ? 0 : int.tryParse(orderText, radix: 10);
    if (order == null || order < -2147483648 || order > 2147483647) {
      return '执行顺序需为 32 位整数';
    }
    final timeoutRaw = _timeoutCtrl.text.trim();
    final script = _transport == HookTransportVm.script;
    if (script && _scriptCtrl.text.trim().isEmpty) {
      return '请填写脚本';
    }
    final parsedTimeout = timeoutRaw.isEmpty
        ? (script ? 2000 : 5000)
        : int.tryParse(timeoutRaw);
    if (parsedTimeout == null ||
        parsedTimeout < (script ? 1 : 500) ||
        parsedTimeout > (script ? 5000 : 30000)) {
      return script ? '超时需为 1–5000 ms' : '超时需为 500–30000 之间的整数 (ms)';
    }
    if (_transport == HookTransportVm.command &&
        _commandCtrl.text.trim().isEmpty) {
      return '请填写 Hook 命令';
    }
    if (_transport == HookTransportVm.http && _urlCtrl.text.trim().isEmpty) {
      return '请填写回调 URL';
    }

    final savingSnap = widget.dirtyTracker?.captureSnapshot() ?? '';
    final err = await widget.onSave(
      LifecycleHookVm(
        id: widget.editing?.id ?? '',
        name: name,
        pluginId: pluginId.isEmpty ? null : pluginId,
        order: order,
        event: _event,
        transport: _transport,
        script: script ? _scriptCtrl.text : '',
        command: _transport == HookTransportVm.command
            ? _commandCtrl.text.trim()
            : '',
        args: _transport == HookTransportVm.command
            ? _parseArgs(_argsCtrl.text)
            : const <String>[],
        url: _transport == HookTransportVm.http ? _urlCtrl.text.trim() : '',
        enabled: _enabled,
        timeoutMs: parsedTimeout,
      ),
    );
    if (mounted && err == null) widget.dirtyTracker?.commitSnapshot(savingSnap);
    return err;
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AtelierTextField(
          fieldKey: const Key('vela_hook_name_field'),
          label: 'Hook 名称',
          controller: _nameCtrl,
          hintText: '例如：回复润色脚本',
        ),
        const SizedBox(height: 10),
        AtelierResponsiveRow(
          breakpoint: 400,
          spacing: 10,
          runSpacing: 10,
          children: <Widget>[
            AtelierTextField(
              fieldKey: const Key('vela_hook_plugin_id_field'),
              label: '插件 ID（可选）',
              controller: _pluginIdCtrl,
              hintText: '留空则独立运行',
            ),
            AtelierTextField(
              fieldKey: const Key('vela_hook_order_field'),
              label: '执行顺序（小值优先）',
              controller: _orderCtrl,
              keyboardType: const TextInputType.numberWithOptions(signed: true),
              hintText: '0',
            ),
          ],
        ),
        const SizedBox(height: 10),
        AtelierCardTraySelector<HookEventVm>(
          label: '触发时机',
          value: _event,
          onChanged: (next) {
            setState(() {
              _event = next;
              if (next.scriptOnly) {
                _selectTransport(HookTransportVm.script);
              }
            });
          },
          options: HookEventVm.values
              .map(
                (ev) => AtelierCardChoice<HookEventVm>(
                  key: Key('vela_hook_event_${ev.name}'),
                  value: ev,
                  title: ev.label,
                ),
              )
              .toList(growable: false),
        ),
        const SizedBox(height: 10),
        if (_event.scriptOnly)
          Text(switch (_event) {
            HookEventVm.onToolCall => '处理自定义工具调用，仅支持内置 JS。',
            HookEventVm.onQuickAction => '响应所属插件的 run_action 动作，仅支持内置 JS。',
            _ => '实时变换流式内容，仅支持内置 JS。',
          })
        else ...[
          if (_event == HookEventVm.beforeDirector)
            const Text('导演模型运行前，注入规则、便签、预装技艺与临时候选切口。'),
          if (_event == HookEventVm.afterDirector)
            const Text('导演台本产出后，修订台本、追加便签与楼层附注卡。'),
          if (_event == HookEventVm.onRecoverableError)
            const Text('模型请求出错时可返回 {retry: true}，与回复后重试、续写合计最多两次。'),
          if (_event == HookEventVm.beforeHttpBody)
            const Text('只变换发送前的请求体，不含鉴权头。'),
          AtelierCardTraySelector<HookTransportVm>(
            label: '调用方式',
            value: _transport,
            onChanged: (next) {
              setState(() {
                _selectTransport(next);
              });
            },
            options: HookTransportVm.values
                .map(
                  (tr) => AtelierCardChoice<HookTransportVm>(
                    key: Key('vela_hook_transport_${tr.name}'),
                    value: tr,
                    title: tr.label,
                  ),
                )
                .toList(growable: false),
          ),
        ],
        const SizedBox(height: 10),
        if (_transport == HookTransportVm.script) ...<Widget>[
          AtelierTextField(
            fieldKey: const Key('vela_hook_script_field'),
            label: 'JavaScript',
            controller: _scriptCtrl,
            monospace: true,
            minLines: 4,
            maxLines: 10,
            keyboardType: TextInputType.multiline,
            hintText: 'function handle(event, api) { return {}; }',
            helperText: '默认 2 秒，最长 5 秒。',
          ),
        ] else if (_transport == HookTransportVm.command) ...<Widget>[
          AtelierTextField(
            fieldKey: const Key('vela_hook_command_field'),
            label: '命令',
            controller: _commandCtrl,
            monospace: true,
            hintText: 'python3',
          ),
          const SizedBox(height: 10),
          AtelierTextField(
            fieldKey: const Key('vela_hook_args_field'),
            label: '参数',
            controller: _argsCtrl,
            monospace: true,
            minLines: 2,
            maxLines: 4,
            hintText: '每行一个参数，例如：\nscripts/polish.py\n--strict',
          ),
          const SizedBox(height: 6),
          Text(
            '仅桌面端，通过 stdin/stdout 收发 JSON',
            key: const Key('vela_hook_command_hint'),
            style: VelaTypography.ui(fontSize: 11.5, color: theme.inkSoft),
          ),
        ] else ...<Widget>[
          AtelierTextField(
            fieldKey: const Key('vela_hook_url_field'),
            label: '回调 URL',
            controller: _urlCtrl,
            monospace: true,
            hintText: 'http://127.0.0.1:8787/hook',
          ),
        ],
        const SizedBox(height: 10),
        AtelierTextField(
          fieldKey: const Key('vela_hook_timeout_field'),
          label: '超时 (ms)',
          controller: _timeoutCtrl,
          hintText: _transport == HookTransportVm.script
              ? '2000'
              : '5000（范围 500–30000）',
          keyboardType: TextInputType.number,
        ),
        const SizedBox(height: 8),
        if (widget.safe)
          const Text('安全模式下不可启用')
        else
          AtelierSwitchRow(
            switchKey: const Key('vela_hook_enabled_switch'),
            title: '启用该 Hook',
            value: _enabled,
            onChanged: (v) {
              setState(() => _enabled = v);
            },
          ),
      ],
    );
  }
}

class _ChangeLogs extends StatefulWidget {
  const _ChangeLogs({required this.controller});
  final SettingsController controller;

  @override
  State<_ChangeLogs> createState() => _ChangeLogsState();
}

class _ChangeLogsState extends State<_ChangeLogs> {
  bool _expanded = false;
  bool _busy = false;
  int _limit = 20;
  String? _error;

  Future<void> _load([ChangeLog? undo]) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (undo != null) {
        try {
          await widget.controller.undoChangeLog(undo);
        } on ApiFailure catch (error) {
          if (error.error.code != 'undo.conflict') rethrow;
          if (!mounted) return;
          final confirmed = await showVelaConfirmModal(
            context: context,
            title: '内容已更改',
            message: '强制还原会覆盖「${undo.summary}」的后续修改。',
            confirmLabel: '强制还原',
            isDanger: true,
          );
          if (!confirmed || !mounted) return;
          await widget.controller.undoChangeLog(undo, force: true);
        }
        if (!mounted) return;
        widget.controller.shell.showNotice('已撤销');
      } else {
        await widget.controller.refreshChangeLogs();
      }
    } catch (error) {
      _error = error.toString();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _time(int value) {
    final t = DateTime.fromMillisecondsSinceEpoch(value).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.month}月${t.day}日 ${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final items = widget.controller.changeLogs;
    final error = _error ?? widget.controller.changeLogsError;
    return AtelierDisclosureCapsule(
      toggleKey: const Key('vela_change_logs'),
      summary: '写操作撤销记录',
      expanded: _expanded,
      onToggle: () {
        setState(() => _expanded = !_expanded);
        if (_expanded) _load();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error != null) Text(error, style: TextStyle(color: theme.danger)),
          if (items.isEmpty && error == null) Text(_busy ? '读取中…' : '暂无记录'),
          for (final log in items.take(_limit))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          log.summary,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          _time(log.createdAt),
                          style: VelaTypography.tabular(
                            fontSize: 12,
                            color: theme.inkSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
                  VelaPillButton(
                    key: Key('vela_undo_${log.id}'),
                    label: '撤销',
                    size: VelaButtonSize.sm,
                    variant: VelaButtonVariant.secondary,
                    onPressed: _busy ? null : () => _load(log),
                  ),
                ],
              ),
            ),
          if (items.length > _limit)
            VelaPillButton(
              key: const Key('vela_change_logs_more'),
              label: '加载更多',
              size: VelaButtonSize.sm,
              variant: VelaButtonVariant.secondary,
              onPressed: _busy
                  ? null
                  : () {
                      setState(() => _limit += 20);
                    },
            ),
        ],
      ),
    );
  }
}

class _OfficialModules extends StatelessWidget {
  const _OfficialModules(this.controller);
  final SettingsController controller;

  @override
  Widget build(BuildContext context) {
    final p = controller.policy;
    final theme = VelaTheme.of(context);
    final llmProviders = controller.providersOf(ProviderKind.llm);
    final bindings = controller.modelBindings;

    Widget slotRow(String slotKey, String label, {String? emptyLabel}) =>
        ModelSlotBindingRow(
          slotKey: slotKey,
          label: label,
          emptyLabel: emptyLabel,
          strict: VelariaModelSlots.isStrictSlot(slotKey),
          llmProviders: llmProviders,
          selectedProfileId: bindings[slotKey],
          onChanged: (profileId) =>
              controller.setModelBinding(slotKey, profileId),
        );

    Widget heading(String name, String cost) => Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          name,
          style: VelaTypography.ui(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: theme.ink,
          ),
        ),
        VelaStatusBadge(label: cost, tone: VelaBadgeTone.gold),
      ],
    );
    Widget toggle(
      String id,
      String name,
      bool value,
      NarrativePolicyVm Function(bool) change, {
      String? cost,
      String? description,
    }) => SwitchListTile.adaptive(
      key: Key('vela_policy_$id'),
      contentPadding: EdgeInsets.zero,
      title: cost == null
          ? Text(name, style: VelaTypography.ui(fontSize: 13, color: theme.ink))
          : heading(name, cost),
      subtitle: description == null
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                description,
                style: VelaTypography.ui(fontSize: 12.5, color: theme.inkSoft),
              ),
            ),
      value: value,
      onChanged: (v) {
        VelaHaptics.selection();
        controller.updatePolicy(change(v));
      },
    );
    return VelaWorkshopPanel(
      title: '官方内置模块',
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          toggle(
            'historian',
            '自动史官与记忆',
            p.enableSilentHistorian,
            (v) => p.copyWith(enableSilentHistorian: v),
            cost: '需史官模型',
            description: '每轮正文后记录人物、事实与线索，解锁记忆星图与召回透视',
          ),
          if (p.enableSilentHistorian)
            slotRow(VelariaModelSlots.historian, '史官模型'),
          const VelaHairlineDivider(),
          toggle(
            'director',
            '片场导演',
            p.enableDirector,
            (v) => p.copyWith(enableDirector: v),
            cost: '可选导演模型',
            description: '正文前预装技艺、代跑工具与检定，输出防穿帮正向台本，让主模型专心演出',
          ),
          if (p.enableDirector) ...[
            slotRow(
              VelariaModelSlots.director,
              '导演模型',
              emptyLabel: '未指定（规则预装）',
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: DirectorNotesEditor(
                notes: p.directorNotes,
                title: '全局避雷便签',
                keyPrefix: 'global',
                onChanged: (notes) =>
                    controller.updatePolicy(p.copyWith(directorNotes: notes)),
              ),
            ),
          ],
          const VelaHairlineDivider(),
          Padding(
            key: const Key('vela_policy_recall_group'),
            padding: const EdgeInsets.only(top: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading('向量与重排召回', '需向量/精排模型'),
                toggle(
                  'embedding',
                  '语义向量检索（Embedding）',
                  p.enableEmbeddingRecall,
                  (v) => p.copyWith(enableEmbeddingRecall: v),
                ),
                if (p.enableEmbeddingRecall)
                  slotRow(VelariaModelSlots.embedding, '向量模型'),
                toggle(
                  'rerank',
                  '交叉精排（Rerank）',
                  p.enableRerank,
                  (v) => p.copyWith(enableRerank: v),
                ),
                if (p.enableRerank)
                  slotRow(VelariaModelSlots.rerank, '精排模型'),
              ],
            ),
          ),
          const VelaHairlineDivider(),
          toggle(
            'agent_tools',
            '内置 Agent 工具',
            p.enableAgentTools,
            (v) => p.copyWith(enableAgentTools: v),
            cost: '占用主模型轮次',
            description: '允许模型调用记忆查询、掷骰、数值轨道、Skills 与 MCP；开启片场导演后由导演代跑工具，不占用主模型轮次',
          ),
          const VelaHairlineDivider(),
          toggle(
            'illustrations',
            '行内插图与生图',
            p.enableIllustrations,
            (v) => p.copyWith(enableIllustrations: v),
            cost: '需生图服务',
            description: '解锁段落配图、划线生图与本局插画墙',
          ),
          if (p.enableIllustrations)
            slotRow(VelariaModelSlots.promptWriter, '写词模型'),
          const VelaHairlineDivider(),
          toggle(
            'voice',
            '朗读与语音导演',
            p.enableVoice,
            (v) => p.copyWith(enableVoice: v),
            cost: '需 TTS 服务',
            description: '解锁段落朗读与底部播放条',
          ),
          if (p.enableVoice)
            slotRow(VelariaModelSlots.voiceDirector, '导演模型'),
          const VelaHairlineDivider(),
          const SizedBox(height: 10),
          slotRow(VelariaModelSlots.assistant, '创作辅助模型'),
          const VelaHairlineDivider(),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(
              '默认全关，零额外调用；关闭仅隐藏入口，不删除历史图片、音频与记忆。',
              style: VelaTypography.ui(fontSize: 12, color: theme.inkSoft),
            ),
          ),
        ],
      ),
    );
  }
}
