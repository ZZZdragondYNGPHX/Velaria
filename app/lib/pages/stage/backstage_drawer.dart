import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import '../../widgets/director_desk_panel.dart';
import '../../widgets/director_widgets.dart';
import '../../widgets/engines/engines.dart';
import 'stage_style_panel.dart';

enum _BackstageTab { world, starMap, recallXRay, branches, director }

const int kBackstageBranchesTabIndex = 3;
const int kBackstageDirectorTabIndex = 4;

class BackstageDrawerContent extends StatelessWidget {
  const BackstageDrawerContent({
    super.key,
    required this.stageController,
    required this.libraryController,
    required this.settingsController,
    this.onClose,
    this.onGuidance,
    this.onOpenLightbox,
  });

  final StageSessionController stageController;
  final LibraryController libraryController;
  final SettingsController settingsController;
  final VoidCallback? onClose;
  final ValueChanged<String>? onGuidance;
  final void Function(List<LightboxImageItem> items, int initialIndex)?
  onOpenLightbox;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([stageController, settingsController]),
      builder: (context, _) {
        final stage = stageController.activeStage;
        if (stage == null) {
          return const VelaEmptyState(title: '尚未进入舞台');
        }

        final policy = settingsController.policy;
        final showDirectorDesk = policy.enableDirector && stage.enableDirector;
        final tabs = <(_BackstageTab, String, IconData)>[
          (
            _BackstageTab.world,
            VelaL10n.memory.worldAndState,
            Icons.public_rounded,
          ),
          if (showDirectorDesk)
            (
              _BackstageTab.director,
              VelaL10n.memory.directorDesk,
              Icons.movie_filter_outlined,
            ),
          if (policy.enableSilentHistorian)
            (
              _BackstageTab.starMap,
              VelaL10n.memory.starMap,
              Icons.hub_outlined,
            ),
          if (policy.showRecallXRay)
            (
              _BackstageTab.recallXRay,
              VelaL10n.memory.recallXRay,
              Icons.radar_rounded,
            ),
          (
            _BackstageTab.branches,
            policy.enableIllustrations
                ? VelaL10n.memory.branchesAndGallery
                : '分支与书签',
            Icons.call_split_rounded,
          ),
        ];
        final requested =
            _BackstageTab.values[stageController.backstageTabIndex];
        final active = tabs.any((t) => t.$1 == requested)
            ? requested
            : tabs.first.$1;
        if (active != requested) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted &&
                stageController.backstageTabIndex == requested.index) {
              stageController.setBackstageTab(active.index);
            }
          });
        }

        return Column(
          key: const Key('vela_backstage_drawer'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
              child: Row(
                children: <Widget>[
                  Icon(Icons.auto_awesome_mosaic_outlined,
                      size: 16, color: theme.teaGold),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      VelaL10n.stage.openBackstage,
                      style: VelaTypography.editorialTitle(
                        fontSize: 15.5,
                        color: theme.ink,
                      ),
                    ),
                  ),
                  VelaStatusBadge(
                    label: stage.session.clockLabel,
                    tone: VelaBadgeTone.gold,
                    icon: Icons.schedule_rounded,
                  ),
                  if (onClose != null) ...<Widget>[
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: VelaL10n.common.close,
                      onPressed: onClose,
                      icon: Icon(
                        Icons.close_rounded,
                        size: 17,
                        color: theme.inkSoft,
                      ),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(30, 30),
                        padding: EdgeInsets.zero,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: Row(
                children: List<Widget>.generate(tabs.length, (i) {
                  final (tab, label, icon) = tabs[i];
                  final selected = tab == active;
                  return Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                        right: i == tabs.length - 1 ? 0 : 4,
                      ),
                      child: Material(
                        color: selected
                            ? theme.teaGoldSoft
                            : Colors.transparent,
                        borderRadius: VelaRadius.mdAll,
                        child: InkWell(
                          key: Key('vela_backstage_tab_${tab.index}'),
                          borderRadius: VelaRadius.mdAll,
                          onTap: () =>
                              stageController.setBackstageTab(tab.index),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: VelaRadius.mdAll,
                              border: Border.all(
                                color: selected
                                    ? theme.teaGoldBorder
                                    : Colors.transparent,
                              ),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  icon,
                                  size: 15,
                                  color: selected
                                      ? theme.teaGold
                                      : theme.inkSoft,
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: VelaTypography.ui(
                                    fontSize: 11,
                                    fontWeight: selected
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    height: 1.15,
                                    color: selected
                                        ? theme.ink
                                        : theme.inkSoft,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
            const VelaHairlineDivider(),
            Expanded(
              child: switch (active) {
                _BackstageTab.world => _WorldAndStateTab(
                  policy: policy,
                  onManage: () {
                    onClose?.call();
                    settingsController.setSection(
                      SettingsSection.extensionsAndScripts,
                    );
                    settingsController.shell.selectDestination(
                      VelaDestination.settings,
                    );
                  },
                  onGuidance: onGuidance,
                  library: libraryController,
                  stage: stage,
                  stageController: stageController,
                ),
                _BackstageTab.starMap => _StarMapTab(
                  stage: stage,
                  stageController: stageController,
                ),
                _BackstageTab.recallXRay => _RecallXRayTab(
                  showStarMap: policy.enableSilentHistorian,
                  stage: stage,
                  stageController: stageController,
                ),
                _BackstageTab.branches => _BranchesAndGalleryTab(
                  showGallery: policy.enableIllustrations,
                  stage: stage,
                  stageController: stageController,
                  libraryController: libraryController,
                  onOpenLightbox: onOpenLightbox,
                ),
                _BackstageTab.director => DirectorDeskPanel(
                  stage: stage,
                  stageController: stageController,
                ),
              },
            ),
          ],
        );
      },
    );
  }
}

class _WorldAndStateTab extends StatelessWidget {
  final LibraryController library;
  final ValueChanged<String>? onGuidance;
  final NarrativePolicyVm policy;
  final VoidCallback onManage;
  const _WorldAndStateTab({
    required this.policy,
    required this.onManage,
    required this.onGuidance,
    required this.library,
    required this.stage,
    required this.stageController,
  });

  final StageStateVm stage;
  final StageSessionController stageController;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final visibleClaims = stage.epistemicStrict
        ? stage.claims.where((c) => c.visibleToActor).toList(growable: false)
        : stage.claims;
    final pendingBackfills = stageController.pendingBackfillPassages;
    final isBatching = stageController.isBatchBackfilling;

    return ListView(
      key: const Key('vela_backstage_world_tab'),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
      children: <Widget>[
        if (pendingBackfills.isNotEmpty || isBatching) ...<Widget>[
          VelaPaperCard(
            key: const Key('vela_backstage_backfill_banner'),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            borderRadius: VelaRadius.md,
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.auto_fix_high_rounded,
                  size: 14,
                  color: theme.terracotta,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    isBatching
                        ? '补抽中 (${stageController.batchBackfillDone}/${stageController.batchBackfillTotal})'
                        : '${pendingBackfills.length} 层待补抽记忆',
                    style: VelaTypography.ui(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: theme.ink,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                VelaPillButton(
                  key: const Key('vela_backstage_backfill_all_btn'),
                  label: isBatching
                      ? VelaL10n.stage.backfillingChronicle
                      : VelaL10n.stage.backfillAll,
                  size: VelaButtonSize.sm,
                  variant: VelaButtonVariant.gold,
                  onPressed:
                      isBatching || stageController.isAnyBackfillRunning
                      ? null
                      : () => stageController.backfillAllPendingChronicles(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        Material(
          color: Colors.transparent,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('身份与叙事风格'),
            subtitle: Text(stage.session.snapshot?.playerName ?? '剧本预设'),
            trailing: const Icon(Icons.tune),
            onTap: () => showStageIdentity(
              context,
              library,
              stageController,
              session: stage.session,
            ),
          ),
        ),
        StageStylePanel(
          stageController,
          stage,
          onGuidance,
          key: ValueKey(stage.session.id),
        ),
        // 认知视角切换
        VelaPaperCard(
          padding: const EdgeInsets.all(13),
          borderRadius: VelaRadius.md,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '认知与叙事视角',
                style: VelaTypography.ui(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: theme.ink,
                ),
              ),
              const SizedBox(height: 8),
              VelaSegmentedSwitch<bool>(
                compact: true,
                value: stage.epistemicStrict,
                onChanged: (strict) =>
                    stageController.updateToggles(epistemicStrict: strict),
                options: <VelaSegmentOption<bool>>[
                  VelaSegmentOption(
                    value: true,
                    label: VelaL10n.memory.actorFogOn,
                    icon: Icons.visibility_off_outlined,
                  ),
                  VelaSegmentOption(
                    value: false,
                    label: VelaL10n.memory.actorFogOff,
                    icon: Icons.visibility_outlined,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          '${stage.session.worldName} · ${stage.session.characterName}',
          style: VelaTypography.ui(fontSize: 13, color: theme.ink),
        ),
        if (!policy.enableSilentHistorian && !policy.enableDirector)
          TextButton(
            onPressed: onManage,
            child: const Text('前往「扩展与模块」开启史官与导演'),
          ),
        if (policy.enableSilentHistorian) ...[
          const SizedBox(height: 14),
          // 在场与局内实体
          VelaSectionTitle(
            title: '在场与局内实体',
            icon: Icons.groups_outlined,
            count: stage.entities.length,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: stage.entities
                .map((ent) {
                  return Tooltip(
                    message: ent.summary,
                    child: VelaStatusBadge(
                      label: '${ent.name} · ${localizedEntityKind(ent.kind)}',
                      tone: ent.presentInScene
                          ? VelaBadgeTone.entity
                          : VelaBadgeTone.neutral,
                      dot: ent.presentInScene,
                    ),
                  );
                })
                .toList(growable: false),
          ),
          const SizedBox(height: 16),
          // 有效事实清单（支持点开微调/确认/遗忘）
          VelaSectionTitle(
            title: '活态事实与认知',
            subtitle: stage.epistemicStrict
                ? '当前按角色视角隐藏未获知事实'
                : '全知模式：展示全部世界事实',
            icon: Icons.fact_check_outlined,
            count: visibleClaims.length,
          ),
          const SizedBox(height: 8),
          if (visibleClaims.isEmpty)
            Text(
              '当前视角下暂无已归档事实',
              style: VelaTypography.ui(fontSize: 12.5, color: theme.inkFaint),
            )
          else
            ...visibleClaims.map(
              (claim) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: VelaPaperCard(
                  key: Key('vela_claim_${claim.id}'),
                  padding: const EdgeInsets.all(12),
                  borderRadius: VelaRadius.md,
                  onTap: () => _showClaimEditModal(context, claim),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              '${claim.subject} · ${claim.predicate}',
                              style: VelaTypography.ui(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: theme.ink,
                              ),
                            ),
                          ),
                          VelaStatusBadge(
                            label: claim.confirmed ? '已确认' : '待核实',
                            tone: claim.confirmed
                                ? VelaBadgeTone.success
                                : VelaBadgeTone.loop,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        claim.value,
                        style: VelaTypography.ui(
                          fontSize: 12.5,
                          color: theme.inkSoft,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
        if (stage.inventory.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          InventoryGridCard(
            items: stage.inventory
                .map((i) => i.toInventoryItemData())
                .toList(growable: false),
            onUseItem: (item) =>
                stageController.sendMessage('我取出随身携带的「${item.name}」仔细检视。'),
          ),
        ],
        if (policy.enableSilentHistorian) ...[
          const SizedBox(height: 16),
          // 未决线索与离场局势
          VelaSectionTitle(
            title: '未决线索与离场局势',
            icon: Icons.timeline_rounded,
            count: stage.threads.length,
          ),
          const SizedBox(height: 8),
          if (stage.threads.isEmpty)
            Text(
              '暂无挂起伏笔',
              style: VelaTypography.ui(fontSize: 12.5, color: theme.inkFaint),
            )
          else
            ...stage.threads.map(
              (thread) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: VelaPaperCard(
                  key: Key('vela_thread_${thread.id}'),
                  padding: const EdgeInsets.all(12),
                  borderRadius: VelaRadius.md,
                  highlighted: thread.status == '临近到期',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              thread.title,
                              style: VelaTypography.ui(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: theme.ink,
                              ),
                            ),
                          ),
                          VelaStatusBadge(
                            label: thread.status,
                            tone: thread.status == '临近到期'
                                ? VelaBadgeTone.terracotta
                                : VelaBadgeTone.loop,
                          ),
                        ],
                      ),
                      if (thread.dueClockLabel != null) ...<Widget>[
                        const SizedBox(height: 4),
                        Text(
                          '节点：${thread.dueClockLabel}',
                          style: VelaTypography.tabular(
                            fontSize: 11.5,
                            color: theme.teaGold,
                          ),
                        ),
                      ],
                      if (thread.isEventPressureClock) ...<Widget>[
                        const SizedBox(height: 6),
                        EventPressureMeter(
                          key: Key('vela_world_thread_pressure_${thread.id}'),
                          pressure: thread.pressure,
                          pressureMax: thread.pressureMax,
                          compact: true,
                        ),
                      ],
                      const SizedBox(height: 4),
                      Text(
                        thread.summary,
                        style: VelaTypography.ui(
                          fontSize: 12.5,
                          color: theme.inkSoft,
                        ),
                      ),
                      if (thread.kind == '离场局势' &&
                          thread.status != '已推进') ...<Widget>[
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: VelaPillButton(
                            key: Key('vela_advance_thread_${thread.id}'),
                            label: VelaL10n.memory.advanceOffscreen,
                            icon: Icons.fast_forward_rounded,
                            variant: VelaButtonVariant.gold,
                            size: VelaButtonSize.sm,
                            onPressed: () => stageController
                                .advanceOffscreenThread(thread.id),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }

  Future<void> _showClaimEditModal(BuildContext context, ClaimVm claim) {
    return showVelaModal<void>(
      context: context,
      title: '微调事实 · ${claim.subject}',
      subtitle: '第 ${claim.floor} 层归档',
      builder: (modalCtx) => _ClaimEditModalBody(
        claim: claim,
        onForget: () {
          stageController.updateClaim(claim.id, forget: true);
          Navigator.of(modalCtx).maybePop();
        },
        onToggleConfirmed: () {
          stageController.updateClaim(
            claim.id,
            confirmed: !claim.confirmed,
          );
          Navigator.of(modalCtx).maybePop();
        },
        onSave: (val) {
          stageController.updateClaim(claim.id, value: val);
          Navigator.of(modalCtx).maybePop();
        },
      ),
    );
  }
}

class _StarMapTab extends StatelessWidget {
  const _StarMapTab({
    required this.stage,
    required this.stageController,
  });

  final StageStateVm stage;
  final StageSessionController stageController;

  static sdk.Attitude _toSdkAttitude(StarMapBeliefAttitude attitude) =>
      switch (attitude) {
        StarMapBeliefAttitude.accepts => sdk.Attitude.accepts,
        StarMapBeliefAttitude.doubts => sdk.Attitude.doubts,
        StarMapBeliefAttitude.rejects => sdk.Attitude.rejects,
      };

  @override
  Widget build(BuildContext context) {
    final starMap = stage.starMap;
    final nodes = starMap.nodes;
    final edges = starMap.edges;
    final slice = stageController.starMapFloorSlice;
    final loadingEmpty = stageController.starMapLoading && nodes.isEmpty;
    final errorEmpty = stageController.starMapError != null && nodes.isEmpty;
    final lensCandidates = starMap.viewerLensCandidates;
    final showViewerLens = !stage.epistemicStrict && lensCandidates.isNotEmpty;
    final activeViewerId = stage.epistemicStrict
        ? null
        : stageController.starMapViewerEntityId;
    final isHistorySlice =
        slice != null || stageController.committedStarMapFloorSlice != null;
    final beliefActionsDisabled =
        stageController.isRevisingBelief ||
        stageController.isStarMapLensPending ||
        stageController.starMapLoading ||
        stageController.starMapError != null;

    return Padding(
      key: const Key('vela_backstage_starmap_tab'),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              if (showViewerLens)
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _StarMapViewerLensChip(
                      candidates: lensCandidates,
                      selectedEntityId: activeViewerId,
                      onSelected: stageController.setStarMapViewerEntityId,
                    ),
                  ),
                )
              else
                const Spacer(),
              if (showViewerLens) const SizedBox(width: 8),
              VelaPillButton(
                key: const Key('vela_starmap_fullscreen_btn'),
                label: '全屏星图',
                icon: Icons.open_in_full_rounded,
                variant: VelaButtonVariant.secondary,
                size: VelaButtonSize.sm,
                onPressed: () => _openFullscreenStarMap(context),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: ClipRRect(
              borderRadius: VelaRadius.mdAll,
              child: MemoryStarMap(
                sessionId: stage.session.id,
                nodes: nodes,
                edges: edges,
                selectedNodeId: stageController.selectedStarNodeId,
                onSelectNode: stageController.selectStarNode,
                recallWave: stageController.activeRecallWave,
                actorFogEnabled: stage.epistemicStrict,
                viewerEntityId: activeViewerId,
                isRevisingBelief: stageController.isRevisingBelief,
                beliefActionsDisabled: beliefActionsDisabled,
                isHistorySlice: isHistorySlice,
                onBackToLatestFloor: () =>
                    stageController.setStarMapFloorSlice(null),
                onReviseEntityBelief: (entityId, claimId, attitude) =>
                    stageController.reviseEntityBelief(
                      entityId,
                      claimId,
                      attitude: _toSdkAttitude(attitude),
                    ),
                onForgetClaimForEntity: stageController.forgetClaimForEntity,
                isLoading: stageController.starMapLoading,
                errorMessage: stageController.starMapError,
                onRetry: stageController.retryStarMap,
              ),
            ),
          ),
          const SizedBox(height: 10),
          MemoryTimeScrubber(
            minFloor: starMap.minFloor,
            maxFloor: stageController.starMapHeadMaxFloor,
            selectedFloor: slice,
            onFloorChanged: stageController.setStarMapFloorSlice,
            storyClockLabel: starMap.clockLabel,
            entityCount: starMap.entityCount,
            eventCount: starMap.eventCount,
            factCount: starMap.factCount,
            threadCount: starMap.threadCount,
            riftCount: starMap.riftCount,
            secretCount: starMap.secretCount,
            activeEdgeCount: starMap.activeEdgeCount,
            invalidEdgeCount: starMap.invalidEdgeCount,
            farZoneCount: starMap.farZoneCount,
            bridgeZoneCount: starMap.bridgeZoneCount,
            activeZoneCount: starMap.activeZoneCount,
            isLoading: loadingEmpty,
            hasError: errorEmpty,
            isPendingSlice: stageController.isStarMapSlicePending,
            hasSliceError: stageController.starMapError != null,
            contextKey:
                '${stage.session.id}|${stage.epistemicStrict}|${activeViewerId ?? ''}',
          ),
        ],
      ),
    );
  }

  Future<void> _openFullscreenStarMap(BuildContext context) {
    final initialStage = stageController.activeStage ?? stage;
    final openedSessionId = initialStage.session.id;
    var closingForSwitch = false;
    return showVelaModal<void>(
      context: context,
      title: '${initialStage.session.title} · 记忆星图',
      subtitle: initialStage.starMap.clockLabel,
      maxWidth: 960,
      contentPadding: const EdgeInsets.all(14),
      builder: (_) => ListenableBuilder(
        listenable: stageController,
        builder: (modalCtx, _) {
          final liveStage = stageController.activeStage;
          if (liveStage == null || liveStage.session.id != openedSessionId) {
            if (!closingForSwitch) {
              closingForSwitch = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (modalCtx.mounted) {
                  Navigator.of(modalCtx).maybePop();
                }
              });
            }
            return const SizedBox(
              key: Key('vela_fullscreen_starmap_body'),
              height: 520,
              child: VelaEmptyState(title: '剧目已切换'),
            );
          }
          final liveCandidates = liveStage.starMap.viewerLensCandidates;
          final showLens =
              !liveStage.epistemicStrict && liveCandidates.isNotEmpty;
          final liveViewerId = liveStage.epistemicStrict
              ? null
              : stageController.starMapViewerEntityId;
          final liveHistorySlice =
              stageController.starMapFloorSlice != null ||
              stageController.committedStarMapFloorSlice != null;
          final liveBeliefDisabled =
              stageController.isRevisingBelief ||
              stageController.isStarMapLensPending ||
              stageController.starMapLoading ||
              stageController.starMapError != null;
          final modalHeight = math.min(
            520.0,
            math.max(300.0, MediaQuery.sizeOf(modalCtx).height * 0.65),
          );
          return SizedBox(
            key: const Key('vela_fullscreen_starmap_body'),
            height: modalHeight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (showLens) ...<Widget>[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _StarMapViewerLensChip(
                      key: const Key('vela_fullscreen_starmap_viewer_lens'),
                      candidates: liveCandidates,
                      selectedEntityId: liveViewerId,
                      onSelected: stageController.setStarMapViewerEntityId,
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                Expanded(
                  child: MemoryStarMap(
                    sessionId: '${liveStage.session.id}_full',
                    nodes: liveStage.starMap.nodes,
                    edges: liveStage.starMap.edges,
                    selectedNodeId: stageController.selectedStarNodeId,
                    onSelectNode: stageController.selectStarNode,
                    recallWave: stageController.activeRecallWave,
                    actorFogEnabled: liveStage.epistemicStrict,
                    viewerEntityId: liveViewerId,
                    isRevisingBelief: stageController.isRevisingBelief,
                    beliefActionsDisabled: liveBeliefDisabled,
                    isHistorySlice: liveHistorySlice,
                    onBackToLatestFloor: () =>
                        stageController.setStarMapFloorSlice(null),
                    onReviseEntityBelief: (entityId, claimId, attitude) =>
                        stageController.reviseEntityBelief(
                          entityId,
                          claimId,
                          attitude: _toSdkAttitude(attitude),
                        ),
                    onForgetClaimForEntity:
                        stageController.forgetClaimForEntity,
                    isLoading: stageController.starMapLoading,
                    errorMessage: stageController.starMapError,
                    onRetry: stageController.retryStarMap,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

const String _kOmniscientLensSentinel = '__omniscient_all__';

class _StarMapViewerLensChip extends StatelessWidget {
  const _StarMapViewerLensChip({
    super.key,
    required this.candidates,
    required this.selectedEntityId,
    required this.onSelected,
  });

  final List<({String id, String name})> candidates;
  final String? selectedEntityId;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final activeCandidate = selectedEntityId == null
        ? null
        : candidates.where((e) => e.id == selectedEntityId).firstOrNull;
    final hasLens = activeCandidate != null;
    final label = hasLens
        ? '透镜 · ${activeCandidate.name}'
        : VelaL10n.memory.viewerLensAll;
    final accent = hasLens ? theme.rift : theme.inkSoft;

    return PopupMenuButton<String>(
      key: key == null ? const Key('vela_starmap_viewer_lens') : null,
      tooltip: '切换角色认知透镜',
      position: PopupMenuPosition.under,
      color: theme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: VelaRadius.mdAll,
        side: BorderSide(color: theme.borderStrong),
      ),
      onSelected: (value) =>
          onSelected(value == _kOmniscientLensSentinel ? null : value),
      itemBuilder: (_) => <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: _kOmniscientLensSentinel,
          height: 36,
          child: Row(
            children: <Widget>[
              Icon(
                !hasLens
                    ? Icons.check_rounded
                    : Icons.public_outlined,
                size: 15,
                color: !hasLens ? theme.teaGold : theme.inkFaint,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  VelaL10n.memory.viewerLensAll,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.ui(
                    fontSize: 12.5,
                    fontWeight: !hasLens ? FontWeight.w600 : FontWeight.w400,
                    color: theme.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(height: 6),
        for (final ent in candidates)
          PopupMenuItem<String>(
            value: ent.id,
            height: 36,
            child: Row(
              children: <Widget>[
                Icon(
                  ent.id == selectedEntityId
                      ? Icons.check_rounded
                      : Icons.person_outline_rounded,
                  size: 15,
                  color: ent.id == selectedEntityId
                      ? theme.rift
                      : theme.inkFaint,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    ent.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: VelaTypography.ui(
                      fontSize: 12.5,
                      fontWeight: ent.id == selectedEntityId
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: theme.ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        constraints: const BoxConstraints(maxWidth: 210),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
        decoration: BoxDecoration(
          color: hasLens
              ? theme.rift.withValues(alpha: theme.isDark ? 0.18 : 0.10)
              : theme.surfaceAlt,
          borderRadius: VelaRadius.pillAll,
          border: Border.all(
            color: hasLens
                ? theme.rift.withValues(alpha: theme.isDark ? 0.48 : 0.36)
                : theme.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.visibility_outlined, size: 13.5, color: accent),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: VelaTypography.ui(
                  fontSize: 12,
                  fontWeight: hasLens ? FontWeight.w600 : FontWeight.w500,
                  height: 1.2,
                  color: hasLens ? theme.rift : theme.ink,
                ),
              ),
            ),
            const SizedBox(width: 3),
            Icon(Icons.expand_more_rounded, size: 14, color: accent),
          ],
        ),
      ),
    );
  }
}

String _formatRecallScore(double score) {
  if (!score.isFinite || score == 0) return '0';
  final abs = score.abs();
  if (abs >= 100) return score.toStringAsFixed(0);
  if (abs >= 10) return score.toStringAsFixed(1);
  return score.toStringAsFixed(2);
}

String? _localizedRecallItemKind(String rawKind) => switch (rawKind) {
  'event' => VelaL10n.memory.kindEvent,
  'fact' => VelaL10n.memory.kindFact,
  'state' => '状态',
  'thread' => VelaL10n.memory.kindLoop,
  'entity' => VelaL10n.memory.kindEntity,
  'bridge' => VelaL10n.memory.zoneBridge,
  'clock' => '时钟',
  'tracker' => '轨道',
  _ => null,
};

class _RecallXRayTab extends StatefulWidget {
  final bool showStarMap;
  const _RecallXRayTab({
    required this.showStarMap,
    required this.stage,
    required this.stageController,
  });

  final StageStateVm stage;
  final StageSessionController stageController;

  @override
  State<_RecallXRayTab> createState() => _RecallXRayTabState();
}

class _RecallXRayTabState extends State<_RecallXRayTab> {
  bool _excludedExpanded = true;

  Widget _buildCandidateCard({
    required BuildContext context,
    required VelaTheme theme,
    required RecallCandidateVm cand,
    required double maxScore,
    required Map<String, StarMapNode> starNodeById,
  }) {
    final stage = widget.stage;
    final masked = stage.epistemicStrict && !cand.knownToActor;
    final barRatio = maxScore > 0 && cand.score.isFinite
        ? (cand.score / maxScore).clamp(0.0, 1.0)
        : 0.0;
    final displayFloor = cand.floor > 0
        ? cand.floor
        : starNodeById[cand.nodeId]?.exactFloor;
    final kindBadge = _localizedRecallItemKind(cand.itemKind);
    final showBridgeBadge = cand.isBridge && cand.itemKind != 'bridge';
    final canJumpToNode =
        widget.showStarMap && !masked && starNodeById.containsKey(cand.nodeId);

    final card = VelaPaperCard(
      key: Key('vela_xray_cand_${cand.id}'),
      padding: const EdgeInsets.all(13),
      borderRadius: VelaRadius.md,
      highlighted: cand.included && !masked,
      onTap: !canJumpToNode
          ? null
          : () => widget.stageController.triggerRecallRipple(
              cand,
              focusStarMap: true,
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  masked ? '迷雾遮蔽记忆（角色未知）' : cand.label,
                  style: VelaTypography.ui(
                    fontSize: 13,
                    fontWeight: cand.included
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: masked
                        ? theme.inkFaint
                        : cand.included
                        ? theme.ink
                        : theme.inkSoft,
                  ),
                ),
              ),
              VelaStatusBadge(
                key: Key('vela_xray_score_${cand.id}'),
                label: _formatRecallScore(cand.score),
                tone: cand.included
                    ? VelaBadgeTone.gold
                    : VelaBadgeTone.neutral,
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: VelaRadius.pillAll,
            child: SizedBox(
              height: 4,
              child: ColoredBox(
                color: theme.surfaceAlt,
                child: FractionallySizedBox(
                  key: Key('vela_xray_bar_${cand.id}'),
                  alignment: Alignment.centerLeft,
                  widthFactor: barRatio,
                  child: ColoredBox(
                    color: cand.included ? theme.teaGold : theme.inkFaint,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: <Widget>[
              VelaStatusBadge(
                label: cand.included ? '已入选' : '未入选',
                tone: cand.included
                    ? VelaBadgeTone.success
                    : VelaBadgeTone.neutral,
              ),
              if (kindBadge != null)
                VelaStatusBadge(
                  label: kindBadge,
                  tone: cand.itemKind == 'bridge'
                      ? VelaBadgeTone.gold
                      : VelaBadgeTone.neutral,
                ),
              if (showBridgeBadge)
                VelaStatusBadge(
                  label: VelaL10n.memory.zoneBridge,
                  tone: VelaBadgeTone.gold,
                ),
              if (displayFloor != null && displayFloor > 0)
                VelaStatusBadge(
                  label: '第 $displayFloor 层',
                  tone: VelaBadgeTone.neutral,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            cand.reason,
            style: VelaTypography.ui(
              fontSize: 12,
              color: cand.included ? theme.teaGold : theme.inkFaint,
            ),
          ),
          if (!masked && cand.excerpt.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              cand.excerpt,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: VelaTypography.ui(fontSize: 12, color: theme.inkSoft),
            ),
          ],
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: cand.included ? card : Opacity(opacity: 0.72, child: card),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final stage = widget.stage;
    final xray = stage.recallXRay;
    final ratio = xray.tokenBudget > 0
        ? (xray.tokenUsed / xray.tokenBudget).clamp(0.0, 1.0)
        : 0.0;
    final hasMemoryBudget =
        xray.memoryBudget != null && xray.memoryBudget! > 0;
    final memoryUsed = xray.memoryUsed ?? 0;
    final memoryRatio = hasMemoryBudget
        ? (memoryUsed / xray.memoryBudget!).clamp(0.0, 1.0)
        : 0.0;
    final maxScore = xray.candidates.fold<double>(
      0.0,
      (best, c) => c.score.isFinite && c.score > best ? c.score : best,
    );
    final starNodeById = <String, StarMapNode>{
      for (final n in stage.starMap.nodes) n.id: n,
    };
    final includedItems = xray.candidates
        .where((c) => c.included)
        .toList(growable: false);
    final excludedItems = xray.candidates
        .where((c) => !c.included)
        .toList(growable: false);

    return ListView(
      key: const Key('vela_backstage_xray_tab'),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
      children: <Widget>[
        // 总预算与记忆预算条
        VelaPaperCard(
          padding: const EdgeInsets.all(14),
          borderRadius: VelaRadius.md,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Text(
                          '本轮召回预算',
                          style: VelaTypography.ui(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: theme.ink,
                          ),
                        ),
                        VelaStatusBadge(
                          key: const Key('vela_xray_mode_badge'),
                          label: xray.isLastGeneration
                              ? VelaL10n.memory.recallLastGeneration
                              : VelaL10n.memory.recallLivePreview,
                          tone: xray.isLastGeneration
                              ? VelaBadgeTone.gold
                              : VelaBadgeTone.neutral,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${xray.tokenUsed} / ${xray.tokenBudget} tok',
                    style: VelaTypography.tabular(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: theme.teaGold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: VelaRadius.pillAll,
                child: SizedBox(
                  height: 6,
                  child: ColoredBox(
                    color: theme.surfaceAlt,
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: ratio,
                      child: ColoredBox(color: theme.teaGold),
                    ),
                  ),
                ),
              ),
              if (hasMemoryBudget) ...<Widget>[
                const SizedBox(height: 8),
                Row(
                  key: const Key('vela_xray_memory_budget'),
                  children: <Widget>[
                    Text(
                      '记忆预算',
                      style: VelaTypography.ui(
                        fontSize: 11.5,
                        color: theme.inkSoft,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '$memoryUsed / ${xray.memoryBudget} tok',
                      style: VelaTypography.tabular(
                        fontSize: 11.5,
                        color: theme.inkSoft,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: VelaRadius.pillAll,
                  child: SizedBox(
                    height: 4,
                    child: ColoredBox(
                      color: theme.surfaceAlt,
                      child: FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: memoryRatio,
                        child: ColoredBox(color: theme.terracotta),
                      ),
                    ),
                  ),
                ),
              ],
              if (xray.bridgeNodeIds.isNotEmpty ||
                  xray.selectedEdgeIds.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: <Widget>[
                    if (xray.bridgeNodeIds.isNotEmpty)
                      VelaStatusBadge(
                        key: const Key('vela_xray_bridge_summary'),
                        label:
                            '${VelaL10n.memory.zoneBridge} ${xray.bridgeNodeIds.length}',
                        tone: VelaBadgeTone.gold,
                      ),
                    if (xray.selectedEdgeIds.isNotEmpty)
                      VelaStatusBadge(
                        key: const Key('vela_xray_edges_summary'),
                        label: '关联边 ${xray.selectedEdgeIds.length}',
                        tone: VelaBadgeTone.neutral,
                      ),
                  ],
                ),
              ],
              if (widget.showStarMap) const SizedBox(height: 8),
              if (widget.showStarMap)
                Text(
                  '轻点星图候选即可触发召回涟漪与因果边高亮。',
                  style: VelaTypography.ui(
                    fontSize: 11.5,
                    color: theme.inkSoft,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (xray.candidates.isEmpty)
          const VelaEmptyState(
            icon: Icons.radar_outlined,
            title: '暂无本轮召回记录',
          )
        else ...<Widget>[
          for (final cand in includedItems)
            _buildCandidateCard(
              context: context,
              theme: theme,
              cand: cand,
              maxScore: maxScore,
              starNodeById: starNodeById,
            ),
          if (excludedItems.isNotEmpty) ...<Widget>[
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: InkWell(
                key: const Key('vela_xray_excluded_toggle'),
                borderRadius: VelaRadius.smAll,
                onTap: () =>
                    setState(() => _excludedExpanded = !_excludedExpanded),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 4,
                  ),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        _excludedExpanded
                            ? Icons.expand_more_rounded
                            : Icons.chevron_right_rounded,
                        size: 16,
                        color: theme.inkFaint,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '未入选 (${excludedItems.length})',
                        style: VelaTypography.ui(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: theme.inkFaint,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_excludedExpanded)
              for (final cand in excludedItems)
                _buildCandidateCard(
                  context: context,
                  theme: theme,
                  cand: cand,
                  maxScore: maxScore,
                  starNodeById: starNodeById,
                ),
          ],
        ],
      ],
    );
  }
}

class _BranchesAndGalleryTab extends StatelessWidget {
  final bool showGallery;
  const _BranchesAndGalleryTab({
    required this.showGallery,
    required this.stage,
    required this.stageController,
    required this.libraryController,
    required this.onOpenLightbox,
  });

  final StageStateVm stage;
  final StageSessionController stageController;
  final LibraryController libraryController;
  final void Function(List<LightboxImageItem> items, int initialIndex)?
  onOpenLightbox;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final illustrations = showGallery
        ? stage.allIllustrations
        : const <IllustrationCandidateVm>[];

    return ListView(
      key: const Key('vela_backstage_branches_tab'),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
      children: <Widget>[
        VelaSectionTitle(
          title: '世界线分支与书签',
          icon: Icons.call_split_rounded,
          count: stage.branches.length,
          trailing: VelaPillButton(
            key: const Key('vela_create_bookmark_btn'),
            label: '存书签',
            icon: Icons.bookmark_add_outlined,
            variant: VelaButtonVariant.gold,
            size: VelaButtonSize.sm,
            onPressed: () => stageController.createBookmark(
              '书签 · 第 ${stage.passages.length} 层',
            ),
          ),
        ),
        const SizedBox(height: 10),
        ...stage.branches.map(
          (br) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: VelaPaperCard(
              key: Key('vela_branch_${br.id}'),
              padding: const EdgeInsets.all(12),
              borderRadius: VelaRadius.md,
              highlighted: br.isActive,
              onTap: () => stageController.switchBranch(br.id),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(
                        br.isBookmark
                            ? Icons.bookmark_rounded
                            : Icons.call_split_rounded,
                        size: 14,
                        color: br.isActive ? theme.terracotta : theme.teaGold,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          br.name,
                          style: VelaTypography.ui(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: theme.ink,
                          ),
                        ),
                      ),
                      if (br.isActive)
                        const VelaStatusBadge(
                          label: '当前',
                          tone: VelaBadgeTone.terracotta,
                        )
                      else
                        Text(
                          '第 ${br.headFloor} 层',
                          style: VelaTypography.tabular(
                            fontSize: 11.5,
                            color: theme.inkFaint,
                          ),
                        ),
                      if (br.isBookmark) ...<Widget>[
                        const SizedBox(width: 4),
                        Tooltip(
                          message: '删除书签',
                          child: IconButton(
                            key: Key('vela_bookmark_delete_${br.id}'),
                            onPressed: () async {
                              final confirmed = await showVelaConfirmModal(
                                context: context,
                                title: '删除书签？',
                                message: '将永久删除书签「${br.name}」，不会影响当前世界线正文。',
                                confirmLabel: '确认删除',
                                isDanger: true,
                              );
                              if (confirmed) {
                                await stageController.deleteBookmark(br.id);
                              }
                            },
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 16,
                              color: theme.inkFaint,
                            ),
                            style: IconButton.styleFrom(
                              minimumSize: const Size(28, 28),
                              padding: EdgeInsets.zero,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    br.excerpt,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: VelaTypography.ui(
                      fontSize: 12,
                      color: theme.inkSoft,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (showGallery) ...[
          const SizedBox(height: 16),
          VelaSectionTitle(
            title: '本局插画精选',
            icon: Icons.photo_library_outlined,
            count: illustrations.length,
          ),
          const SizedBox(height: 10),
          if (illustrations.isEmpty)
            const VelaEmptyState(
              icon: Icons.image_outlined,
              title: '本局尚未生成插画',
              description: '在正文悬停点击「配图」即可划词配图。',
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: illustrations.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                childAspectRatio: 1.35,
              ),
              itemBuilder: (context, idx) {
                final item = illustrations[idx];
                return GestureDetector(
                  key: Key('vela_backstage_illus_${item.id}'),
                  onTap: () {
                    onOpenLightbox?.call(
                      illustrations
                          .map((e) => e.toLightboxItem())
                          .toList(growable: false),
                      idx,
                    );
                  },
                  child: ClipRRect(
                    borderRadius: VelaRadius.mdAll,
                    child: Stack(
                      fit: StackFit.expand,
                      children: <Widget>[
                        Image(image: item.image, fit: BoxFit.cover),
                        Positioned(
                          left: 6,
                          right: 6,
                          bottom: 6,
                          child: Row(
                            children: <Widget>[
                              if (item.isStarred)
                                const Icon(
                                  Icons.star_rounded,
                                  size: 14,
                                  color: Color(0xFFDDA958),
                                ),
                              const Spacer(),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xBF141316),
                                  borderRadius: VelaRadius.pillAll,
                                ),
                                child: Text(
                                  item.styleName ?? '候选',
                                  style: VelaTypography.ui(
                                    fontSize: 10,
                                    color: const Color(0xFFEFEAE1),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ],
    );
  }
}

class _ClaimEditModalBody extends StatefulWidget {
  const _ClaimEditModalBody({
    required this.claim,
    required this.onForget,
    required this.onToggleConfirmed,
    required this.onSave,
  });

  final ClaimVm claim;
  final VoidCallback onForget;
  final VoidCallback onToggleConfirmed;
  final ValueChanged<String> onSave;

  @override
  State<_ClaimEditModalBody> createState() => _ClaimEditModalBodyState();
}

class _ClaimEditModalBodyState extends State<_ClaimEditModalBody> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.claim.value);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          controller: _ctrl,
          maxLines: 3,
          decoration: InputDecoration(labelText: widget.claim.predicate),
        ),
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            VelaPillButton(
              label: '遗忘此条',
              variant: VelaButtonVariant.danger,
              size: VelaButtonSize.sm,
              onPressed: widget.onForget,
            ),
            VelaPillButton(
              label: widget.claim.confirmed ? '标为待核实' : '确认有效',
              variant: VelaButtonVariant.secondary,
              size: VelaButtonSize.sm,
              onPressed: widget.onToggleConfirmed,
            ),
            VelaPillButton(
              label: VelaL10n.common.save,
              variant: VelaButtonVariant.primary,
              size: VelaButtonSize.sm,
              onPressed: () => widget.onSave(_ctrl.text.trim()),
            ),
          ],
        ),
      ],
    );
  }
}
Future<void> showStageIdentity(
  BuildContext context,
  LibraryController library,
  StageSessionController controller, {
  Scenario? scenario,
  CharacterVm? actor,
  SessionSummaryVm? session,
}) {
  ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
  final saved = session?.snapshot;
  final profiles = library.playerProfiles;
  final styles = library.styles;
  final epoch = controller.sessionEpoch;
  String? profile =
      saved?.playerProfileId ??
      profiles.where((p) => p.isDefault).firstOrNull?.id ??
      profiles.firstOrNull?.id;
  var style =
      saved?.styleId ??
      (session == null && scenario?.style == null
          ? styles.where((s) => s.isDefault).firstOrNull?.id
          : null) ??
      '';
  var selectedStyle = false;
  var mode = saved?.playerOverrideMode ?? PlayerOverrideMode.scenarioPreset;
  int? opening;
  final openings = scenario?.openings ?? actor?.openings ?? const <String>[];
  return showVelaModal<void>(
    context: context,
    title: scenario?.title ?? actor?.name ?? '身份与叙事风格',
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, refresh) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (openings.isNotEmpty)
            DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: opening,
              decoration: const InputDecoration(labelText: '开场白'),
              hint: const Text('默认开场'),
              items: [
                for (final (i, text) in openings.indexed)
                  DropdownMenuItem(
                    value: i,
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) => refresh(() => opening = v),
            ),
          DropdownButtonFormField<PlayerOverrideMode>(
            isExpanded: true,
            initialValue: mode,
            decoration: const InputDecoration(labelText: '扮演方式'),
            items: const [
              DropdownMenuItem(
                value: PlayerOverrideMode.scenarioPreset,
                child: Text('采用剧本预设'),
              ),
              DropdownMenuItem(
                value: PlayerOverrideMode.mergeIdentity,
                child: Text('保留剧本背景，换用姓名外貌'),
              ),
              DropdownMenuItem(
                value: PlayerOverrideMode.customProfile,
                child: Text('完全使用我的身份'),
              ),
            ],
            onChanged: (v) => refresh(() => mode = v!),
          ),
          if (mode != PlayerOverrideMode.scenarioPreset)
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: profile,
              decoration: const InputDecoration(labelText: '我的身份'),
              hint: const Text('暂无身份'),
              items: [
                if (profile != null && !profiles.any((p) => p.id == profile))
                  DropdownMenuItem(
                    value: profile,
                    child: Text(saved?.playerName ?? '当前身份'),
                  ),
                for (final p in profiles)
                  DropdownMenuItem(
                    value: p.id,
                    child: Text(p.name, maxLines: 1),
                  ),
              ],
              onChanged: (v) => refresh(() => profile = v),
            ),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: style,
            decoration: const InputDecoration(labelText: '叙事风格'),
            items: [
              const DropdownMenuItem(value: '', child: Text('剧本默认')),
              if (style.isNotEmpty && !styles.any((p) => p.id == style))
                DropdownMenuItem(value: style, child: const Text('当前风格')),
              for (final st in styles)
                DropdownMenuItem(
                  value: st.id,
                  child: Text(st.name, maxLines: 1),
                ),
            ],
            onChanged: (v) => refresh(() {
              style = v!;
              selectedStyle = true;
            }),
          ),
          const SizedBox(height: 16),
          VelaPillButton(
            label: session == null ? '登台' : '应用',
            onPressed:
                mode != PlayerOverrideMode.scenarioPreset && profile == null
                ? null
                : () {
                    Navigator.pop(ctx);
                    if (controller.sessionEpoch != epoch) return;
                    final selected = mode == PlayerOverrideMode.scenarioPreset
                        ? null
                        : profile;
                    if (session != null) {
                      final changedIdentity =
                          mode != saved?.playerOverrideMode ||
                          mode != PlayerOverrideMode.scenarioPreset &&
                              selected != saved?.playerProfileId;
                      if (changedIdentity || selectedStyle) {
                        controller.updateIdentity(
                          styleId: selectedStyle ? style : null,
                          mode: changedIdentity ? mode : null,
                          playerProfileId: changedIdentity ? selected : null,
                        );
                      }
                    } else {
                      controller.startNewSession(
                        scenarioId: scenario?.id,
                        characterId: actor?.id,
                        openingIndex: opening,
                        playerProfileId: selected,
                        playerOverrideMode: mode,
                        styleId: style.isEmpty ? null : style,
                      );
                    }
                  },
          ),
        ],
      ),
    ),
  );
}
