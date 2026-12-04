import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart' show Share, XFile;

import '../services/config_service.dart';
import '../services/gcj_correction_settings.dart';
import '../services/onelap_client.dart';
import '../services/settings_service.dart';
import '../services/state_store.dart';
import 'intervals_icu_settings_screen.dart';
import 'outbase_settings_screen.dart';
import 'strava_settings_screen.dart';
import 'xingzhe_settings_screen.dart';

typedef ValidateOneLapLoginCallback =
    Future<void> Function(String username, String password);

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    this.settingsService,
    this.stateStore,
    this.authorizeStrava,
    this.validateOneLapLogin,
  });

  final SettingsService? settingsService;
  final StateStore? stateStore;
  final AuthorizeStravaCallback? authorizeStrava;
  final ValidateOneLapLoginCallback? validateOneLapLogin;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const String _configFileName = 'onelap_config.json';

  late final SettingsService _settingsService;
  late final StateStore _stateStore;
  final _controllers = <String, TextEditingController>{};
  final GlobalKey _exportButtonKey = GlobalKey();
  bool _loading = true;
  bool _savingOneLapCredentials = false;
  final Map<String, bool> _gcjCorrection = <String, bool>{
    for (final key in SettingsService.gcjCorrectionKeys) key: false,
  };
  final Map<String, bool> _confirmedGcjCorrection = <String, bool>{
    for (final key in SettingsService.gcjCorrectionKeys) key: false,
  };
  final Map<String, bool> _savingGcjCorrection = <String, bool>{
    for (final key in SettingsService.gcjCorrectionKeys) key: false,
  };
  final Map<String, bool?> _pendingGcjCorrection = <String, bool?>{
    for (final key in SettingsService.gcjCorrectionKeys) key: null,
  };
  bool _uploadToStrava = true;
  bool _uploadToXingzhe = false;
  bool _uploadToIntervalsIcu = false;
  bool _uploadToOutbase = false;
  bool _savingUploadToStrava = false;
  bool _savingUploadToXingzhe = false;
  bool _savingUploadToIntervalsIcu = false;
  bool _savingUploadToOutbase = false;
  bool? _pendingUploadToStrava;
  bool? _pendingUploadToXingzhe;
  bool? _pendingUploadToIntervalsIcu;
  bool? _pendingUploadToOutbase;
  bool _confirmedUploadToStrava = true;
  bool _confirmedUploadToXingzhe = false;
  bool _confirmedUploadToIntervalsIcu = false;
  bool _confirmedUploadToOutbase = false;

  late final ConfigService _configService;
  bool _exporting = false;
  bool _importing = false;
  bool _resettingSyncState = false;

  static const _controllerKeys = [
    SettingsService.keyOneLapUsername,
    SettingsService.keyOneLapPassword,
    SettingsService.keyLookbackDays,
  ];

  static const _obscured = {SettingsService.keyOneLapPassword};

  static const _labels = {
    SettingsService.keyOneLapUsername: 'OneLap 用户名',
    SettingsService.keyOneLapPassword: 'OneLap 密码',
    SettingsService.keyLookbackDays: '同步最近几天（默认 3）',
  };

  static const Map<String, String> _gcjCorrectionLabels = {
    SettingsService.keyGcjCorrectionStrava: 'Strava',
    SettingsService.keyGcjCorrectionXingzhe: '行者',
    SettingsService.keyGcjCorrectionIntervalsIcu: 'Intervals.icu',
    SettingsService.keyGcjCorrectionOutbase: 'Outbase',
  };

  @override
  void initState() {
    super.initState();
    _settingsService = widget.settingsService ?? SettingsService();
    _stateStore = widget.stateStore ?? StateStore();
    _configService = ConfigService(settingsService: _settingsService);
    for (final key in _controllerKeys) {
      _controllers[key] = TextEditingController();
    }
    _load();
  }

  Future<void> _load() async {
    final values = await _settingsService.loadSettings();
    final GcjCorrectionSettings gcjCorrection =
        GcjCorrectionSettings.fromSettings(values);
    await _migrateLegacyGcjCorrection(values, gcjCorrection);
    if (!mounted) {
      return;
    }
    for (final key in _controllerKeys) {
      _controllers[key]!.text = key == SettingsService.keyLookbackDays
          ? (values[key]?.isNotEmpty == true ? values[key]! : '3')
          : values[key] ?? '';
    }
    setState(() {
      _applyGcjCorrectionToState(gcjCorrection);
      _uploadToStrava = values[SettingsService.keyUploadToStrava] != 'false';
      _uploadToXingzhe = values[SettingsService.keyUploadToXingzhe] == 'true';
      _uploadToIntervalsIcu =
          values[SettingsService.keyUploadToIntervalsIcu] == 'true';
      _uploadToOutbase = values[SettingsService.keyUploadToOutbase] == 'true';
      _confirmedUploadToStrava = _uploadToStrava;
      _confirmedUploadToXingzhe = _uploadToXingzhe;
      _confirmedUploadToIntervalsIcu = _uploadToIntervalsIcu;
      _confirmedUploadToOutbase = _uploadToOutbase;
      _loading = false;
    });
  }

  Future<void> _saveOneLapCredentials({bool validateAfterSave = false}) async {
    _dismissKeyboard();

    final Map<String, String> values = {
      SettingsService.keyOneLapUsername:
          _controllers[SettingsService.keyOneLapUsername]!.text.trim(),
      SettingsService.keyOneLapPassword:
          _controllers[SettingsService.keyOneLapPassword]!.text.trim(),
    };
    if (validateAfterSave) {
      if (mounted) {
        setState(() => _savingOneLapCredentials = true);
      }
      try {
        final bool success = await _validateOneLapLogin(
          username: values[SettingsService.keyOneLapUsername]!,
          password: values[SettingsService.keyOneLapPassword]!,
          persistValues: values,
          showSuccessMessage: false,
        );
        if (success && mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('OneLap 账号已保存')));
        }
      } finally {
        if (mounted) {
          setState(() => _savingOneLapCredentials = false);
        }
      }
      return;
    }
    await _settingsService.saveSettings(values);
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('OneLap 账号已保存')));
    }
  }

  Future<bool> _validateOneLapLogin({
    String? username,
    String? password,
    Map<String, String>? persistValues,
    bool showSuccessMessage = true,
  }) async {
    final effectiveUsername =
        username ??
        _controllers[SettingsService.keyOneLapUsername]!.text.trim();
    final effectivePassword =
        password ??
        _controllers[SettingsService.keyOneLapPassword]!.text.trim();

    if (effectiveUsername.isEmpty || effectivePassword.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请先填写 OneLap 用户名和密码')));
      }
      return false;
    }

    try {
      final ValidateOneLapLoginCallback validator =
          widget.validateOneLapLogin ??
          (String username, String password) {
            // 走和同步同一个客户端配置，避免"登录验证通过、同步却 403"。
            final client = OneLapClient(
              baseUrl: 'https://www.onelap.cn',
              loginBaseUrl: 'https://otm.onelap.cn',
              username: username,
              password: password,
            );
            return client.verifyLogin();
          };
      await validator(effectiveUsername, effectivePassword);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('OneLap 登录验证失败: $e')));
      }
      return false;
    }

    if (persistValues != null) {
      try {
        await _settingsService.saveSettings(persistValues);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('设置保存失败: $e')));
        }
        return false;
      }
    }

    if (mounted && showSuccessMessage) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('OneLap 登录验证成功')));
    }
    return true;
  }

  Future<void> _saveSyncSettings() async {
    _dismissKeyboard();

    final String? lookbackDays = _validatedLookbackDays();
    if (lookbackDays == null) {
      return;
    }

    try {
      await _settingsService.saveSettings({
        SettingsService.keyLookbackDays: lookbackDays,
      });
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('同步设置已保存')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('设置保存失败: $e')));
      }
    }
  }

  /// One-time migration of the legacy "Strava only" switch into the
  /// per-platform keys, so later single-platform edits don't lose the value.
  Future<void> _migrateLegacyGcjCorrection(
    Map<String, String> values,
    GcjCorrectionSettings gcjCorrection,
  ) async {
    final bool hasPerPlatformValue = SettingsService.gcjCorrectionKeys.any(
      (String key) => (values[key] ?? '').trim().isNotEmpty,
    );
    final bool hasLegacyValue =
        (values[SettingsService.keyGcjCorrectionEnabled] ?? '')
            .trim()
            .isNotEmpty;
    if (hasPerPlatformValue || !hasLegacyValue) {
      return;
    }

    try {
      await _settingsService.saveSettings(gcjCorrection.toSettingsMap());
    } catch (_) {
      // Best-effort: the legacy fallback still resolves on every read.
    }
  }

  void _applyGcjCorrectionToState(GcjCorrectionSettings gcjCorrection) {
    _gcjCorrection[SettingsService.keyGcjCorrectionStrava] =
        gcjCorrection.strava;
    _gcjCorrection[SettingsService.keyGcjCorrectionXingzhe] =
        gcjCorrection.xingzhe;
    _gcjCorrection[SettingsService.keyGcjCorrectionIntervalsIcu] =
        gcjCorrection.intervalsIcu;
    _gcjCorrection[SettingsService.keyGcjCorrectionOutbase] =
        gcjCorrection.outbase;
    _confirmedGcjCorrection.addAll(_gcjCorrection);
  }

  Future<void> _saveGcjCorrection(String key, bool value) async {
    if (value == _gcjCorrection[key] &&
        !(_savingGcjCorrection[key] ?? false) &&
        _pendingGcjCorrection[key] == null) {
      return;
    }

    setState(() => _gcjCorrection[key] = value);

    if (_savingGcjCorrection[key] ?? false) {
      _pendingGcjCorrection[key] = value;
      return;
    }

    _savingGcjCorrection[key] = true;
    bool valueToPersist = value;

    while (true) {
      _pendingGcjCorrection[key] = null;

      try {
        await _settingsService.saveSettings({key: valueToPersist.toString()});
        _confirmedGcjCorrection[key] = valueToPersist;
      } catch (e) {
        _savingGcjCorrection[key] = false;
        _pendingGcjCorrection[key] = null;
        if (mounted) {
          setState(
            () => _gcjCorrection[key] = _confirmedGcjCorrection[key] ?? false,
          );
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('设置保存失败: $e')));
        }
        return;
      }

      final bool? pendingValue = _pendingGcjCorrection[key];
      if (pendingValue == null || pendingValue == valueToPersist) {
        _savingGcjCorrection[key] = false;
        return;
      }

      valueToPersist = pendingValue;
    }
  }

  bool _otherPlatformsEnabled({
    required bool strava,
    required bool xingzhe,
    required bool intervalsIcu,
    required bool outbase,
  }) {
    return strava || xingzhe || intervalsIcu || outbase;
  }

  Future<void> _toggleUploadToStrava(bool value) async {
    if (!value &&
        !_otherPlatformsEnabled(
          strava: false,
          xingzhe: _uploadToXingzhe,
          intervalsIcu: _uploadToIntervalsIcu,
          outbase: _uploadToOutbase,
        )) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('至少需要选择一个上传平台')));
      }
      return;
    }

    setState(() => _uploadToStrava = value);

    if (_savingUploadToStrava) {
      _pendingUploadToStrava = value;
      return;
    }

    _savingUploadToStrava = true;
    bool valueToPersist = value;

    while (true) {
      _pendingUploadToStrava = null;

      try {
        await _settingsService.saveSettings({
          SettingsService.keyUploadToStrava: valueToPersist.toString(),
        });
        _confirmedUploadToStrava = valueToPersist;
      } catch (e) {
        _savingUploadToStrava = false;
        _pendingUploadToStrava = null;
        if (mounted) {
          setState(() => _uploadToStrava = _confirmedUploadToStrava);
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('设置保存失败: $e')));
        }
        return;
      }

      final bool? pendingValue = _pendingUploadToStrava;
      if (pendingValue == null || pendingValue == valueToPersist) {
        _savingUploadToStrava = false;
        return;
      }

      valueToPersist = pendingValue;
    }
  }

  Future<void> _toggleUploadToXingzhe(bool value) async {
    if (!value &&
        !_otherPlatformsEnabled(
          strava: _uploadToStrava,
          xingzhe: false,
          intervalsIcu: _uploadToIntervalsIcu,
          outbase: _uploadToOutbase,
        )) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('至少需要选择一个上传平台')));
      }
      return;
    }

    setState(() => _uploadToXingzhe = value);

    if (_savingUploadToXingzhe) {
      _pendingUploadToXingzhe = value;
      return;
    }

    _savingUploadToXingzhe = true;
    bool valueToPersist = value;

    while (true) {
      _pendingUploadToXingzhe = null;

      try {
        await _settingsService.saveSettings({
          SettingsService.keyUploadToXingzhe: valueToPersist.toString(),
        });
        _confirmedUploadToXingzhe = valueToPersist;
      } catch (e) {
        _savingUploadToXingzhe = false;
        _pendingUploadToXingzhe = null;
        if (mounted) {
          setState(() => _uploadToXingzhe = _confirmedUploadToXingzhe);
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('设置保存失败: $e')));
        }
        return;
      }

      final bool? pendingValue = _pendingUploadToXingzhe;
      if (pendingValue == null || pendingValue == valueToPersist) {
        _savingUploadToXingzhe = false;
        return;
      }

      valueToPersist = pendingValue;
    }
  }

  Future<void> _toggleUploadToIntervalsIcu(bool value) async {
    if (!value &&
        !_otherPlatformsEnabled(
          strava: _uploadToStrava,
          xingzhe: _uploadToXingzhe,
          intervalsIcu: false,
          outbase: _uploadToOutbase,
        )) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('至少需要选择一个上传平台')));
      }
      return;
    }

    setState(() => _uploadToIntervalsIcu = value);

    if (_savingUploadToIntervalsIcu) {
      _pendingUploadToIntervalsIcu = value;
      return;
    }

    _savingUploadToIntervalsIcu = true;
    bool valueToPersist = value;

    while (true) {
      _pendingUploadToIntervalsIcu = null;

      try {
        await _settingsService.saveSettings({
          SettingsService.keyUploadToIntervalsIcu: valueToPersist.toString(),
        });
        _confirmedUploadToIntervalsIcu = valueToPersist;
      } catch (e) {
        _savingUploadToIntervalsIcu = false;
        _pendingUploadToIntervalsIcu = null;
        if (mounted) {
          setState(
            () => _uploadToIntervalsIcu = _confirmedUploadToIntervalsIcu,
          );
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('设置保存失败: $e')));
        }
        return;
      }

      final bool? pendingValue = _pendingUploadToIntervalsIcu;
      if (pendingValue == null || pendingValue == valueToPersist) {
        _savingUploadToIntervalsIcu = false;
        return;
      }

      valueToPersist = pendingValue;
    }
  }

  Future<void> _toggleUploadToOutbase(bool value) async {
    if (!value &&
        !_otherPlatformsEnabled(
          strava: _uploadToStrava,
          xingzhe: _uploadToXingzhe,
          intervalsIcu: _uploadToIntervalsIcu,
          outbase: false,
        )) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('至少需要选择一个上传平台')));
      }
      return;
    }

    setState(() => _uploadToOutbase = value);

    if (_savingUploadToOutbase) {
      _pendingUploadToOutbase = value;
      return;
    }

    _savingUploadToOutbase = true;
    bool valueToPersist = value;

    while (true) {
      _pendingUploadToOutbase = null;

      try {
        await _settingsService.saveSettings({
          SettingsService.keyUploadToOutbase: valueToPersist.toString(),
        });
        _confirmedUploadToOutbase = valueToPersist;
      } catch (e) {
        _savingUploadToOutbase = false;
        _pendingUploadToOutbase = null;
        if (mounted) {
          setState(() => _uploadToOutbase = _confirmedUploadToOutbase);
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('设置保存失败: $e')));
        }
        return;
      }

      final bool? pendingValue = _pendingUploadToOutbase;
      if (pendingValue == null || pendingValue == valueToPersist) {
        _savingUploadToOutbase = false;
        return;
      }

      valueToPersist = pendingValue;
    }
  }

  void _dismissKeyboard() {
    FocusScope.of(context).unfocus();
  }

  /// iOS 走系统「存储到文件」对话框；Android 与桌面平台沿用系统分享面板
  /// （Android 的分享面板不会触发 popover 锚点报错，无需改动）。
  bool get _usesSystemSaveDialog => defaultTargetPlatform == TargetPlatform.iOS;

  /// share_plus 在 iPad/macOS 上要求非零且在源视图内的 popover 锚点，
  /// 否则原生侧直接抛 PlatformException。这里锚到「导出配置」按钮，
  /// 裁剪到可见区域；裁剪后为空则退回屏幕中心。
  Rect _sharePositionOrigin() {
    final Size viewSize = MediaQuery.sizeOf(context);
    final RenderObject? renderObject = _exportButtonKey.currentContext
        ?.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      final Rect anchor =
          renderObject.localToGlobal(Offset.zero) & renderObject.size;
      final Rect visible = anchor.intersect(Offset.zero & viewSize);
      if (!visible.isEmpty) return visible;
    }
    return Rect.fromCenter(
      center: viewSize.center(Offset.zero),
      width: 1,
      height: 1,
    );
  }

  /// file_picker 在 iOS 上会先把文件写进沙盒 Documents 目录下的 [_configFileName] 再交给系统导出，
  /// 该副本含明文账号密码，导出结束后删除（用户恰好存到同一路径时保留）。
  Future<void> _removeIosExportCopy(String? savedPath) async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      final Directory documents = await getApplicationDocumentsDirectory();
      final File copy = File('${documents.path}/$_configFileName');
      if (copy.path != savedPath) {
        await copy.delete();
      }
    } catch (e) {
      // 副本不存在或清理失败都不影响导出结果
      debugPrint('清理导出临时副本失败: $e');
    }
  }

  Future<void> _exportConfig() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('导出配置'),
        content: const Text('配置文件包含账号密码等敏感信息，请妥善保管。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('继续'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _exporting = true);
    Directory? tempDir;
    String? savedPath;
    try {
      final String json = await _configService.exportConfig();
      if (_usesSystemSaveDialog) {
        // bytes 由原生侧写入用户选定的位置（iOS/Android 上为必填参数）。
        savedPath = await FilePicker.platform.saveFile(
          fileName: _configFileName,
          bytes: Uint8List.fromList(utf8.encode(json)),
          type: FileType.custom,
          allowedExtensions: const <String>['json'],
        );
        if (savedPath == null) return; // 用户取消
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('配置已保存')));
        }
        return;
      }

      tempDir = await Directory.systemTemp.createTemp('config');
      final file = File('${tempDir.path}/$_configFileName');
      await file.writeAsString(json);
      await Share.shareXFiles(
        [XFile(file.path)],
        text: 'WanSync 配置文件',
        sharePositionOrigin: _sharePositionOrigin(),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('导出失败: $e')));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
      tempDir?.delete(recursive: true).ignore();
      await _removeIosExportCopy(savedPath);
    }
  }

  Future<void> _importConfig() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('导入配置'),
        content: const Text('将覆盖所有当前设置，是否继续？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('继续'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (result == null || result.files.isEmpty) return;

    setState(() => _importing = true);
    try {
      final file = File(result.files.first.path!);
      final json = await file.readAsString();
      await _configService.importConfig(json);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('配置已导入')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('导入失败: $e')));
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  String? _validatedLookbackDays() {
    final String lookbackDays = _controllers[SettingsService.keyLookbackDays]!
        .text
        .trim();
    final int? parsedLookbackDays = int.tryParse(lookbackDays);
    if (parsedLookbackDays == null || parsedLookbackDays <= 0) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请输入大于 0 的整数天数')));
      }
      return null;
    }
    return lookbackDays;
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _resetSyncState() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('重置同步状态？'),
        content: const Text('将清空所有平台的已同步记录，下次同步会重新上传全部活动。同步历史不会被删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('重置'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }

    setState(() => _resettingSyncState = true);
    try {
      await _stateStore.resetSyncState();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('同步状态已重置，下次同步将重新上传')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('重置失败: $e')));
    } finally {
      if (mounted) {
        setState(() => _resettingSyncState = false);
      }
    }
  }

  Widget _buildPlatformCard({
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
    required VoidCallback onTap,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(title),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Switch(value: value, onChanged: onChanged),
            const Icon(Icons.chevron_right),
          ],
        ),
        onTap: onTap,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'OneLap 账号',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(height: 8),
          for (final key in [
            SettingsService.keyOneLapUsername,
            SettingsService.keyOneLapPassword,
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextField(
                controller: _controllers[key],
                obscureText: _obscured.contains(key),
                decoration: InputDecoration(
                  labelText: _labels[key],
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: _savingOneLapCredentials
                      ? null
                      : () => _saveOneLapCredentials(validateAfterSave: true),
                  child: _savingOneLapCredentials
                      ? const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            SizedBox(width: 8),
                            Text('验证中...'),
                          ],
                        )
                      : const Text('保存 OneLap 账号'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Text(
            '同步设置',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(height: 8),
          Text(
            '坐标纠偏（GCJ-02 → WGS84）',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Text(
            '按平台独立设置：开启后，该平台上传前会把 GCJ-02 坐标转为 WGS84；未开启的平台上传原始文件。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          for (final MapEntry<String, String> entry
              in _gcjCorrectionLabels.entries)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('${entry.value} 上传前将 GCJ-02 转为 WGS84'),
              value: _gcjCorrection[entry.key] ?? false,
              onChanged: (bool value) => _saveGcjCorrection(entry.key, value),
            ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextField(
              controller: _controllers[SettingsService.keyLookbackDays],
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _saveSyncSettings(),
              decoration: InputDecoration(
                labelText: _labels[SettingsService.keyLookbackDays],
                border: const OutlineInputBorder(),
              ),
            ),
          ),
          ElevatedButton(
            onPressed: _saveSyncSettings,
            child: const Text('保存同步设置'),
          ),
          const SizedBox(height: 16),
          const Text(
            '同步平台',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(height: 8),
          _buildPlatformCard(
            title: 'Strava',
            value: _uploadToStrava,
            onChanged: _toggleUploadToStrava,
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => StravaSettingsScreen(
                    settingsService: _settingsService,
                    authorizeStrava: widget.authorizeStrava,
                  ),
                ),
              );
            },
          ),
          _buildPlatformCard(
            title: '行者',
            value: _uploadToXingzhe,
            onChanged: _toggleUploadToXingzhe,
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) =>
                      XingzheSettingsScreen(settingsService: _settingsService),
                ),
              );
            },
          ),
          _buildPlatformCard(
            title: 'Intervals.icu',
            value: _uploadToIntervalsIcu,
            onChanged: _toggleUploadToIntervalsIcu,
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => IntervalsIcuSettingsScreen(
                    settingsService: _settingsService,
                  ),
                ),
              );
            },
          ),
          _buildPlatformCard(
            title: 'Outbase',
            value: _uploadToOutbase,
            onChanged: _toggleUploadToOutbase,
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const OutbaseSettingsScreen(),
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          const Text(
            '同步状态',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(height: 8),
          Text(
            '重置后清空四个平台的“已同步”记录（含兜底判重键），下次同步会重新上传全部活动；同步历史不会被删除。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _resettingSyncState ? null : _resetSyncState,
            icon: _resettingSyncState
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.restart_alt),
            label: const Text('重置同步状态'),
          ),
          const SizedBox(height: 16),
          const Text(
            '配置文件管理',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  key: _exportButtonKey,
                  onPressed: _exporting ? null : _exportConfig,
                  icon: _exporting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.upload),
                  label: const Text('导出配置'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _importing ? null : _importConfig,
                  icon: _importing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download),
                  label: const Text('导入配置'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
