import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../design/design.dart';
import '../../platform/document_export.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';

Future<void> exportStyle(LibraryController library, StyleVm style) async {
  final json = await library.exportNarrativeStyle(style.id);
  final name = String.fromCharCodes(
    style.name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').runes.take(70),
  );
  const suffix = 'velastyle.json';
  if (Platform.isAndroid) {
    final dir = await DocumentExport.createTempExportDirectory();
    try {
      final file = await File('${dir.path}/style.$suffix').writeAsString(json);
      if (!await DocumentExport.saveFile(
        file.path,
        name,
        suffix,
        'saveDeviceFile',
        mime: 'application/json',
      )) {
        return;
      }
    } finally {
      await dir.delete(recursive: true);
    }
  } else {
    final target = await getSaveLocation(
      suggestedName: '$name.$suffix',
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Velaria', extensions: ['json']),
      ],
    );
    if (target == null) return;
    await XFile.fromData(
      utf8.encode(json),
      mimeType: 'application/json',
      name: '$name.$suffix',
    ).saveTo(target.path);
  }
  library.shell.showNotice('已导出 .$suffix');
}

Future<({StyleVm style, bool extracted})?> chooseStyleDraft(
  BuildContext context,
  LibraryController library,
) async {
  final choice = await showVelaModal<String>(
    context: context,
    title: '新建风格',
    maxWidth: 380,
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (title, icon) in const [
          ('空白新建', Icons.note_add_outlined),
          ('从内置预设新建', Icons.auto_stories_outlined),
          ('从范文提炼', Icons.auto_awesome_outlined),
        ])
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(icon, color: VelaTheme.of(ctx).teaGold),
            title: Text(title),
            onTap: () => Navigator.pop(ctx, title),
          ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return null;
  if (choice == '空白新建') {
    return (
      extracted: false,
      style: StyleVm(
        id: '',
        name: '新叙事风格',
        group: library.selectedGroup == '全部' ? '未分组' : library.selectedGroup,
        summary: '',
        instructions: '',
      ),
    );
  }
  if (choice == '从范文提炼') {
    final draft = await showVelaModal<StyleVm>(
      context: context,
      title: choice,
      builder: (_) => StyleInput(library, extract: true),
    );
    return draft == null ? null : (style: draft, extracted: true);
  }
  final catalog = library.getStyleCatalog();
  final recipe = await showVelaModal<StyleVm>(
    context: context,
    title: choice,
    builder: (ctx) => FutureBuilder(
      future: catalog,
      builder: (_, snapshot) {
        if (snapshot.hasError) return Text('读取预设失败：${snapshot.error}');
        if (!snapshot.hasData) return const LinearProgressIndicator();
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final recipe in snapshot.requireData.recipes)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(recipe.name),
                subtitle: Text(recipe.summary),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pop(
                  ctx,
                  recipe.copyWith(
                    id: '',
                    isDefault: false,
                    group: library.selectedGroup == '全部'
                        ? '未分组'
                        : library.selectedGroup,
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
  return recipe == null ? null : (style: recipe, extracted: false);
}

class StyleInput extends StatefulWidget {
  const StyleInput(this.library, {super.key, this.extract = false});
  final LibraryController library;
  final bool extract;
  @override
  State<StyleInput> createState() => _StyleInputState();
}

class _StyleInputState extends State<StyleInput> {
  final text = TextEditingController();
  final name = TextEditingController();
  String? error;
  String model = '';
  bool busy = false;
  int request = 0;
  late final models = widget.library.gateway.listProviders();

  void _cancel() {
    request++;
    unawaited(widget.library.shell.stopMedia('extract_style_from_sample'));
    setState(() => busy = false);
  }

  @override
  void dispose() {
    if (widget.extract && busy) {
      unawaited(widget.library.shell.stopMedia('extract_style_from_sample'));
    }
    text.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final sample = widget.extract;
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          if (sample)
            const XTypeGroup(
              label: '范文',
              extensions: ['txt', 'md'],
              mimeTypes: ['text/plain', 'text/markdown'],
            )
          else
            const XTypeGroup(
              label: 'Velaria',
              extensions: ['json'],
              mimeTypes: ['application/json'],
            ),
        ],
      );
      if (file == null) return;
      final lower = file.name.toLowerCase();
      if (sample
          ? !lower.endsWith('.txt') && !lower.endsWith('.md')
          : !lower.endsWith('.velastyle.json')) {
        throw FormatException(
          sample ? '请选择 .txt 或 .md 文件' : '请选择 .velastyle.json 文件',
        );
      }
      final value = await file.readAsString();
      if (mounted) {
        setState(() {
          text.text = value;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = '读取失败：$e');
    }
  }

  Future<void> _run() async {
    final token = ++request;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final value = text.text.trim();
      if (value.isEmpty) {
        throw FormatException(widget.extract ? '请先填写范文' : '请先选择文件或粘贴 JSON');
      }
      StyleVm? draft;
      if (widget.extract) {
        draft = await widget.library.extractStyleFromSample(
          value,
          name: name.text.trim().isEmpty ? null : name.text.trim(),
          profileId: model.isEmpty ? null : model,
        );
      } else {
        if (!await widget.library.confirmLeaveEditor() || !mounted) {
          if (mounted) setState(() => busy = false);
          return;
        }
        await widget.library.importNarrativeStyle(value);
      }
      if (mounted && token == request && ModalRoute.of(context)!.isCurrent) {
        busy = false;
        Navigator.pop(context, draft);
      }
    } catch (e) {
      if (mounted && token == request) {
        setState(() {
          busy = false;
          error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: VelaPillButton(
          label: widget.extract ? '选择 .txt / .md' : '选择 .velastyle.json',
          size: VelaButtonSize.sm,
          icon: Icons.folder_open,
          onPressed: busy ? null : _pick,
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: text,
        readOnly: busy,
        minLines: 5,
        maxLines: 9,
        decoration: InputDecoration(
          labelText: widget.extract ? '粘贴范文' : '粘贴风格 JSON',
          alignLabelWithHint: true,
        ),
      ),
      if (widget.extract) ...[
        const SizedBox(height: 12),
        TextField(
          controller: name,
          readOnly: busy,
          decoration: const InputDecoration(labelText: '风格名称（可选）'),
        ),
        const SizedBox(height: 12),
        FutureBuilder(
          future: models,
          builder: (_, snapshot) => DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: model,
            decoration: const InputDecoration(labelText: '模型'),
            items: [
              const DropdownMenuItem(value: '', child: Text('默认辅助 / 主模型')),
              for (final p in snapshot.data ?? const <ProviderVm>[])
                if (p.kind == ProviderKind.llm && p.enabled)
                  DropdownMenuItem(
                    value: p.id,
                    child: Text(p.name, overflow: TextOverflow.ellipsis),
                  ),
            ],
            onChanged: busy ? null : (v) => setState(() => model = v ?? ''),
          ),
        ),
      ],
      if (error != null)
        Text(error!, style: TextStyle(color: VelaTheme.of(context).danger)),
      const SizedBox(height: 16),
      Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        children: [
          if (widget.extract && busy)
            VelaPillButton(label: '取消', onPressed: _cancel),
          VelaPillButton(
            label: widget.extract ? '开始提炼' : '导入',
            variant: VelaButtonVariant.primary,
            loading: busy,
            onPressed: busy ? null : _run,
          ),
        ],
      ),
    ],
  );
}
