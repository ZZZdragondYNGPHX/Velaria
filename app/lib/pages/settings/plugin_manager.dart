import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:interactive_client/interactive_client.dart' show ApiFailure;

import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import '../../widgets/extension_slot_sheet.dart';
import 'model_slot_binding_row.dart';
import 'plugin_pack_io.dart';

bool get _desktop => switch (defaultTargetPlatform) {
  TargetPlatform.linux ||
  TargetPlatform.windows ||
  TargetPlatform.macOS => true,
  _ => false,
};

class PluginManager extends StatefulWidget {
  const PluginManager({super.key, required this.controller});
  final SettingsController controller;

  @override
  State<PluginManager> createState() => _PluginManagerState();
}

class _PluginManagerState extends State<PluginManager> {
  bool _loading = false;
  bool _importing = false;

  Future<void> _importPackage() async {
    if (_importing) return;
    final controller = widget.controller;
    setState(() => _importing = true);
    try {
      await importPluginPackageFlow(context, controller);
    } catch (error) {
      final msg = error is FormatException ? error.message : '$error';
      if (mounted) controller.shell.showNotice('导入失败，$msg');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _load() async {
    if (_loading) return;
    final controller = widget.controller;
    setState(() => _loading = true);
    try {
      final dir = await getDirectoryPath();
      if (!mounted ||
          dir == null ||
          controller.safeMode ||
          !isPluginSettingsVisible(controller)) {
        return;
      }
      final result = await withPluginConfirmation(
        context,
        (replace) =>
            controller.reloadPluginFromDir(null, dir, replaceExisting: replace),
        controller: controller,
      );
      if (result == null || !mounted) return;
      showPluginResult(controller, result, '已加载');
    } catch (error) {
      if (mounted) controller.shell.showNotice('加载失败，$error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final controller = widget.controller;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 10,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '已安装插件',
              style: VelaTypography.ui(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: theme.ink,
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                VelaPillButton(
                  key: const Key('vela_plugin_import'),
                  label: '导入 .velaplugin',
                  icon: Icons.file_upload_outlined,
                  size: VelaButtonSize.sm,
                  variant: VelaButtonVariant.primary,
                  loading:
                      _importing && ModalRoute.of(context)?.isCurrent == true,
                  onPressed: _importing ? null : _importPackage,
                ),
                if (_desktop && !controller.safeMode)
                  VelaPillButton(
                    key: const Key('vela_plugin_directory'),
                    label: '从本地目录加载',
                    icon: Icons.folder_open_outlined,
                    size: VelaButtonSize.sm,
                    loading:
                        _loading && ModalRoute.of(context)?.isCurrent == true,
                    onPressed: _loading ? null : _load,
                  ),
              ],
            ),
          ],
        ),
        if (controller.plugins.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Text(
              '暂无插件',
              style: VelaTypography.ui(fontSize: 13, color: theme.inkSoft),
            ),
          )
        else if (controller.safeMode)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              '请先关闭安全模式',
              style: VelaTypography.ui(fontSize: 12, color: theme.inkSoft),
            ),
          ),
        for (final p in controller.plugins)
          _PluginCard(
            key: ValueKey('vela_plugin_${p.pluginId}'),
            controller: controller,
            plugin: p,
          ),
      ],
    );
  }
}

class _PluginCard extends StatefulWidget {
  const _PluginCard({
    super.key,
    required this.controller,
    required this.plugin,
  });
  final SettingsController controller;
  final PluginGroup plugin;

  @override
  State<_PluginCard> createState() => _PluginCardState();
}

class _PluginCardState extends State<_PluginCard> {
  String? _busy;
  SettingsController get controller => widget.controller;
  PluginGroup get plugin => widget.plugin;

  Future<void> _run(String action, Future<void> Function() work) async {
    if (_busy != null) return;
    final shell = controller.shell;
    setState(() => _busy = action);
    try {
      await work();
    } catch (error) {
      if (mounted) shell.showNotice('$action失败，$error');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  bool _canUpgrade(PluginGroup current) {
    if (controller.safeMode ||
        !isPluginSettingsVisible(controller) ||
        ModalRoute.of(context)?.isCurrent == false) {
      return false;
    }
    if (plugin.version != current.version ||
        plugin.updateUrl != current.updateUrl) {
      controller.shell.showNotice('插件已变更，请重新检查');
      return false;
    }
    return true;
  }

  Future<void> _check() async {
    final current = plugin;
    final PluginUpdatePreview preview;
    try {
      preview = await controller.checkPluginUpdate(current.pluginId);
    } on ApiFailure catch (error) {
      if (error.error.code == 'plugin.superseded') return;
      rethrow;
    }
    var applied = false;
    try {
      if (!mounted || !_canUpgrade(current)) return;
      if (!preview.hasUpdate) {
        controller.shell.showNotice('已是最新版本');
        return;
      }
      final action = preview.downgrade ? '降级' : '升级';
      final confirmed = await showVelaConfirmModal(
        context: context,
        title: '$action「${current.name}」？',
        message: [
          '${preview.currentVersion} → ${preview.latestVersion}',
          '来源  ${preview.host}',
          if (preview.description.trim().isNotEmpty) preview.description.trim(),
          if (preview.uiChanged) '界面入口有变更',
          if (preview.assetsChanged) '插件资产有变更',
          if (preview.nextUpdateUrl != preview.updateUrl)
            '更新地址将改为  ${preview.nextUpdateUrl ?? '未设置'}',
          if (preview.addedHooks.isNotEmpty)
            '新增 Hook  ${preview.addedHooks.join('、')}',
          if (preview.changedHooks.isNotEmpty)
            '修改 Hook  ${preview.changedHooks.join('、')}',
          if (preview.removedHooks.isNotEmpty)
            '移除 Hook  ${preview.removedHooks.join('、')}',
        ].join('\n'),
        confirmLabel: '确认$action',
      );
      if (!mounted || !confirmed || !_canUpgrade(current)) return;
      final PluginGroup result;
      try {
        result = await controller.applyPluginUpdate(
          current.pluginId,
          preview.stagedToken,
        );
      } on ApiFailure catch (error) {
        if (error.error.code == 'plugin.superseded') return;
        rethrow;
      }
      applied = true;
      if (mounted) {
        showPluginResult(controller, result, '已$action', replaced: true);
      }
    } finally {
      if (!applied && preview.hasUpdate && preview.stagedToken.isNotEmpty) {
        try {
          await controller.cancelPluginUpdate(
            current.pluginId,
            preview.stagedToken,
          );
        } catch (_) {}
      }
    }
  }

  Future<void> _uninstall() async {
    final current = plugin;
    final settings = controller;
    var clear = false;
    final choice = await showVelaModal<bool>(
      context: context,
      title: '卸载「${current.name}」？',
      maxWidth: 420,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => CheckboxListTile(
          key: const Key('vela_plugin_clear_kv'),
          contentPadding: EdgeInsets.zero,
          title: const Text('清除全局 KV（保留剧目历史数据）'),
          subtitle: clear ? const Text('清除的数据无法撤销') : null,
          value: clear,
          onChanged: (v) => update(() => clear = v ?? false),
        ),
      ),
      actionsBuilder: (ctx) => [
        VelaPillButton(
          label: '取消',
          variant: VelaButtonVariant.ghost,
          onPressed: () => Navigator.of(ctx).pop(),
        ),
        VelaPillButton(
          key: const Key('vela_plugin_uninstall_confirm'),
          label: '确认卸载',
          variant: VelaButtonVariant.danger,
          onPressed: () => Navigator.of(ctx).pop(clear),
        ),
      ],
    );
    if (choice == null || !mounted) return;
    await settings.uninstallPlugin(current.pluginId, clearKv: choice);
    settings.shell.showNotice('已卸载「${current.name}」');
  }

  Future<void> _openPanel() async {
    final extension = controller.extensions
        .where(
          (ext) =>
              ext.enabled &&
              ext.pluginId == plugin.pluginId &&
              (plugin.extensionId == null || ext.id == plugin.extensionId),
        )
        .firstOrNull;
    if (extension == null) {
      controller.shell.showNotice('未找到已启用的插件面板，请刷新插件列表');
      return;
    }
    await showExtensionSlotSheet(
      context: context,
      settingsController: controller,
      extensions: [extension],
      initialExtensionId: extension.id,
    );
  }

  Future<void> _reload() async {
    final result = await controller.reloadPluginFromDir(
      plugin.pluginId,
      plugin.devDir!,
    );
    if (mounted) showPluginResult(controller, result, '已重载');
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final safe = controller.safeMode;
    final id = plugin.pluginId;
    final small = VelaTypography.ui(fontSize: 12, color: theme.inkSoft);
    Widget action(
      String key,
      String label,
      Future<void> Function() work, {
      bool danger = false,
    }) => VelaPillButton(
      key: Key('vela_plugin_${key}_$id'),
      label: label,
      variant: danger ? VelaButtonVariant.danger : VelaButtonVariant.secondary,
      size: VelaButtonSize.sm,
      loading: _busy == label && ModalRoute.of(context)?.isCurrent == true,
      onPressed: _busy == null ? () => _run(label, work) : null,
    );
    return VelaWorkshopPanel(
      margin: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      plugin.name,
                      style: VelaTypography.ui(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: theme.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      [
                        'v${plugin.version}',
                        if (plugin.author.isNotEmpty) plugin.author,
                        id,
                      ].join(' · '),
                      style: small,
                    ),
                  ],
                ),
              ),
              Semantics(
                label: '启用${plugin.name}',
                child: Switch.adaptive(
                  key: Key('vela_plugin_switch_$id'),
                  activeTrackColor: theme.teaGold,
                  value: plugin.enabled,
                  onChanged: safe || controller.savingSafety || _busy != null
                      ? null
                      : (v) =>
                            _run('切换插件', () => controller.togglePlugin(id, v)),
                ),
              ),
            ],
          ),
          if (plugin.description.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              plugin.description,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: small,
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (plugin.slot case final slot?)
                VelaStatusBadge(
                  label: ExtensionSlotVm.fromWireValue(slot.value).label,
                  tone: VelaBadgeTone.gold,
                ),
              VelaStatusBadge(label: '${plugin.hookCount} 条脚本钩子'),
              VelaStatusBadge(label: '${plugin.assetCount} 项资产'),
              if (plugin.quickActions.isNotEmpty)
                VelaStatusBadge(label: '${plugin.quickActions.length} 个快捷动作'),
              if (plugin.devDir case final dir?)
                Tooltip(
                  message: dir,
                  child: const VelaStatusBadge(
                    label: '本地开发',
                    tone: VelaBadgeTone.entity,
                  ),
                ),
            ],
          ),
          if (plugin.modelSlots.isNotEmpty) ...[
            const SizedBox(height: 12),
            const VelaHairlineDivider(),
            const SizedBox(height: 10),
            for (final slot in plugin.modelSlots)
              ModelSlotBindingRow(
                slotKey: VelariaModelSlots.pluginSlotKey(id, slot.id),
                label: slot.name.trim().isEmpty ? slot.id : slot.name,
                description: slot.description.trim().isEmpty
                    ? null
                    : slot.description.trim(),
                strict: false,
                llmProviders: controller.providersOf(ProviderKind.llm),
                selectedProfileId: controller.modelBindings[
                    VelariaModelSlots.pluginSlotKey(id, slot.id)],
                onChanged: (profileId) => controller.setModelBinding(
                  VelariaModelSlots.pluginSlotKey(id, slot.id),
                  profileId,
                ),
              ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!safe && plugin.enabled && plugin.hasUi)
                action('open', '打开面板', _openPanel),
              if (!safe && plugin.updateUrl != null)
                action('update', '检查更新', _check),
              if (!safe && _desktop && plugin.devDir != null)
                action('reload', '重载', _reload),
              action(
                'export',
                '导出 .velaplugin',
                () => exportPlugin(context, controller, plugin),
              ),
              action('uninstall', '卸载', _uninstall, danger: true),
            ],
          ),
        ],
      ),
    );
  }
}
