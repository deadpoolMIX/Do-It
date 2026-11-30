import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'backup.dart';
import 'lan_sync.dart';
import 'platform.dart';
import 'store.dart';
import 'theme.dart';

enum BackupAction { merge, replace, folder, export }

class SettingsPanel extends StatefulWidget {
  const SettingsPanel({
    super.key,
    required this.store,
    required this.backups,
    required this.pickAudio,
    required this.setOption,
    required this.onAccentChanged,
    required this.onModeChanged,
    required this.onBackup,
  });
  final TodoStore store;
  final Backups backups;
  final Future<ObjectMap?> Function() pickAudio;
  final void Function(String, bool) setOption;
  final ValueChanged<TodoAccent> onAccentChanged;
  final ValueChanged<ThemeMode> onModeChanged;
  final Future<void> Function(BackupAction) onBackup;

  @override
  State<SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends State<SettingsPanel> {
  TodoStore get store => widget.store;
  late double volume = bellVolume(store);
  bool backupBusy = false;

  Future<void> _backup(BackupAction action) async {
    setState(() => backupBusy = true);
    try {
      await widget.onBackup(action);
    } finally {
      if (mounted) setState(() => backupBusy = false);
    }
  }

  void _audioError() {
    if (mounted)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法读取此音频。可以试试 WAV 或 MP3。')));
  }

  Future<bool> _preview({ObjectMap? audio}) async {
    try {
      await playBell(store, audio: audio);
      return true;
    } on PlatformException {
      _audioError();
      return false;
    }
  }

  List<ObjectMap> _customBells() {
    final current = store.setting<ObjectMap>('bellAudio');
    return {
      for (final audio in store.setting<List<dynamic>>('bellLibrary') ?? [])
        audio['path'] as String: audio as ObjectMap,
      if (current?['path'] case final String path) path: current!,
    }.values.toList();
  }

  Future<void> _chooseBell() async {
    final current = store.setting<ObjectMap>('bellAudio') ?? bellPresets.first;
    final custom = _customBells();
    final choice = await showDialog<ObjectMap>(
      context: context,
      builder: (context) => CompactDialog(
        title: '选择提示音',
        content: Column(
          children: [
            for (final audio in [...bellPresets, ...custom])
              ListTile(
                dense: true,
                selected:
                    audio['path'] == current['path'] &&
                    audio['preset'] == current['preset'],
                leading: Icon(
                  audio['path'] == current['path'] &&
                          audio['preset'] == current['preset']
                      ? Icons.check_rounded
                      : Icons.music_note_outlined,
                ),
                title: Text(
                  audio['name'],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(context, audio),
                trailing: IconButton(
                  onPressed: () => _preview(audio: audio),
                  tooltip: '试听${audio['name']}',
                  icon: const Icon(Icons.play_arrow_rounded),
                ),
              ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.pop(context, const {'import': true}),
            icon: const Icon(Icons.add),
            label: const Text('导入音频'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    try {
      final imported = choice['import'] == true;
      final audio = imported ? await widget.pickAudio() : choice;
      if (audio == null || !await _preview(audio: audio)) return;
      final library = [...custom, if (imported) audio];
      if (library.isNotEmpty) store.saveSetting('bellLibrary', library);
      store.saveSetting('bellAudio', audio == bellPresets.first ? null : audio);
    } on PlatformException {
      _audioError();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 16),
        children: [
          Text('外观', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            children: [
              for (final (mode, label, icon) in [
                (ThemeMode.light, '亮色', Icons.light_mode_outlined),
                (ThemeMode.dark, '暗色', Icons.dark_mode_outlined),
                (ThemeMode.system, '跟随系统', Icons.contrast_rounded),
              ])
                ChoiceChip(
                  label: Text(label),
                  avatar: Icon(icon, size: 16),
                  showCheckmark: false,
                  selected: mode == todoThemeMode(store.setting('themeMode')),
                  onSelected: (selected) {
                    if (selected) widget.onModeChanged(mode);
                  },
                ),
            ],
          ),
          const SizedBox(height: 7),
          Text('主题颜色', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 2,
            children: [
              for (final accent in TodoAccent.values)
                ChoiceChip(
                  label: Text(accent.label),
                  avatar: Icon(Icons.circle, size: 13, color: accent.swatch),
                  avatarBoxConstraints: const BoxConstraints.tightFor(
                    width: 16,
                    height: 16,
                  ),
                  showCheckmark: false,
                  selected:
                      accent ==
                      TodoAccent.fromName(store.setting('themeAccent')),
                  onSelected: (selected) {
                    if (selected) widget.onAccentChanged(accent);
                  },
                ),
            ],
          ),
          const Divider(),
          Text('数据备份', style: Theme.of(context).textTheme.titleMedium),
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.folder_outlined),
            title: const Text('备份文件夹'),
            subtitle: Text(widget.backups.folder?['label'] ?? '选择文件夹后可导出'),
            onTap: backupBusy ? null : () => _backup(BackupAction.folder),
            trailing: const Icon(Icons.chevron_right_rounded),
          ),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('每 7 天自动导出'),
            subtitle: widget.backups.folder == null
                ? const Text('选择文件夹后生效')
                : null,
            value: widget.backups.automatic,
            onChanged: (value) => unawaited(widget.backups.setAutomatic(value)),
          ),
          if (store.setting<String>('backupError') case final error?)
            Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          Wrap(
            spacing: 6,
            children: [
              for (final (action, icon, label) in [
                (BackupAction.merge, Icons.file_upload_outlined, '合并导入'),
                (BackupAction.replace, Icons.find_replace_rounded, '覆盖导入'),
                (BackupAction.export, Icons.file_download_outlined, '导出 JSON'),
              ])
                OutlinedButton.icon(
                  onPressed:
                      backupBusy ||
                          (action == BackupAction.export &&
                              widget.backups.folder == null)
                      ? null
                      : () => _backup(action),
                  icon: Icon(icon),
                  label: Text(label),
                ),
            ],
          ),
          const Divider(),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('完成与删除提示音'),
            value: store.setting<bool>('bell') ?? true,
            onChanged: (value) => widget.setOption('bell', value),
          ),
          Row(
            children: [
              const Text('提示音音量'),
              Expanded(
                child: Slider(
                  value: volume,
                  divisions: 100,
                  label: '${(volume * 100).round()}%',
                  onChanged: (value) => setState(() => volume = value),
                  onChangeEnd: (value) =>
                      store.saveSetting('bellVolume', value),
                ),
              ),
              Text('${(volume * 100).round()}%'),
            ],
          ),
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('提示音'),
            subtitle: Text(
              store.setting<ObjectMap>('bellAudio')?['name'] ?? '内置出餐铃',
            ),
            onTap: _chooseBell,
            trailing: const Icon(Icons.chevron_right_rounded),
          ),
          if (Platform.isWindows) ...[
            const Divider(),
            Text('Windows 窗口', style: Theme.of(context).textTheme.titleMedium),
            for (final (key, title, defaultValue) in [
              ('mainSnap', '主窗吸附到屏幕顶部', true),
              ('mainAuto', '主窗贴顶时自动收起', false),
              ('floatSnap', '浮窗吸附到屏幕顶部', true),
              ('floatAuto', '浮窗贴顶时自动收起', false),
              ('minimizeToTray', '关闭主窗时收进托盘', true),
            ])
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(title),
                value: store.setting<bool>(key) ?? defaultValue,
                onChanged: (value) => widget.setOption(key, value),
              ),
          ],
        ],
      ),
    );
  }
}

class SyncPanel extends StatelessWidget {
  const SyncPanel({super.key, required this.sync});
  final LanSync sync;

  Future<void> _manual(BuildContext context, {bool reconnect = false}) async {
    final credentials = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _PairFields(reconnect ? sync.address : null),
    );
    if (credentials == null) return;
    if (reconnect) {
      await sync.reconnect(credentials.$1);
    } else {
      await sync.pairManual(credentials.$1, credentials.$2);
    }
  }

  Future<void> _scan(BuildContext context) async {
    final qr = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const _ScanPage()));
    if (qr != null) await sync.pairQr(qr);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: sync,
    builder: (context, _) {
      final theme = Theme.of(context);
      final qr = sync.pairingQr;
      final lastSync = sync.lastSuccess;
      final time = lastSync == null
          ? null
          : TimeOfDay.fromDateTime(lastSync).format(context);
      return ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        shrinkWrap: true,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              sync.connected ? Icons.link_rounded : Icons.link_off_rounded,
            ),
            title: Text(
              sync.connecting
                  ? '正在连接'
                  : sync.busy
                  ? '正在同步'
                  : sync.connected
                  ? '已连接'
                  : sync.paired
                  ? '已配对 · 未连接'
                  : '尚未配对',
            ),
            subtitle: Text(
              lastSync == null
                  ? '尚无同步记录'
                  : '上次同步  ${MaterialLocalizations.of(context).formatShortDate(lastSync)} $time',
            ),
          ),
          if (sync.error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                sync.error!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          if (Platform.isWindows && !sync.paired) ...[
            if (qr == null)
              FilledButton.icon(
                onPressed: sync.openPairing,
                icon: const Icon(Icons.qr_code_rounded),
                label: const Text('开启配对'),
              )
            else ...[
              const Text('在手机 Do It 中扫码，或手输以下地址和配对码。配对码 5 分钟内有效。'),
              const SizedBox(height: 12),
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: QrImageView(
                    data: qr,
                    size: 196,
                    backgroundColor: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SelectableText(sync.address!),
              SelectableText(
                sync.pairingCode!,
                style: theme.textTheme.titleMedium,
              ),
              TextButton(
                onPressed: sync.openPairing,
                child: const Text('换一个配对码'),
              ),
            ],
          ],
          if (Platform.isAndroid && !sync.paired)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: sync.connecting ? null : () => _scan(context),
                  icon: const Icon(Icons.qr_code_scanner_rounded),
                  label: const Text('扫描电脑二维码'),
                ),
                OutlinedButton(
                  onPressed: sync.connecting ? null : () => _manual(context),
                  child: const Text('手动输入'),
                ),
              ],
            ),
          if (sync.paired) ...[
            if (Platform.isWindows && sync.address != null)
              SelectableText('电脑地址  ${sync.address}'),
            if (Platform.isWindows && !sync.connected)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text('打开手机上的 Do It，等待重新连接。'),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (sync.connected)
                  FilledButton.icon(
                    onPressed: sync.busy ? null : sync.refresh,
                    icon: const Icon(Icons.sync_rounded),
                    label: const Text('立即刷新'),
                  ),
                if (Platform.isAndroid && !sync.connected) ...[
                  FilledButton(
                    onPressed: sync.connecting ? null : sync.reconnect,
                    child: const Text('重新连接'),
                  ),
                  OutlinedButton(
                    onPressed: sync.connecting
                        ? null
                        : () => _manual(context, reconnect: true),
                    child: const Text('更改电脑地址'),
                  ),
                ],
                TextButton(
                  onPressed: sync.connecting ? null : sync.unpair,
                  child: const Text('解除配对'),
                ),
              ],
            ),
            if (Platform.isAndroid)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('定时同步'),
                subtitle: const Text('打开应用时同步，使用期间每 5 分钟刷新'),
                value: sync.automatic,
                onChanged: sync.setAutomatic,
              ),
          ],
        ],
      );
    },
  );
}

class _PairFields extends StatefulWidget {
  const _PairFields(this.savedAddress);
  final String? savedAddress;

  @override
  State<_PairFields> createState() => _PairFieldsState();
}

class _PairFieldsState extends State<_PairFields> {
  late final address = TextEditingController(text: widget.savedAddress);
  final code = TextEditingController();

  @override
  void dispose() {
    address.dispose();
    code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CompactDialog(
    title: widget.savedAddress == null ? '手动配对' : '更改电脑地址',
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          autofocus: true,
          controller: address,
          decoration: compactField('电脑 IPv4 地址'),
          keyboardType: TextInputType.number,
        ),
        if (widget.savedAddress == null) ...[
          const SizedBox(height: 6),
          TextField(
            controller: code,
            decoration: compactField('配对码'),
            autocorrect: false,
            textCapitalization: TextCapitalization.characters,
          ),
        ],
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, (address.text, code.text)),
        child: const Text('连接'),
      ),
    ],
  );
}

class _ScanPage extends StatefulWidget {
  const _ScanPage();

  @override
  State<_ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<_ScanPage> {
  final camera = MobileScannerController(formats: [BarcodeFormat.qrCode]);
  bool scanned = false;

  @override
  void dispose() {
    unawaited(camera.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('扫描电脑上的配对码')),
    body: MobileScanner(
      controller: camera,
      errorBuilder: (context, error) => const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('无法使用相机。请允许相机权限，或返回使用手动输入。'),
        ),
      ),
      onDetect: (capture) {
        if (scanned) return;
        for (final barcode in capture.barcodes) {
          if (barcode.rawValue != null) {
            scanned = true;
            Navigator.pop(context, barcode.rawValue);
            break;
          }
        }
      },
    ),
  );
}
