import 'package:flutter/material.dart';

import '../design/design.dart';
import '../state/app_controller.dart';
import 'theme.dart';

/// `Ctrl+K` / `Cmd+K` 全局快速直达检索面板：
/// 一键跨剧目、角色、世界、风格技艺与设置工坊跳转。
Future<void> showVelaSearchPalette({
  required BuildContext context,
  required AppShellController shellController,
  required StageSessionController stageController,
  required LibraryController libraryController,
  required SettingsController settingsController,
}) {
  return showVelaModal<void>(
    context: context,
    title: '快速直达',
    subtitle: '检索最近剧目、角色、世界、技艺与设置分区',
    maxWidth: 560,
    contentPadding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
    builder: (modalCtx) => _SearchPaletteBody(
      shellController: shellController,
      stageController: stageController,
      libraryController: libraryController,
      settingsController: settingsController,
      onClose: () => Navigator.of(modalCtx).maybePop(),
    ),
  );
}

class _SearchEntry {
  const _SearchEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.category,
    required this.icon,
    required this.onSelect,
  });

  final String id;
  final String title;
  final String subtitle;
  final String category;
  final IconData icon;
  final VoidCallback onSelect;
}

class _SearchPaletteBody extends StatefulWidget {
  const _SearchPaletteBody({
    required this.shellController,
    required this.stageController,
    required this.libraryController,
    required this.settingsController,
    required this.onClose,
  });

  final AppShellController shellController;
  final StageSessionController stageController;
  final LibraryController libraryController;
  final SettingsController settingsController;
  final VoidCallback onClose;

  @override
  State<_SearchPaletteBody> createState() => _SearchPaletteBodyState();
}

class _SearchPaletteBodyState extends State<_SearchPaletteBody> {
  final TextEditingController _queryCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  List<_SearchEntry> _buildEntries() {
    final entries = <_SearchEntry>[
      for (final s in widget.stageController.sessions)
        _SearchEntry(
          id: 'sess_${s.id}',
          title: s.title,
          subtitle: '${s.clockLabel} · ${s.worldName}',
          category: '剧目',
          icon: Icons.auto_stories_outlined,
          onSelect: () async {
            final stage = widget.stageController;
            final shell = widget.shellController;
            final origin = shell.destination;
            await stage.openSession(s.id);
            if (stage.activeStage?.session.id == s.id &&
                shell.destination == origin) {
              shell.selectDestination(VelaDestination.stage);
            }
          },
        ),
      for (final c in widget.libraryController.characters)
        _SearchEntry(
          id: 'char_${c.id}',
          title: c.name,
          subtitle: '${c.subtitle} · ${c.group.isEmpty ? '未分组' : c.group}',
          category: '角色',
          icon: Icons.person_outline_rounded,
          onSelect: () {
            widget.libraryController.jumpToCharacter(c.id);
            widget.shellController.selectDestination(VelaDestination.library);
          },
        ),
      for (final w in widget.libraryController.worlds)
        _SearchEntry(
          id: 'world_${w.id}',
          title: w.name,
          subtitle: w.calendarLabel,
          category: '世界',
          icon: Icons.public_outlined,
          onSelect: () {
            widget.libraryController.jumpToWorld(w.id);
            widget.shellController.selectDestination(VelaDestination.library);
          },
        ),
      for (final st in widget.libraryController.styles)
        _SearchEntry(
          id: 'style_${st.id}',
          title: st.name,
          subtitle: st.summary,
          category: '风格',
          icon: Icons.brush_outlined,
          onSelect: () {
            widget.libraryController.jumpToStyle(st.id);
            widget.shellController.selectDestination(VelaDestination.library);
          },
        ),
      for (final k in widget.libraryController.skills)
        _SearchEntry(
          id: 'skill_${k.id}',
          title: k.name,
          subtitle: k.triggerHint,
          category: '技艺',
          icon: Icons.psychology_alt_outlined,
          onSelect: () {
            widget.libraryController.jumpToSkill(k.id);
            widget.shellController.selectDestination(VelaDestination.library);
          },
        ),
      _SearchEntry(
        id: 'go_media',
        title: '图片与音频',
        subtitle: '画廊、引用关系、灯箱拉帘对比与批量整理',
        category: '资源库',
        icon: Icons.photo_library_outlined,
        onSelect: () {
          widget.libraryController.setSection(LibrarySection.media);
          widget.shellController.selectDestination(VelaDestination.library);
        },
      ),
      _SearchEntry(
        id: 'go_models',
        title: '模型与媒体设置',
        subtitle: 'LLM / 生图 / TTS / STT / 搜索源 / MCP',
        category: '设置',
        icon: Icons.hub_outlined,
        onSelect: () {
          widget.settingsController.setSection(SettingsSection.modelsAndMedia);
          widget.shellController.selectDestination(VelaDestination.settings);
        },
      ),
      _SearchEntry(
        id: 'go_backup',
        title: '备份与存储',
        subtitle: '空间清理、端到端加密全量备份与 WebDAV',
        category: '设置',
        icon: Icons.cloud_done_outlined,
        onSelect: () {
          widget.settingsController.setSection(
            SettingsSection.backupAndStorage,
          );
          widget.shellController.selectDestination(VelaDestination.settings);
        },
      ),
    ];

    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return entries;
    return entries
        .where(
          (e) => '${e.title} ${e.subtitle} ${e.category}'
              .toLowerCase()
              .contains(q),
        )
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final results = _buildEntries();

    return Column(
      key: const Key('vela_search_palette'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          key: const Key('vela_search_palette_input'),
          controller: _queryCtrl,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: (v) => setState(() => _query = v),
          onSubmitted: (_) {
            final current = _buildEntries();
            if (current.isEmpty) return;
            widget.onClose();
            current.first.onSelect();
          },
          decoration: InputDecoration(
            hintText: '输入剧目、角色、世界或设置关键词…',
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 18,
              color: theme.teaGold,
            ),
          ),
        ),
        const SizedBox(height: 12),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 340),
          child: results.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(child: Text('未找到匹配项')),
                )
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: results.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, idx) {
                    final item = results[idx];
                    return VelaPaperCard(
                      key: Key('vela_palette_item_${item.id}'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      borderRadius: VelaRadius.md,
                      onTap: () {
                        widget.onClose();
                        item.onSelect();
                      },
                      child: Row(
                        children: <Widget>[
                          Icon(item.icon, size: 17, color: theme.teaGold),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  item.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: VelaTypography.ui(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: theme.ink,
                                  ),
                                ),
                                Text(
                                  item.subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: VelaTypography.ui(
                                    fontSize: 11.5,
                                    color: theme.inkSoft,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          VelaStatusBadge(label: item.category),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
