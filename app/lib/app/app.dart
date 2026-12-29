import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../design/design.dart';
import '../pages/library/library_page.dart';
import '../pages/settings/dev_diagnostics_sheet.dart';
import '../pages/settings/settings_page.dart';
import '../pages/stage/stage_page.dart';
import '../platform/stage_fullscreen.dart';
import '../state/app_controller.dart';
import '../state/models.dart' show TaskKind;
import '../state/native_velaria_gateway.dart';
import '../state/velaria_backend.dart';
import '../widgets/engines/desktop_micro_webview.dart';
import '../widgets/extension_slot_sheet.dart';
import '../widgets/undo_banner.dart';
import 'l10n.dart';
import 'search_palette.dart';
import 'theme.dart';

/// Velaria 顶层应用入口：
/// - 默认连接真实原生 Rust 引擎（`NativeVelariaGateway` + `libnative_adapter.so`），
///   数据自动落盘到 `VELARIA_DATA_DIR/velaria.db` 或应用数据目录；
/// - 原生启动失败时呈现优雅本地错误恢复卡片（支持重试或以演示模式预览，绝不白屏崩溃）；
/// - 保留显式注入 `gateway`（如 `DemoVelariaGateway`）供纯 UI 测试使用；
/// - 三域采用 `IndexedStack` 持久保活，支持 `Ctrl+K` 全局直达与 `Ctrl+Shift+D` 开发者诊断面板。
class VelaApp extends StatefulWidget {
  const VelaApp({
    super.key,
    this.gateway,
    this.openLatestOnStart = false,
    this.nativeDatabasePath,
    this.nativeLibraryPath,
  });

  final VelariaGateway? gateway;
  final bool openLatestOnStart;
  final String? nativeDatabasePath;
  final String? nativeLibraryPath;

  @override
  State<VelaApp> createState() => _VelaAppState();
}

class _VelaAppState extends State<VelaApp> with WidgetsBindingObserver {
  VelariaGateway? _gateway;
  bool _ownsGateway = false;
  AppShellController? _shell;
  StageSessionController? _stage;
  LibraryController? _library;
  SettingsController? _settings;

  bool _initializing = true;
  Object? _bootError;
  bool? _lastSyncedHideStatusBar;
  VelaDestination? _lastDestination;
  String? _lastActiveSessionId;

  final _navigator = GlobalKey<NavigatorState>();
  final _scaffoldMessenger = GlobalKey<ScaffoldMessengerState>();
  final _desktopRoutes = VelariaDesktopRouteObserver();
  bool _exiting = false;

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    if (_exiting) return AppExitResponse.cancel;
    _exiting = true;
    try {
      final rehearsal = _library?.finishRehearsal;
      final stage = _stage;
      if (_library?.workspaceDirty?.call() == true ||
          _library?.editorDirty == true ||
          rehearsal != null ||
          stage?.activeStage?.session.snapshot?.sandbox == true) {
        final ctx = _navigator.currentState?.overlay?.context;
        if (ctx == null ||
            !await showVelaConfirmModal(
              context: ctx,
              title: '退出 Velaria？',
              message: '退出将结束试演并丢弃未保存的改动。',
              cancelLabel: '继续编辑',
              confirmLabel: '退出',
              isDanger: true,
            )) {
          return AppExitResponse.cancel;
        }
      }
      final native = _gateway;
      if (native is NativeVelariaGateway) await native.markStableFrame();
      stage?.stopAudio();
      if (stage != null && !await stage.stopGenerating()) {
        return AppExitResponse.cancel;
      }
      await rehearsal?.call();
      await stage?.finishRehearsal();
      await _gateway?.stopLanSyncHost();
      return AppExitResponse.exit;
    } catch (error) {
      _shell?.showNotice('退出清理失败，请重试 · $error');
      return AppExitResponse.cancel;
    } finally {
      _exiting = false;
    }
  }

  static const _keepAlive = MethodChannel('app.velaria/keep_alive');
  Timer? _heartbeat;
  bool _recovering = false;

  Future<void> _setHostActive(bool active) async {
    try {
      await _keepAlive.invokeMethod<void>('setActive', active);
    } on PlatformException catch (error) {
      debugPrint('KeepAlive: ${error.code}');
    } on MissingPluginException {
      return;
    }
  }

  void _syncHost() {
    if (!Platform.isAndroid) return;
    final stage = _stage;
    final active =
        stage != null &&
        (stage.isGenerating ||
            stage.audioLoading ||
            stage.karaokeClock.isPlaying ||
            stage.shell.activeTasks.any(
              (t) =>
                  t.kind == TaskKind.chat ||
                  t.kind == TaskKind.media ||
                  t.kind == TaskKind.lanSync,
            ));
    if (active == (_heartbeat != null)) return;
    _heartbeat?.cancel();
    _heartbeat = active
        ? Timer.periodic(
            const Duration(minutes: 1),
            (_) => _setHostActive(true),
          )
        : null;
    unawaited(_setHostActive(active));
  }

  bool get _isMobilePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  void _syncSystemUiMode(bool hideStatusBar, {bool force = false}) {
    if (!_isMobilePlatform) return;
    if (!force && _lastSyncedHideStatusBar == hideStatusBar) return;
    _lastSyncedHideStatusBar = hideStatusBar;
    if (defaultTargetPlatform == TargetPlatform.android) {
      unawaited(_syncAndroidStatusBar(hideStatusBar));
      return;
    }
    if (hideStatusBar) {
      unawaited(
        SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.manual,
          overlays: const <SystemUiOverlay>[SystemUiOverlay.bottom],
        ),
      );
    } else {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
  }

  Future<void> _syncAndroidStatusBar(bool hideStatusBar) async {
    try {
      await StageFullscreen.channel.invokeMethod<bool>(
        'setStatusBarHidden',
        <String, Object>{'hidden': hideStatusBar},
      );
    } on PlatformException {
      // 宿主尚未就绪时静默忽略，待生命周期恢复再同步
    } on MissingPluginException {
      // 测试环境或非 Android 宿主无此原生通道
    }
    if (!hideStatusBar) {
      try {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      } catch (_) {}
    }
  }

  void _onShellChanged() {
    final shell = _shell;
    if (shell == null) return;
    _syncHost();
    _syncSystemUiMode(shell.appearance.hideStatusBar);
    final prev = _lastDestination;
    _lastDestination = shell.destination;
    if (prev != null && prev != shell.destination) {
      _scaffoldMessenger.currentState?.clearSnackBars();
    }
    if (prev != VelaDestination.settings &&
        shell.destination == VelaDestination.settings &&
        _settings?.section == SettingsSection.backupAndStorage) {
      unawaited(_settings!.refreshRemoteMediaCacheStats());
    }
  }

  void _onStageChanged() {
    _syncHost();
    final nextSessionId = _stage?.activeStage?.session.id;
    if (nextSessionId != _lastActiveSessionId) {
      _lastActiveSessionId = nextSessionId;
      if (nextSessionId != null) {
        _scaffoldMessenger.currentState?.clearSnackBars();
      }
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncSystemUiMode(false, force: true);
    if (widget.gateway != null) {
      _attachGateway(widget.gateway!, ownsGateway: false, fromInit: true);
    } else {
      unawaited(_bootNativeGateway(fromInit: true));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _syncSystemUiMode(_shell?.appearance.hideStatusBar ?? false, force: true);
    }
  }

  Future<String> _resolveDatabasePath() async {
    final explicit = widget.nativeDatabasePath?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      return explicit;
    }
    final envDir = Platform.environment['VELARIA_DATA_DIR']?.trim();
    if (envDir != null && envDir.isNotEmpty) {
      return p.join(envDir, 'velaria.db');
    }
    try {
      final supportDir = await getApplicationSupportDirectory();
      return p.join(supportDir.path, 'velaria.db');
    } catch (_) {
      return p.join(Directory.current.path, 'velaria.db');
    }
  }

  Future<void> _bootNativeGateway({bool fromInit = false}) async {
    if (!fromInit && mounted) {
      setState(() {
        _initializing = true;
        _bootError = null;
      });
    }
    try {
      final dbPath = await _resolveDatabasePath();
      final nativeGateway = await NativeVelariaGateway.open(
        databasePath: dbPath,
        libraryPath: widget.nativeLibraryPath,
      );
      if (!mounted) {
        await nativeGateway.dispose();
        return;
      }
      try {
        _recovering = await nativeGateway.armStartupGuard();
      } catch (_) {
        await nativeGateway.dispose();
        rethrow;
      }
      if (!mounted) {
        await nativeGateway.dispose();
        return;
      }
      _attachGateway(nativeGateway, ownsGateway: true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _bootError = error;
      });
    }
  }

  void _attachGateway(
    VelariaGateway gateway, {
    required bool ownsGateway,
    bool fromInit = false,
  }) {
    _disposeControllers();
    _gateway = gateway;
    _ownsGateway = ownsGateway;

    final shell = AppShellController(gateway: gateway);
    late final LibraryController library;
    late final StageSessionController stage;
    late final SettingsController settings;

    stage = StageSessionController(
      gateway: gateway,
      shell: shell,
      onMediaChanged: () => unawaited(library.refreshMedia()),
    );
    library = LibraryController(
      gateway: gateway,
      shell: shell,
      onDataChanged: () => unawaited(stage.refreshActiveStageIfOpen()),
      onMediaDeleted: () => unawaited(settings.refreshStorageStats()),
    );
    settings = SettingsController(
      stageController: stage,
      gateway: gateway,
      shell: shell,
      onDataMerged: () async {
        await Future.wait([
          library.loadAll(),
          stage.loadSessions().then((_) => stage.refreshActiveStageIfOpen()),
        ]);
      },
      onResourceChanged: library.refreshResource,
      onDataRestored: () {
        unawaited(library.loadAll());
        unawaited(stage.loadSessions(openLatest: stage.activeStage != null));
      },
      onMediaSettingsChanged: stage.syncMediaSettings,
      onImageProfilesChanged: stage.syncImageProfiles,
      onProvidersChanged: stage.syncProviders,
      onProviderDeleted: stage.refreshActiveStageIfOpen,
      onStorageCleaned: () => unawaited(library.refreshMedia()),
    );

    _shell = shell;
    _lastDestination = shell.destination;
    shell.addListener(_onShellChanged);
    _syncSystemUiMode(shell.appearance.hideStatusBar);
    _stage = stage;
    _lastActiveSessionId = stage.activeStage?.session.id;
    stage.addListener(_onStageChanged);
    _library = library;
    _settings = settings;
    _initializing = false;
    _bootError = null;

    if (!fromInit && mounted) {
      setState(() {});
    }
    unawaited(_bootstrapData());
  }

  Future<void> _bootstrapData() async {
    final shell = _shell;
    final library = _library;
    final settings = _settings;
    final stage = _stage;
    if (shell == null || library == null || settings == null || stage == null) {
      return;
    }
    await Future.wait<void>(<Future<void>>[
      shell.load(),
      library.loadAll(),
      settings.loadAll(),
      stage.loadSessions(openLatest: widget.openLatestOnStart),
    ]);
    if (!mounted || _shell != shell) return;
    final native = _gateway;
    if (native is NativeVelariaGateway && _ownsGateway) {
      if (_recovering) shell.showNotice('检测到上次异常退出，已临时开启安全模式');
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && native == _gateway) await native.markStableFrame();
    }
  }

  void _disposeControllers() {
    _shell?.removeListener(_onShellChanged);
    _stage?.removeListener(_onStageChanged);
    if (_heartbeat != null) {
      _heartbeat?.cancel();
      _heartbeat = null;
      unawaited(_setHostActive(false));
    }
    _stage?.dispose();
    _library?.dispose();
    _settings?.dispose();
    _shell?.dispose();
    _stage = null;
    _library = null;
    _settings = null;
    _shell = null;
    _lastDestination = null;
    _lastActiveSessionId = null;
    if (_ownsGateway && _gateway != null) {
      unawaited(_gateway!.dispose());
    }
    _gateway = null;
    _ownsGateway = false;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposeControllers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shell = _shell;
    if (shell == null) {
      return MaterialApp(
        title: VelaL10n.brandName,
        debugShowCheckedModeBanner: false,
        theme: buildVelaThemeData(VelaTheme.stageLight),
        localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const <Locale>[Locale('zh', 'CN')],
        home: _initializing
            ? const _NativeBootSplash()
            : _NativeBootErrorRecovery(
                error: _bootError,
                onRetry: () => unawaited(_bootNativeGateway()),
                onEnterDemo: () =>
                    _attachGateway(DemoVelariaGateway(), ownsGateway: true),
              ),
      );
    }

    return ListenableBuilder(
      listenable: shell,
      builder: (context, _) {
        final app = shell.appearance;
        return VelaMotionScope(
          reduceMotion: app.reduceMotion,
          child: MaterialApp(
            navigatorKey: _navigator,
            scaffoldMessengerKey: _scaffoldMessenger,
            navigatorObservers: [_desktopRoutes],
            title: VelaL10n.brandName,
            debugShowCheckedModeBanner: false,
            theme: buildVelaThemeData(app.stageTheme),
            localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: const <Locale>[Locale('zh', 'CN')],
            home: _VelaRootShell(
              shell: shell,
              stage: _stage!,
              library: _library!,
              settings: _settings!,
            ),
          ),
        );
      },
    );
  }
}

class _NativeBootSplash extends StatelessWidget {
  const _NativeBootSplash();

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Scaffold(
      backgroundColor: theme.canvas,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const VelaEmblem(size: 40),
            const SizedBox(height: 16),
            Text(
              VelaL10n.brandName,
              style: VelaTypography.editorialTitle(
                fontSize: 20,
                color: theme.ink,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: theme.teaGold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NativeBootErrorRecovery extends StatelessWidget {
  const _NativeBootErrorRecovery({
    required this.error,
    required this.onRetry,
    required this.onEnterDemo,
  });

  final Object? error;
  final VoidCallback onRetry;
  final VoidCallback onEnterDemo;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Scaffold(
      backgroundColor: theme.canvas,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: VelaPaperCard(
              key: const Key('vela_native_error_card'),
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(
                        Icons.error_outline_rounded,
                        size: 22,
                        color: theme.terracotta,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '本地原生引擎未能就绪',
                          style: VelaTypography.editorialTitle(
                            fontSize: 17,
                            color: theme.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '未能加载本地引擎库或打开数据文件。你可以检查环境后重试，或先进入演示模式浏览界面。',
                    style: VelaTypography.ui(
                      fontSize: 13,
                      height: 1.55,
                      color: theme.inkSoft,
                    ),
                  ),
                  if (error != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: theme.surfaceAlt,
                        borderRadius: VelaRadius.smAll,
                        border: Border.all(color: theme.border),
                      ),
                      child: SelectableText(
                        '$error',
                        style: VelaTypography.mono(
                          fontSize: 11.5,
                          color: theme.inkSoft,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 10,
                    runSpacing: 8,
                    children: <Widget>[
                      VelaPillButton(
                        key: const Key('vela_boot_demo_btn'),
                        label: '以演示模式预览',
                        variant: VelaButtonVariant.secondary,
                        onPressed: onEnterDemo,
                      ),
                      VelaPillButton(
                        key: const Key('vela_boot_retry_btn'),
                        label: '重试连接',
                        icon: Icons.refresh_rounded,
                        variant: VelaButtonVariant.primary,
                        onPressed: onRetry,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OpenSearchPaletteIntent extends Intent {
  const _OpenSearchPaletteIntent();
}

class _OpenDevDiagnosticsIntent extends Intent {
  const _OpenDevDiagnosticsIntent();
}

class _VelaRootShell extends StatelessWidget {
  const _VelaRootShell({
    required this.shell,
    required this.stage,
    required this.library,
    required this.settings,
  });

  final AppShellController shell;
  final StageSessionController stage;
  final LibraryController library;
  final SettingsController settings;

  void _openSearchPalette(BuildContext context) {
    if (isVelaImeComposing()) return;
    showVelaSearchPalette(
      context: context,
      shellController: shell,
      stageController: stage,
      libraryController: library,
      settingsController: settings,
    );
  }

  void _openDevDiagnostics(BuildContext context) {
    if (isVelaImeComposing()) return;
    showDevDiagnosticsSheet(context, settingsController: settings);
  }

  void _openSidebarExtensions(BuildContext context) {
    final enabled = settings.enabledSidebarExtensions;
    if (enabled.isEmpty && !settings.hasFrozenSidebarExtensions) return;
    showExtensionSlotSheet(
      context: context,
      settingsController: settings,
      extensions: enabled,
      title: '独立扩展页',
    );
  }

  List<Widget> _buildMobileAppBarActions(
    BuildContext context, {
    required bool isActiveDest,
    required bool includeGlobalSearch,
  }) {
    if (!isActiveDest) return const <Widget>[];
    final theme = VelaTheme.of(context);
    final hasSidebarExtensions = settings.enabledSidebarExtensions.isNotEmpty;
    final hasFrozenSidebar = settings.hasFrozenSidebarExtensions;
    return <Widget>[
      if (hasSidebarExtensions || hasFrozenSidebar)
        IconButton(
          key: const Key('vela_rail_extensions_btn'),
          tooltip: hasFrozenSidebar
              ? '安全模式已暂停扩展，点击前往设置'
              : '独立扩展页',
          onPressed: () => _openSidebarExtensions(context),
          icon: Icon(
            hasFrozenSidebar
                ? Icons.lock_outline_rounded
                : Icons.extension_outlined,
            size: 20,
            color: hasFrozenSidebar ? theme.inkFaint : theme.teaGold,
          ),
          style: IconButton.styleFrom(
            minimumSize: const Size(40, 40),
            padding: EdgeInsets.zero,
          ),
        ),
      if (includeGlobalSearch)
        IconButton(
          key: const Key('vela_rail_search_btn'),
          tooltip: VelaL10n.nav.quickSearch,
          onPressed: () => _openSearchPalette(context),
          icon: Icon(Icons.search_rounded, size: 21, color: theme.inkSoft),
          style: IconButton.styleFrom(
            minimumSize: const Size(40, 40),
            padding: EdgeInsets.zero,
          ),
        ),
    ];
  }

  List<VelaIslandActivity> _collectIslandActivities(
    List<VelaRailTaskItem> tasks,
  ) {
    final list = <VelaIslandActivity>[];
    final toolStatus = stage.streamingToolStatus?.trim();
    final currentChat = shell.activeTasks
        .where(
          (t) =>
              t.kind == TaskKind.chat &&
              t.sessionId == stage.activeStage?.session.id,
        )
        .firstOrNull;
    for (final task in tasks) {
      if (!task.isActive) continue;
      final current =
          task.id == currentChat?.taskId || task.id == 'task_stage_gen';
      final kind = classifyVelaIslandKind(task);
      list.add(
        VelaIslandActivity(
          id: task.id,
          kind: kind,
          title: current && toolStatus != null && toolStatus.isNotEmpty
              ? toolStatus
              : compactIslandTitleFor(task, kind),
          detail: task.detail,
          progress: task.progress,
          isActive: task.isActive,
          onCancel: task.onCancel,
        ),
      );
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final activeUndo = shell.activeUndo;
    final toast = shell.statusToast;

    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[settings, stage]),
      builder: (context, _) {
        final immersive =
            shell.destination == VelaDestination.stage && stage.immersiveActive;
        final showMemory = settings.policy.enableSilentHistorian;
        final tasks = shell.tasks
            .where((task) => showMemory || task.kind != VelaIslandKind.memory)
            .toList();
        final hasSidebarExtensions =
            settings.enabledSidebarExtensions.isNotEmpty;
        final hasFrozenSidebar = settings.hasFrozenSidebarExtensions;
        final hideNarrowBottomBar =
            shell.destination == VelaDestination.stage &&
            stage.activeStage != null;

        // IndexedStack 保留 3 域完整状态（舞台输入草稿、滚动位置、资源库筛选、设置表单绝不丢失）
        final body = IndexedStack(
          index: shell.destination.index,
          children: <Widget>[
            TickerMode(
              enabled: shell.destination == VelaDestination.stage,
              child: StagePage(
                shellController: shell,
                stageController: stage,
                libraryController: library,
                settingsController: settings,
                mobileLandingActions: _buildMobileAppBarActions(
                  context,
                  isActiveDest: shell.destination == VelaDestination.stage,
                  includeGlobalSearch: true,
                ),
              ),
            ),
            TickerMode(
              enabled: shell.destination == VelaDestination.library,
              child: LibraryPage(
                libraryController: library,
                stageController: stage,
                settingsController: settings,
                mobileLeadingActions: _buildMobileAppBarActions(
                  context,
                  isActiveDest: shell.destination == VelaDestination.library,
                  includeGlobalSearch: false,
                ),
                onJumpToStorageCleanup: () {
                  settings.setSection(SettingsSection.backupAndStorage);
                  shell.selectDestination(VelaDestination.settings);
                  unawaited(
                    settings.refreshStorageStats(includeRemoteMediaCache: true),
                  );
                },
              ),
            ),
            TickerMode(
              enabled: shell.destination == VelaDestination.settings,
              child: SettingsPage(
                onOpenTrash: () async {
                  if (!await library.confirmLeaveEditor()) return;
                  library.setSection(LibrarySection.trash);
                  shell.selectDestination(VelaDestination.library);
                },
                shellController: shell,
                settingsController: settings,
                mobileDirectoryActions: _buildMobileAppBarActions(
                  context,
                  isActiveDest: shell.destination == VelaDestination.settings,
                  includeGlobalSearch: true,
                ),
              ),
            ),
          ],
        );

        final extensionTrigger = (hasSidebarExtensions || hasFrozenSidebar)
            ? Tooltip(
                message: hasFrozenSidebar
                    ? '安全模式已暂停扩展，点击前往设置'
                    : '独立扩展页',
                child: InkWell(
                  key: const Key('vela_rail_extensions_btn'),
                  borderRadius: VelaRadius.mdAll,
                  onTap: () => _openSidebarExtensions(context),
                  child: SizedBox(
                    height: 36,
                    width: 40,
                    child: Icon(
                      hasFrozenSidebar
                          ? Icons.lock_outline_rounded
                          : Icons.extension_outlined,
                      size: 18,
                      color: hasFrozenSidebar ? theme.inkFaint : theme.teaGold,
                    ),
                  ),
                ),
              )
            : null;
        final searchTrigger = Tooltip(
          message: VelaL10n.nav.quickSearch,
          child: InkWell(
            key: const Key('vela_rail_search_btn'),
            borderRadius: VelaRadius.mdAll,
            onTap: () => _openSearchPalette(context),
            child: SizedBox(
              height: 36,
              width: 40,
              child: Icon(Icons.search_rounded, size: 18, color: theme.inkSoft),
            ),
          ),
        );

        final activeTheme = shell.destination == VelaDestination.settings
            ? theme.toWorkshop()
            : theme;
        final isDarkSurface =
            immersive || activeTheme.brightness == Brightness.dark;
        final overlayStyle = SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDarkSurface
              ? Brightness.light
              : Brightness.dark,
          statusBarBrightness: isDarkSurface
              ? Brightness.dark
              : Brightness.light,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarDividerColor: Colors.transparent,
          systemNavigationBarIconBrightness: isDarkSurface
              ? Brightness.light
              : Brightness.dark,
          systemStatusBarContrastEnforced: false,
          systemNavigationBarContrastEnforced: false,
        );

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlayStyle,
          child: Shortcuts(
            shortcuts: const <ShortcutActivator, Intent>{
              SingleActivator(LogicalKeyboardKey.keyK, control: true):
                  _OpenSearchPaletteIntent(),
              SingleActivator(LogicalKeyboardKey.keyK, meta: true):
                  _OpenSearchPaletteIntent(),
              SingleActivator(
                LogicalKeyboardKey.keyD,
                control: true,
                shift: true,
              ): _OpenDevDiagnosticsIntent(),
              SingleActivator(LogicalKeyboardKey.keyD, meta: true, shift: true):
                  _OpenDevDiagnosticsIntent(),
            },
            child: Actions(
              actions: <Type, Action<Intent>>{
                _OpenSearchPaletteIntent:
                    CallbackAction<_OpenSearchPaletteIntent>(
                      onInvoke: (_) {
                        _openSearchPalette(context);
                        return null;
                      },
                    ),
                _OpenDevDiagnosticsIntent:
                    CallbackAction<_OpenDevDiagnosticsIntent>(
                      onInvoke: (_) {
                        _openDevDiagnostics(context);
                        return null;
                      },
                    ),
              },
              child: Focus(
                autofocus: true,
                child: VelaRailShell(
                  destination: shell.destination,
                  onDestinationSelected: (dest) {
                    if (dest == VelaDestination.settings &&
                        shell.destination == VelaDestination.settings) {
                      unawaited(() async {
                        if (await settings.confirmLeaveInlineEditor()) {
                          settings.exitMobileDetail();
                        }
                      }());
                    } else {
                      shell.selectDestination(dest);
                    }
                  },
                  tasks: tasks,
                  hideNarrowBottomBar: hideNarrowBottomBar,
                  immersiveActive: immersive,
                  footerExtra: extensionTrigger == null
                      ? searchTrigger
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            extensionTrigger,
                            const SizedBox(height: 4),
                            searchTrigger,
                          ],
                        ),
                  child: Builder(
                    builder: (shellCtx) {
                      final isNarrow = VelaRailShell.isNarrowOf(shellCtx);
                      final islandActivities =
                          !immersive &&
                              (isNarrow || shell.activeTasks.isNotEmpty)
                          ? _collectIslandActivities(tasks)
                          : const <VelaIslandActivity>[];
                      final islandFlash =
                          isNarrow &&
                              (showMemory ||
                                  shell.islandFlash?.kind !=
                                      VelaIslandKind.memory)
                          ? shell.islandFlash
                          : null;
                      final islandVisible =
                          islandActivities.isNotEmpty || islandFlash != null;
                      // 窄屏处于活跃舞台隐藏底栏时，反馈浮层置顶避让贴底输入舱与软键盘；
                      // 若灵动岛同时可见，下移至 108 避开顶部胶囊区域
                      final placeNoticeAtTop = hideNarrowBottomBar && isNarrow;
                      final topNoticeOffset = islandVisible ? 108.0 : 64.0;
                      return Stack(
                        fit: StackFit.expand,
                        children: <Widget>[
                          body,
                          if (!immersive && activeUndo != null)
                            Positioned(
                              left: 16,
                              right: 16,
                              top: placeNoticeAtTop ? topNoticeOffset : null,
                              bottom: placeNoticeAtTop ? null : 20,
                              child: UndoBanner(
                                message: activeUndo.message,
                                onUndo: shell.triggerUndo,
                                onDismiss: shell.dismissUndo,
                              ),
                            )
                          else if (!immersive && toast != null)
                            Positioned(
                              left: 16,
                              right: 16,
                              top: placeNoticeAtTop ? topNoticeOffset : null,
                              bottom: placeNoticeAtTop ? null : 20,
                              child: IgnorePointer(
                                child: Center(
                                  child: VelaFrostedBar(
                                    key: const Key('vela_status_toast'),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 8,
                                    ),
                                    borderRadius: VelaRadius.pill,
                                    borderColor: theme.teaGoldBorder,
                                    child: Text(
                                      toast,
                                      style: VelaTypography.ui(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w500,
                                        color: theme.ink,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          if (!immersive && (isNarrow || shell.activeTasks.isNotEmpty))
                            VelaDynamicIsland(
                              activities: islandActivities,
                              onShowScrim: isVelariaDesktopWebViewPlatform
                                  ? VelariaDesktopWebViewCoordinator
                                        .instance
                                        .suppress
                                  : null,
                              recentRecords: shell.recentIslandRecords
                                  .where(
                                    (record) =>
                                        showMemory ||
                                        record.kind != VelaIslandKind.memory,
                                  )
                                  .toList(),
                              flashNotice: islandFlash,
                              canStopGenerating: stage.isGenerating,
                              onStopGenerating: stage.stopGenerating,
                              onOpenLogs: () => showDevDiagnosticsSheet(
                                shellCtx,
                                settingsController: settings,
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
