import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import 'media_atelier_widgets.dart';

class LanSyncPanel extends StatefulWidget {
  const LanSyncPanel({super.key, required this.controller});
  final SettingsController controller;

  @override
  State<LanSyncPanel> createState() => _LanSyncPanelState();
}

class _LanSyncPanelState extends State<LanSyncPanel>
    with AutomaticKeepAliveClientMixin {
  final _address = TextEditingController();
  final _code = TextEditingController();
  LanSyncDirection _direction = LanSyncDirection.bidirectional;
  List<LanSyncPeer>? _peers;
  bool _scanning = false;
  bool _changing = false;
  bool _showAll = false;
  String? _error;

  SettingsController get controller => widget.controller;
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    controller.getLanSyncStatus();
  }

  @override
  void dispose() {
    _address.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _toggle(bool active) async {
    if (_changing) return;
    setState(() {
      _changing = true;
      _error = null;
    });
    try {
      if (active) {
        await controller.startLanSyncHost();
      } else {
        await controller.stopLanSyncHost();
      }
    } catch (error) {
      _error = error.toString();
    } finally {
      if (mounted) setState(() => _changing = false);
    }
  }

  Future<void> _scan() async {
    if (_scanning) return;
    setState(() {
      _scanning = true;
      _error = null;
      _peers = null;
    });
    try {
      final peers = await controller.discoverLanSyncPeers();
      if (!mounted) return;
      final local = controller.lanHost.value;
      _peers = peers
          .where(
            (p) =>
                local == null ||
                local.port != p.port ||
                !local.addresses.contains(p.address),
          )
          .toList();
    } catch (error) {
      _error = error.toString();
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _run() async {
    final address = _address.text.trim();
    final code = _code.text;
    if (!RegExp(r'^\S+:\d{1,5}$').hasMatch(address)) {
      setState(() => _error = '请填写地址和端口');
      return;
    }
    if (code.length != 6) {
      setState(() => _error = '请输入 6 位配对码');
      return;
    }
    setState(() => _error = null);
    try {
      await controller.runLanSync(address, code, _direction);
      if (mounted && _code.text == code) _code.clear();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Widget _receiver(
    BuildContext context,
    LanSyncHostStatus? host,
    Widget? child,
  ) {
    final active = host?.active ?? false;
    final theme = VelaTheme.of(context);
    final remaining =
        ((host?.expiresAt ?? 0) - DateTime.now().millisecondsSinceEpoch) / 1000;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile.adaptive(
          key: const Key('vela_lan_toggle'),
          contentPadding: EdgeInsets.zero,
          title: Text(active ? '停止接收' : '开启本机接收'),
          value: active,
          onChanged: _changing ? null : _toggle,
        ),
        if (host != null && active) ...[
          if (host.pairingCode == null)
            const Text('正在同步…')
          else if (remaining <= 0)
            const Text('配对码已过期')
          else ...[
            Wrap(
              spacing: 14,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  host.pairingCode!,
                  style: VelaTypography.mono(fontSize: 26, color: theme.ink),
                ),
                Text('${remaining.ceil()} 秒 · 剩余 ${host.attemptsRemaining} 次'),
              ],
            ),
            if (host.addresses.isEmpty) Text('未检测到局域网地址，端口 ${host.port}'),
            if (host.addresses.length > 1)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => _showAll = !_showAll),
                  child: Text(
                    _showAll ? '收起其他地址' : '其他地址（${host.addresses.length - 1}）',
                  ),
                ),
              ),
            for (final ip in _showAll ? host.addresses : host.addresses.take(1))
              Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      '$ip:${host.port}',
                      style: VelaTypography.mono(
                        fontSize: 14,
                        color: theme.ink,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '复制地址',
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    onPressed: () async {
                      try {
                        await Clipboard.setData(
                          ClipboardData(text: '$ip:${host.port}'),
                        );
                        if (mounted) controller.shell.showNotice('地址已复制');
                      } catch (error) {
                        if (mounted) controller.shell.showNotice('复制失败，$error');
                      }
                    },
                  ),
                ],
              ),
          ],
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = VelaTheme.of(context);
    final summary = controller.lastSync;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '局域网直连端到端加密传输；API 密钥与安全模式不同步，同步的脚本与扩展默认停用。',
          style: VelaTypography.ui(fontSize: 12, color: theme.inkSoft),
        ),
        ValueListenableBuilder(
          valueListenable: controller.lanHost,
          builder: _receiver,
        ),
        const VelaHairlineDivider(),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: VelaPillButton(
            key: const Key('vela_lan_scan'),
            label: _scanning ? '扫描中…' : '扫描局域网设备',
            icon: Icons.wifi_find_rounded,
            variant: VelaButtonVariant.secondary,
            size: VelaButtonSize.sm,
            onPressed: _scanning || controller.syncing ? null : _scan,
          ),
        ),
        if (_peers?.isEmpty ?? false) const Text('未发现设备，请手动填写地址'),
        for (final peer in _peers ?? const <LanSyncPeer>[])
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(peer.deviceName),
            subtitle: Text('${peer.address}:${peer.port}'),
            onTap: controller.syncing
                ? null
                : () {
                    _address.text = '${peer.address}:${peer.port}';
                    setState(() => _error = null);
                  },
          ),
        const SizedBox(height: 12),
        AtelierResponsiveRow(
          breakpoint: 460,
          spacing: 12,
          runSpacing: 12,
          children: [
            AtelierTextField(
              fieldKey: const Key('vela_lan_address'),
              label: '对方地址',
              controller: _address,
              monospace: true,
              hintText: '192.168.1.8:45678',
            ),
            AtelierTextField(
              fieldKey: const Key('vela_lan_code'),
              label: '配对码',
              controller: _code,
              monospace: true,
              hintText: '6 位数字',
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        AtelierCardTraySelector<LanSyncDirection>(
          label: '同步方向',
          value: _direction,
          onChanged: (d) => setState(() => _direction = d),
          options: const [
            AtelierCardChoice(
              value: LanSyncDirection.bidirectional,
              title: '双向',
            ),
            AtelierCardChoice(value: LanSyncDirection.pull, title: '仅拉取'),
            AtelierCardChoice(value: LanSyncDirection.push, title: '仅推送'),
          ],
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: VelaPillButton(
            key: const Key('vela_lan_run'),
            label: controller.syncing ? '同步中…' : '开始同步',
            size: VelaButtonSize.sm,
            variant: VelaButtonVariant.primary,
            onPressed: controller.syncing ? null : _run,
          ),
        ),
        if (_error != null)
          Text(_error!, style: TextStyle(color: theme.danger)),
        if (summary != null && _error == null) ...[
          const SizedBox(height: 10),
          Text(
            '${summary.peerName} · 拉取 ${summary.pulledSessions} 局，推送 ${summary.pushedSessions} 局',
          ),
          Text(
            '新增资产 ${summary.transferredAssets} 个（${StorageStatsVm.formatBytes(summary.transferredBytes)}），更新资源 ${summary.updatedResources} 项',
          ),
          if (summary.conflictBranches.isNotEmpty)
            SelectableText('已保留冲突分支 ${summary.conflictBranches.join('、')}'),
        ],
      ],
    );
  }
}
