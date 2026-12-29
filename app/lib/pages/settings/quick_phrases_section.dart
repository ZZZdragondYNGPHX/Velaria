import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';

class QuickPhrasesSection extends StatelessWidget {
  const QuickPhrasesSection({super.key, required this.settings});
  final SettingsController settings;

  Future<void> _edit(BuildContext context, [QuickPhraseVm? phrase]) async {
    final form = GlobalKey<FormState>();
    var label = phrase?.label ?? '';
    var text = phrase?.text ?? '';
    var saving = false;
    await showVelaModal<void>(
      context: context,
      title: phrase == null ? '新增常用短语' : '编辑常用短语',
      maxWidth: 420,
      builder: (ctx) => Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: const Key('vela_phrase_label'),
              autofocus: true,
              initialValue: label,
              decoration: const InputDecoration(labelText: '名称'),
              textInputAction: TextInputAction.next,
              onChanged: (value) => label = value,
              validator: (v) => v!.trim().isEmpty ? '请输入名称' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const Key('vela_phrase_text'),
              initialValue: text,
              decoration: const InputDecoration(labelText: '内容'),
              minLines: 2,
              maxLines: 6,
              onChanged: (value) => text = value,
              validator: (v) => v!.trim().isEmpty ? '请输入内容' : null,
            ),
          ],
        ),
      ),
      actionsBuilder: (ctx) => [
        VelaPillButton(
          key: const Key('vela_phrase_save'),
          label: '保存',
          variant: VelaButtonVariant.primary,
          onPressed: () async {
            if (saving || !form.currentState!.validate()) return;
            saving = true;
            final next = QuickPhraseVm(
              id:
                  phrase?.id ??
                  DateTime.now().microsecondsSinceEpoch.toString(),
              label: label.trim(),
              text: text.trim(),
            );
            try {
              await settings.saveQuickPhrases([
                for (final p in settings.quickPhrases)
                  p.id == phrase?.id ? next : p,
                if (phrase == null) next,
              ]);
              if (ctx.mounted && ModalRoute.of(ctx)!.isCurrent) {
                Navigator.pop(ctx);
              }
            } catch (error) {
              settings.shell.showNotice('短语保存失败：$error');
            } finally {
              saving = false;
            }
          },
        ),
      ],
    );
  }

  Future<void> _delete(BuildContext context, QuickPhraseVm phrase) async {
    if (!await showVelaConfirmModal(
      context: context,
      title: '删除常用短语',
      message: '删除「${phrase.label}」？',
      confirmLabel: '删除',
      isDanger: true,
    )) {
      return;
    }
    try {
      await settings.saveQuickPhrases([
        for (final p in settings.quickPhrases)
          if (p.id != phrase.id) p,
      ]);
    } catch (error) {
      settings.shell.showNotice('短语删除失败：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final phrases = settings.quickPhrases;
    final theme = VelaTheme.of(context);
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '常用短语  ${phrases.length}/$maxQuickPhrases',
                style: VelaTypography.ui(fontSize: 14, color: theme.ink),
              ),
            ),
            VelaPillButton(
              key: const Key('vela_phrase_add'),
              label: '新增',
              icon: Icons.add,
              variant: VelaButtonVariant.ghost,
              size: VelaButtonSize.sm,
              onPressed: phrases.length < maxQuickPhrases
                  ? () => _edit(context)
                  : null,
            ),
          ],
        ),
        for (final phrase in phrases)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(
              phrase.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              phrase.text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => _edit(context, phrase),
            trailing: IconButton(
              tooltip: '删除短语',
              onPressed: () => _delete(context, phrase),
              icon: Icon(Icons.delete_outline, size: 18, color: theme.inkSoft),
            ),
          ),
      ],
    );
  }
}
