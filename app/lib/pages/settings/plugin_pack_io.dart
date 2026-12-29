import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:interactive_client/interactive_client.dart' show ApiFailure;

import '../../app/theme.dart';
import '../../design/design.dart';
import '../../platform/document_export.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import '../library/scenario_files.dart';

const _pluginTypes = [
  XTypeGroup(
    label: 'Velaria 插件包',
    extensions: ['velaplugin'],
    mimeTypes: ['application/octet-stream', '*/*'],
  ),
];

Future<void> exportPlugin(
  BuildContext context,
  SettingsController controller,
  PluginGroup plugin,
) async {
  final name = '${plugin.pluginId}.velaplugin';
  if (Platform.isAndroid) {
    final dir = await DocumentExport.createTempExportDirectory();
    try {
      final tempPath = '${dir.path}/plugin.velaplugin';
      await controller.exportPluginPackage(
        plugin.pluginId,
        outputPath: tempPath,
      );
      if (!await DocumentExport.saveFile(
        tempPath,
        plugin.pluginId,
        'velaplugin',
        'saveDeviceFile',
        mime: 'application/octet-stream',
      )) {
        return;
      }
    } finally {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    }
  } else {
    final target = await getSaveLocation(
      suggestedName: name,
      acceptedTypeGroups: _pluginTypes,
    );
    if (target == null) return;
    await controller.exportPluginPackage(
      plugin.pluginId,
      outputPath: target.path,
    );
  }
  if (context.mounted) controller.shell.showNotice('已导出插件');
}

bool isPluginSettingsVisible(SettingsController controller) =>
    controller.shell.destination == VelaDestination.settings &&
    controller.section == SettingsSection.extensionsAndScripts;

Future<void> importPluginPackageFlow(
  BuildContext context,
  SettingsController controller,
) async {
  final picked = await pickLocalPackageFile(
    label: 'Velaria 插件包',
    extension: 'velaplugin',
    invalidMessage: '请选择 .velaplugin 插件包',
  );
  if (picked == null) return;
  try {
    if (!context.mounted ||
        !isPluginSettingsVisible(controller) ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final preview = await controller.inspectPluginPackage(picked.path);
    if (!context.mounted ||
        !isPluginSettingsVisible(controller) ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final isExisting = preview.existingVersion != null;
    final assetBadge = preview.totalAssetBytes > 0
        ? '${preview.assetCount} 项资产 · ${formatPackageBytes(preview.totalAssetBytes)}'
        : '${preview.assetCount} 项资产';
    final confirmed = await showVelaModal<bool>(
      context: context,
      title: isExisting ? '覆盖升级插件' : '导入插件',
      maxWidth: 460,
      builder: (ctx) {
        final theme = VelaTheme.of(ctx);
        return Column(
          key: const Key('vela_plugin_import_preview'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              preview.name.trim().isEmpty ? preview.pluginId : preview.name,
              style: VelaTypography.ui(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: theme.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              ['v${preview.version}', preview.pluginId]
                  .where((part) => part.isNotEmpty)
                  .join(' · '),
              style: VelaTypography.ui(fontSize: 12, color: theme.inkSoft),
            ),
            if (preview.description.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                preview.description.trim(),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: VelaTypography.ui(
                  fontSize: 13,
                  height: 1.5,
                  color: theme.inkSoft,
                ),
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (preview.hasUi)
                  const VelaStatusBadge(
                    label: '自定义界面',
                    tone: VelaBadgeTone.gold,
                  ),
                VelaStatusBadge(label: '${preview.hookCount} 条脚本钩子'),
                if (preview.quickActionCount > 0)
                  VelaStatusBadge(label: '${preview.quickActionCount} 个快捷动作'),
                if (preview.modelSlotCount > 0)
                  VelaStatusBadge(label: '${preview.modelSlotCount} 个模型槽'),
                VelaStatusBadge(label: assetBadge),
              ],
            ),
            if (isExisting) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.surfaceAlt,
                  borderRadius: VelaRadius.smAll,
                  border: Border.all(color: theme.border),
                ),
                child: Text(
                  '已安装 v${preview.existingVersion} → v${preview.version}，覆盖后可在撤销记录中还原旧版。',
                  style: VelaTypography.ui(fontSize: 12.5, color: theme.ink),
                ),
              ),
            ],
          ],
        );
      },
      actionsBuilder: (ctx) => [
        VelaPillButton(
          key: const Key('vela_confirm_cancel'),
          label: '取消',
          variant: VelaButtonVariant.ghost,
          size: VelaButtonSize.sm,
          onPressed: () => Navigator.of(ctx).pop(false),
        ),
        VelaPillButton(
          key: const Key('vela_plugin_import_confirm'),
          label: isExisting ? '覆盖升级' : '导入插件',
          variant: VelaButtonVariant.primary,
          size: VelaButtonSize.sm,
          onPressed: () => Navigator.of(ctx).pop(true),
        ),
      ],
    );
    if (confirmed != true ||
        !context.mounted ||
        !isPluginSettingsVisible(controller)) {
      return;
    }
    final result = await controller.importPluginPackage(picked.path);
    showPluginResult(
      controller,
      result,
      isExisting ? '已升级' : '已导入',
      replaced: isExisting,
    );
  } finally {
    await picked.cleanup?.call();
  }
}

void showPluginResult(
  SettingsController controller,
  PluginGroup result,
  String action, {
  bool replaced = false,
}) {
  final parts = [
    if (result.hasUi) '1 个界面',
    '${result.hookCount} 条脚本',
    '${result.assetCount} 项资产',
  ].join('、');
  final state = result.enabled
      ? '已启用'
      : controller.safeMode
      ? '默认已停用，关闭安全模式后可启用'
      : replaced
      ? '已停用'
      : '默认已停用';
  controller.shell.showNotice('$action「${result.name}」· $parts。$state');
}

Future<PluginGroup?> withPluginConfirmation(
  BuildContext context,
  Future<PluginGroup> Function(bool replace) install, {
  SettingsController? controller,
}) async {
  try {
    return await install(false);
  } on ApiFailure catch (error) {
    if (error.error.code != 'plugin.exists') rethrow;
    if (!context.mounted ||
        ModalRoute.of(context)?.isCurrent != true ||
        (controller != null && !isPluginSettingsVisible(controller))) {
      return null;
    }
    final confirmed = await showVelaConfirmModal(
      context: context,
      title: '覆盖已安装的插件？',
      message: '已安装相同 ID 的插件。覆盖后可在撤销记录中还原旧版。',
      confirmLabel: '覆盖升级',
    );
    if (!confirmed ||
        !context.mounted ||
        (controller != null && !isPluginSettingsVisible(controller))) {
      return null;
    }
    return install(true);
  }
}
