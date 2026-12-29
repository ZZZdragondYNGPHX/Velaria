import 'dart:async';

import 'package:flutter/material.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import 'authoring_fields.dart';
import 'scenario_workspace_page.dart';

/// 资源库 · 演员分区：左侧精装肖像卡片列表（点角直达登台），右侧沉浸详情编辑 + AI 共创助手。
class CharactersSection extends StatelessWidget {
  const CharactersSection({
    super.key,
    required this.libraryController,
    required this.stageController,
    this.compactMobile = false,
    this.settingsController,
  });

  final LibraryController libraryController;
  final StageSessionController stageController;
  final bool compactMobile;
  final SettingsController? settingsController;

  Future<void> _createNewCharacter() async {
    if (!await libraryController.confirmLeaveEditor()) return;
    await libraryController.createNewCharacter();
  }

  @override
  Widget build(BuildContext context) {
    final chars = libraryController.filteredCharacters;
    final allChars = libraryController.characters;
    final selectedId = libraryController.activeCharacterId;
    final activeChar = libraryController.resolveEditorItem(
      allChars.where((c) => c.id == selectedId).firstOrNull,
      chars.firstOrNull,
    );

    return PersonalSection(
      library: libraryController,
      builder: (context, constraints, draftFor) {
        final isWide = constraints.maxWidth >= 820;
        final listPane = _CharacterListPane(
          characters: chars,
          selectedId: activeChar?.id,
          libraryController: libraryController,
          stageController: stageController,
          compactMobile: compactMobile,
          onOpenDetailNarrow: isWide
              ? null
              : (char) {
                  final draft = draftFor(char.toActor().toJson());
                  showVelaSideSheet<void>(
                    context: context,
                    title: char.name,
                    subtitle: char.subtitle,
                    width: 520,
                    isDirty: () => draft.dirty.isDirty,
                    builder: (_) => _CharacterDetailEditor(
                      key: ValueKey<String>(char.id),
                      libraryController: libraryController,
                      settingsController: settingsController,
                      draft: draft,
                    ),
                  ).then((_) {
                    if (draft.dirty.isDirty) draft.discard();
                  });
                },
        );

        if (!isWide) {
          return listPane;
        }

        return Row(
          children: <Widget>[
            SizedBox(width: 310, child: listPane),
            const VelaHairlineDivider(axis: Axis.vertical),
            Expanded(
              child: activeChar == null
                  ? VelaEmptyState(
                      icon: Icons.person_outline_rounded,
                      title: '暂无匹配演员',
                      action: VelaPillButton(
                        label: '新建演员',
                        icon: Icons.add_rounded,
                        variant: VelaButtonVariant.primary,
                        onPressed: () => unawaited(_createNewCharacter()),
                      ),
                    )
                  : _CharacterDetailEditor(
                      key: ValueKey<String>(activeChar.id),
                      draft: draftFor(activeChar.toActor().toJson()),
                      libraryController: libraryController,
                      settingsController: settingsController,
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _CharacterListPane extends StatelessWidget {
  const _CharacterListPane({
    required this.characters,
    required this.selectedId,
    required this.libraryController,
    required this.stageController,
    required this.onOpenDetailNarrow,
    this.compactMobile = false,
  });

  final List<CharacterVm> characters;
  final String? selectedId;
  final LibraryController libraryController;
  final StageSessionController stageController;
  final ValueChanged<CharacterVm>? onOpenDetailNarrow;
  final bool compactMobile;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final batch = libraryController.batchMode;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: compactMobile
              ? const EdgeInsets.fromLTRB(16, 8, 16, 4)
              : const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: <Widget>[
              Text(
                '共 ${characters.length} 位演员',
                style: VelaTypography.tabular(
                  fontSize: 12,
                  color: theme.inkSoft,
                ),
              ),
              if (!compactMobile) ...<Widget>[
                const Spacer(),
                VelaPillButton(
                  key: const Key('vela_lib_new_character'),
                  label: '新建演员',
                  icon: Icons.add_rounded,
                  variant: VelaButtonVariant.gold,
                  size: VelaButtonSize.sm,
                  onPressed: () => unawaited(() async {
                    if (await libraryController.confirmLeaveEditor()) {
                      await libraryController.createNewCharacter();
                    }
                  }()),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: characters.isEmpty
              ? const VelaEmptyState(
                  icon: Icons.person_search_outlined,
                  title: '当前筛选下没有演员',
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
                  itemCount: characters.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final char = characters[idx];
                    final isSelected = batch
                        ? libraryController.selectedIds.contains(char.id)
                        : char.id == selectedId;
                    return VelaPaperCard(
                      key: Key('vela_lib_char_card_${char.id}'),
                      padding: const EdgeInsets.all(12),
                      borderRadius: VelaRadius.md,
                      highlighted: isSelected,
                      onTap: () {
                        if (batch) {
                          libraryController.toggleSelectItem(char.id);
                        } else if (onOpenDetailNarrow != null) {
                          unawaited(() async {
                            if (char.id != selectedId &&
                                !await libraryController.confirmLeaveEditor()) {
                              return;
                            }
                            if (!context.mounted) return;
                            libraryController.selectCharacter(char.id);
                            onOpenDetailNarrow!.call(char);
                          }());
                        } else if (char.id != selectedId) {
                          unawaited(() async {
                            if (await libraryController.confirmLeaveEditor()) {
                              libraryController.selectCharacter(char.id);
                            }
                          }());
                        }
                      },
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          if (batch) ...<Widget>[
                            Padding(
                              padding: const EdgeInsets.only(top: 18, right: 8),
                              child: Icon(
                                isSelected
                                    ? Icons.check_circle_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                size: 18,
                                color: isSelected
                                    ? theme.terracotta
                                    : theme.inkFaint,
                              ),
                            ),
                          ],
                          VelaPortraitFrame(
                            name: char.name,
                            image: char.avatarImage,
                            width: 52,
                            height: 68,
                            shape: VelaPortraitShape.bookCover,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: Text(
                                        char.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: VelaTypography.editorialTitle(
                                          fontSize: 15,
                                          color: theme.ink,
                                        ),
                                      ),
                                    ),
                                    VelaStatusBadge(
                                      label: char.group.isEmpty
                                          ? VelaL10n.library.ungrouped
                                          : char.group,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  char.subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: VelaTypography.ui(
                                    fontSize: 12,
                                    color: theme.inkSoft,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: <Widget>[
                                    const Spacer(),
                                    if (!batch)
                                      VelaPillButton(
                                        key: Key(
                                          'vela_lib_char_stage_${char.id}',
                                        ),
                                        label: '快速单聊开局',
                                        icon: Icons.play_arrow_rounded,
                                        variant: VelaButtonVariant.primary,
                                        size: VelaButtonSize.sm,
                                        onPressed: () {
                                          stageController.startNewSession(
                                            characterId: char.id,
                                          );
                                        },
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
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

class _CharacterDetailEditor extends StatelessWidget {
  const _CharacterDetailEditor({
    super.key,
    required this.draft,
    required this.libraryController,
    this.settingsController,
  });
  final PersonalDraft draft;
  final LibraryController libraryController;
  final SettingsController? settingsController;
  @override
  Widget build(BuildContext context) => PersonalEditor(
    draft: draft,
    saveKey: const Key('vela_char_save_btn'),
    save: (data) => libraryController.saveCharacter(
      CharacterVm.fromActor(sdk.Character.fromJson(data)),
    ),
    builder: (f) => actorFields(f, libraryController, personal: true),
    actions: (f) => [
      smallButton(
        '以此演员新建剧本',
        Icons.menu_book_outlined,
        () => openScenarioWorkspace(
          context,
          libraryController,
          settingsController,
          actor: sdk.Character.fromJson(f.data),
        ),
      ),
      smallButton(
        VelaL10n.library.aiCoCreator,
        Icons.auto_awesome_outlined,
        () => showVelaSideSheet<void>(
          context: context,
          title: VelaL10n.library.aiCoCreator,
          width: 400,
          builder: (ctx) => _AiCoCreatorSheetBody(
            libraryController: libraryController,
            currentProfile: f.data['profile'] as String,
            currentAppearance:
                f.nested('appearance').data['description'] as String,
            onApply: (kind, text) {
              if (kind == 'appearance') {
                f.nested('appearance').edit('description', text);
              } else {
                f.edit('profile', text);
              }
              Navigator.pop(ctx);
            },
          ),
        ),
        key: const Key('vela_char_cocreator_btn'),
      ),
    ],
  );
}

class _AiCoCreatorSheetBody extends StatefulWidget {
  const _AiCoCreatorSheetBody({
    required this.libraryController,
    required this.currentProfile,
    required this.currentAppearance,
    required this.onApply,
  });

  final LibraryController libraryController;
  final String currentProfile;
  final String currentAppearance;
  final void Function(String kind, String text) onApply;

  @override
  State<_AiCoCreatorSheetBody> createState() => _AiCoCreatorSheetBodyState();
}

class _AiCoCreatorSheetBodyState extends State<_AiCoCreatorSheetBody> {
  final TextEditingController _instructionCtrl = TextEditingController();
  String _targetKind = 'profile';
  String _generated = '';
  bool _running = false;

  @override
  void dispose() {
    _instructionCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return ListView(
      key: const Key('vela_ai_cocreator_sheet'),
      padding: const EdgeInsets.all(18),
      children: <Widget>[
        VelaSegmentedSwitch<String>(
          compact: true,
          value: _targetKind,
          onChanged: (v) => setState(() {
            _targetKind = v;
            _generated = '';
          }),
          options: const <VelaSegmentOption<String>>[
            VelaSegmentOption(value: 'profile', label: '扩写人设'),
            VelaSegmentOption(value: 'appearance', label: '提炼外貌'),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('vela_cocreator_prompt'),
          controller: _instructionCtrl,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: '你的灵感指令',
            hintText: '例如：补充她对旧怀表耿耿于怀的往事',
          ),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerRight,
          child: VelaPillButton(
            key: const Key('vela_cocreator_run'),
            label: '生成草稿',
            icon: Icons.auto_awesome_rounded,
            variant: VelaButtonVariant.primary,
            loading: _running,
            onPressed: () async {
              if (_running) return;
              setState(() => _running = true);
              final kind = _targetKind;
              try {
                final out = await widget.libraryController.runAiCoCreator(
                  kind: kind,
                  instruction: _instructionCtrl.text,
                  currentDraft: kind == 'appearance'
                      ? widget.currentAppearance
                      : widget.currentProfile,
                );
                if (mounted && kind == _targetKind) {
                  setState(() => _generated = out);
                }
              } catch (e) {
                if (context.mounted) feedback(context, '生成失败 · $e');
              } finally {
                if (mounted) setState(() => _running = false);
              }
            },
          ),
        ),
        if (_generated.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          VelaPaperCard(
            padding: const EdgeInsets.all(13),
            borderRadius: VelaRadius.md,
            highlighted: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '生成建议',
                  style: VelaTypography.ui(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: theme.teaGold,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _generated,
                  style: VelaTypography.ui(fontSize: 13, color: theme.ink),
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: VelaPillButton(
                    key: const Key('vela_cocreator_apply'),
                    label: '填入编辑器',
                    variant: VelaButtonVariant.gold,
                    size: VelaButtonSize.sm,
                    onPressed: () => widget.onApply(_targetKind, _generated),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
