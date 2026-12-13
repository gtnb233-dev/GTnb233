import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, kIsWeb, visibleForTesting;
import 'package:flutter/services.dart';

/// 原生窗口与主题集成的冻结 MethodChannel 契约名称（Wave 1 M1）。
const String kSurveyThemeChannel = 'survey/theme';

/// 原生文件选择器与相册/分享集成的冻结 MethodChannel 契约名称（Wave 1 M3/M6）。
const String kSurveyFilesChannel = 'survey/files';

/// 原生 GNSS / 蓝牙 NMEA 数据采集的冻结 MethodChannel 契约名称。
const String kSurveyGnssChannel = 'survey/gnss';

/// [kSurveyThemeChannel] 的类型化静态调用封装。
///
/// 所有方法均捕获 [MissingPluginException] 与 [PlatformException]，
/// 确保非原生宿主（Web、Widget 测试环境）不会崩溃。
abstract final class NativeWindowBridge {
  static const MethodChannel _channel = MethodChannel(kSurveyThemeChannel);

  static Future<int?> accentColor() async {
    try {
      return await _channel.invokeMethod<int>('accentColor');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static Future<void> setWindowBrightness(bool isDark) async {
    try {
      await _channel.invokeMethod<void>('setWindowBrightness', isDark);
    } on MissingPluginException {
      // No-op on non-native / test hosts.
    } on PlatformException {
      // No-op on unsupported hosts.
    }
  }

  /// Keep the Android system splash aligned with the saved app theme.
  static Future<void> setStartupTheme(String theme) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('setStartupTheme', theme);
    } on MissingPluginException {
      // Older native runners already follow the system theme.
    } on PlatformException {
      // The Flutter theme remains available if native sync fails.
    }
  }

  static Future<void> setFullscreenBackGesture(bool enabled) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('setFullscreenBackGesture', enabled);
    } on MissingPluginException {
      // Unsupported hosts keep their normal edge gesture behavior.
    } on PlatformException {
      // System Back remains available.
    }
  }

  static Future<void> setWindowTitle(String title) async {
    try {
      await _channel.invokeMethod<void>('setWindowTitle', title);
    } on MissingPluginException {
      // No-op on non-native / test hosts.
    } on PlatformException {
      // No-op on unsupported hosts.
    }
  }

  static Future<void> windowMinimize() async {
    try {
      await _channel.invokeMethod<void>('windowMinimize');
    } on MissingPluginException {
      // No-op on non-native / test hosts.
    } on PlatformException {
      // No-op on unsupported hosts.
    }
  }

  static Future<bool> windowMaximizeToggle() async {
    try {
      return await _channel.invokeMethod<bool>('windowMaximizeToggle') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static Future<bool> windowIsMaximized() async {
    try {
      return await _channel.invokeMethod<bool>('windowIsMaximized') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static Future<void> windowClose() async {
    try {
      await _channel.invokeMethod<void>('windowClose');
    } on MissingPluginException {
      // No-op on non-native / test hosts.
    } on PlatformException {
      // No-op on unsupported hosts.
    }
  }

  static Future<void> windowStartDrag() async {
    try {
      await _channel.invokeMethod<void>('windowStartDrag');
    } on MissingPluginException {
      // No-op on non-native / test hosts.
    } on PlatformException {
      // No-op on unsupported hosts.
    }
  }

  /// Keeps the display awake on supported native hosts.
  static Future<void> setKeepScreenOn(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setKeepScreenOn', enabled);
    } on MissingPluginException {
      // No-op on non-native / test hosts.
    } on PlatformException {
      // No-op on unsupported hosts.
    }
  }

  static final ValueNotifier<double?> _refreshRate =
      ValueNotifier<double?>(null);
  static bool _refreshListenerBound = false;

  /// 当前显示器实时刷新率（Hz），跟随系统设置动态更新；无法探测时为 null。
  static ValueListenable<double?> get refreshRateListenable => _refreshRate;

  /// 当前已缓存的显示器刷新率（Hz）。
  static double? get cachedRefreshRateHz => _refreshRate.value;

  static double? _fallbackDisplayRefreshRate() {
    final displays = PlatformDispatcher.instance.displays;
    if (displays.isEmpty) return null;
    final hz = displays.first.refreshRate;
    return hz.isFinite && hz >= 1.0 ? hz : null;
  }

  static void _updateRefreshRate(double? hz) {
    final normalized = (hz != null && hz.isFinite && hz >= 1.0)
        ? hz
        : _fallbackDisplayRefreshRate();
    if (normalized == null) return;
    final prev = _refreshRate.value;
    if (prev == null || (prev - normalized).abs() >= 0.2) {
      _refreshRate.value = normalized;
    }
  }

  /// 绑定原生刷新率变更推送（Windows 跨屏/显示设置变更、Android DisplayListener）。
  static void bindDisplayRefreshRateListener() {
    if (_refreshListenerBound) return;
    _refreshListenerBound = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'displayRefreshRateChanged') {
        final raw = call.arguments;
        if (raw is num) {
          _updateRefreshRate(raw.toDouble());
        }
      }
    });
  }

  @visibleForTesting
  static void resetRefreshRateForTest() {
    _refreshRate.value = null;
    _refreshListenerBound = false;
    _channel.setMethodCallHandler(null);
  }

  /// 读取当前显示器实时刷新率（Hz），优先通过原生桥接，回退 Flutter PlatformDispatcher。
  static Future<double?> displayRefreshRate() async {
    double? hz;
    try {
      final raw = await _channel.invokeMethod<num>('displayRefreshRate');
      hz = raw?.toDouble();
    } on MissingPluginException {
      hz = null;
    } on PlatformException {
      hz = null;
    }
    _updateRefreshRate(hz);
    return _refreshRate.value;
  }

  /// 同步窗口刷新率：
  /// - Android：`forceMax=true` 时锁定屏幕支持的最高原生刷新率（120/144Hz），
  ///   `forceMax=false` 时交由系统策略（省电/智能档位）动态调度；
  /// - Windows：对齐当前显示器刷新率。
  static Future<double?> syncDisplayRefreshRate({bool? forceMax}) async {
    double? hz;
    try {
      final args = forceMax == null ? null : <String, Object>{'forceMax': forceMax};
      final raw = await _channel.invokeMethod<num>('syncDisplayRefreshRate', args);
      hz = raw?.toDouble();
    } on MissingPluginException {
      hz = null;
    } on PlatformException {
      hz = null;
    }
    _updateRefreshRate(hz);
    return _refreshRate.value;
  }
}

/// Result returned by [NativeFilesBridge.pickDocument].
class PickedDocument {
  const PickedDocument({required this.name, required this.bytes, this.path});

  final String name;
  final Uint8List bytes;
  final String? path;

  String get text => utf8.decode(bytes, allowMalformed: true);
}

/// [kSurveyFilesChannel] 的类型化静态调用封装。
///
/// 所有方法均捕获 [MissingPluginException] 与 [PlatformException]，
/// 确保在测试或不支持的平台上安全回退。
abstract final class NativeFilesBridge {
  static const MethodChannel _channel = MethodChannel(kSurveyFilesChannel);
  static const int maxDocumentBytes = 16 * 1024 * 1024;

  static Future<PickedDocument?> pickDocument({
    String filterLabel = 'DXF / CSV / DAT / TXT',
    List<String> extensions = const ['dxf', 'csv', 'dat', 'txt'],
  }) async {
    try {
      final result = await _channel.invokeMethod<Map<Object?, Object?>>(
        'pickDocument',
        {
          'filterLabel': filterLabel,
          'extensions': extensions,
        },
      );
      if (result == null) return null;
      final name = result['name'] as String?;
      final rawBytes = result['bytes'];
      final bytes = rawBytes is Uint8List
          ? rawBytes
          : (rawBytes is List<int> ? Uint8List.fromList(rawBytes) : null);
      if (name == null || bytes == null) return null;
      if (bytes.length > maxDocumentBytes) {
        throw const FormatException('Document exceeds 16 MB limit');
      }
      return PickedDocument(
        name: name,
        bytes: bytes,
        path: result['path'] as String?,
      );
    } on MissingPluginException {
      final path = await pickOpenFile(
        filterLabel: filterLabel,
        extensions: extensions,
      );
      if (path == null || path.isEmpty) return null;
      final file = File(path);
      if (!await file.exists() || await file.length() > maxDocumentBytes) {
        throw const FormatException(
            'Document not found or exceeds 16 MB limit');
      }
      final bytes = await file.readAsBytes();
      if (bytes.length > maxDocumentBytes) {
        throw const FormatException('Document exceeds 16 MB limit');
      }
      final name = path.split(RegExp(r'[/\\]')).last;
      return PickedDocument(
        name: name.isEmpty ? 'document' : name,
        bytes: bytes,
        path: path,
      );
    } on PlatformException {
      return null;
    }
  }

  static Future<String?> pickSaveFile({
    required String suggestedName,
    required String filterLabel,
    required List<String> extensions,
  }) async {
    try {
      return await _channel.invokeMethod<String>('pickSaveFile', {
        'suggestedName': suggestedName,
        'filterLabel': filterLabel,
        'extensions': extensions,
      });
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static Future<String?> pickOpenFile({
    required String filterLabel,
    required List<String> extensions,
  }) async {
    try {
      return await _channel.invokeMethod<String>('pickOpenFile', {
        'filterLabel': filterLabel,
        'extensions': extensions,
      });
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Returns `{'uri': String, 'displayPath': String}` on success, or `null`.
  static Future<Map<Object?, Object?>?> savePngToGallery({
    required Uint8List bytes,
    required String filename,
    required String album,
  }) async {
    try {
      return await _channel.invokeMethod<Map<Object?, Object?>>(
        'savePngToGallery',
        {
          'bytes': bytes,
          'filename': filename,
          'album': album,
        },
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static Future<bool> shareImageUri({
    required String uri,
    String? subject,
    required String mimeType,
  }) async {
    try {
      return await _channel.invokeMethod<bool>('shareImageUri', {
            'uri': uri,
            'subject': subject,
            'mimeType': mimeType,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

/// 本地蓝牙 SPP 接收机的连接状态和最近的有效期内报文。
class GnssSample {
  const GnssSample({
    required this.connected,
    this.rawGga,
  });

  final bool connected;
  final String? rawGga;
}

typedef GnssReceiver = ({String address, String name});

/// [kSurveyGnssChannel] 的类型化静态调用封装。
abstract final class NativeGnssBridge {
  static const MethodChannel _channel = MethodChannel(kSurveyGnssChannel);

  static Future<bool> isAvailable() async {
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static Future<List<GnssReceiver>> pairedReceivers() async {
    try {
      final result =
          await _channel.invokeListMethod<Object?>('pairedReceivers') ?? [];
      return [
        for (final device in result)
          if (device
              case {'address': final String address, 'name': final String name})
            (address: address, name: name),
      ];
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  static Future<bool> connect({required String deviceAddress}) async {
    try {
      return await _channel.invokeMethod<bool>('connect', {
            'deviceAddress': deviceAddress,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static Future<void> disconnect() async {
    try {
      await _channel.invokeMethod<void>('disconnect');
    } on MissingPluginException {
      // No-op on non-native / test hosts.
    } on PlatformException {
      // No-op on unsupported hosts.
    }
  }

  static Future<GnssSample> readLatestGga() async {
    try {
      final result = await _channel.invokeMethod<Map<Object?, Object?>>(
        'readLatestGga',
      );
      final connected = result?['connected'] == true;
      final raw = result?['rawGga'];
      return GnssSample(
        connected: connected,
        rawGga: connected && result?['simulated'] != true && raw is String
            ? raw
            : null,
      );
    } on MissingPluginException {
      return const GnssSample(connected: false);
    } on PlatformException {
      return const GnssSample(connected: false);
    }
  }
}
