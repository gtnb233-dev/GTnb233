import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, Platform, Process;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/survey_strings.dart';
import '../../nav/tools.dart';
import '../../state/activity_tracker.dart';
import '../../state/control_points.dart';
import '../../state/drafts.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import 'overlays.dart';

String formatStorageBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
}

/// Device Storage breakdown, Field-Book Archiving, Full Workspace Backup,
/// and Export Path / Export History management panel (Android & Windows).
class StorageAndExportPanel extends StatelessWidget {
  const StorageAndExportPanel({super.key, this.desktop = false});

  final bool desktop;

  String _localDataDirHint() {
    if (Platform.isWindows) {
      final appData = Platform.environment['APPDATA'] ?? Platform.environment['LOCALAPPDATA'] ?? r'C:\Users\Public';
      return '$appData\\SurveyGT';
    }
    return 'Android /data/user/0/cn.survey.survey_pro';
  }

  Future<void> _openLocalFolder(BuildContext context, String path) async {
    if (!Platform.isWindows) return;
    try {
      final dir = Directory(path);
      if (!dir.existsSync()) dir.createSync(recursive: true);
      await Process.start('explorer.exe', [dir.path]);
    } catch (_) {
      if (context.mounted) SurveyToast.info(context, '无法打开本地目录');
    }
  }

  Future<void> _exportFullBackup(BuildContext context) async {
    final settings = SettingsScope.read(context);
    final drafts = DraftScope.maybeRead(context);
    final cp = ControlPointScope.maybeRead(context);
    final payload = <String, dynamic>{
      'schema': 'survey_gt_workspace_backup.v1',
      'exportedAt': DateTime.now().toIso8601String(),
      'profile': {
        'projectName': settings.surveyProjectName,
        'team': settings.surveyorTeam,
        'observer': settings.surveyObserver,
        'checker': settings.surveyChecker,
        'instrument': settings.surveyInstrument
      },
      'pinnedTools': settings.pinnedTools,
      'appearance': jsonDecode(settings.exportAppearanceJson()),
      'controlPoints': [for (final p in cp?.points ?? const <ControlPoint>[]) p.toJson()],
      'drafts': drafts?.exportBackupData() ?? const <String, dynamic>{}
    };
    final pretty = const JsonEncoder.withIndent('  ').convert(payload);
    await Clipboard.setData(ClipboardData(text: pretty));
    if (Platform.isWindows) {
      try {
        final dirPath = settings.defaultExportDir.isNotEmpty ? settings.defaultExportDir : _localDataDirHint();
        final dir = Directory(dirPath);
        if (!dir.existsSync()) dir.createSync(recursive: true);
        final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').substring(0, 19);
        final file = File('${dir.path}\\SurveyGT_$stamp.sgtbackup.json');
        await file.writeAsString(pretty);
        await settings.recordExportHistory(ExportHistoryEntry(
            fileName: file.uri.pathSegments.last, path: file.path, format: 'sgtbackup', toolTitle: '全量工程备份', bytes: utf8.encode(pretty).length, exportedAt: DateTime.now()));
        if (context.mounted) {
          SurveyToast.success(context, '已导出备份至 ${file.path}（并已复制到剪贴板）');
          return;
        }
      } catch (_) {}
    }
    if (context.mounted) {
      SurveyToast.success(context, '已复制全量工程备份 (.sgtbackup.json) 到剪贴板');
    }
  }

  Future<void> _importFullBackup(BuildContext context) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim() ?? '';
    if (raw.isEmpty) {
      if (context.mounted) SurveyToast.info(context, '请先复制 .sgtbackup.json 备份文本到剪贴板');
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map || decoded['schema'] != 'survey_gt_workspace_backup.v1') {
        if (context.mounted) SurveyToast.error(context, '备份 JSON 格式不匹配');
        return;
      }
      if (!context.mounted) return;
      final settings = SettingsScope.read(context);
      final drafts = DraftScope.maybeRead(context);
      final cp = ControlPointScope.maybeRead(context);
      var restoredDrafts = 0;
      if (decoded['drafts'] is Map && drafts != null) {
        restoredDrafts = await drafts.importBackupData((decoded['drafts'] as Map).map((k, v) => MapEntry(k.toString(), v)));
      }
      var restoredPoints = 0;
      if (decoded['controlPoints'] is List && cp != null) {
        for (final item in decoded['controlPoints'] as List) {
          if (item is Map) {
            final pt = ControlPoint.fromJson(item.map((k, v) => MapEntry(k.toString(), v)));
            if (pt != null && !cp.hasDuplicateName(pt.name)) {
              await cp.add(name: pt.name, x: pt.x, y: pt.y, h: pt.h, group: pt.group, note: pt.note);
              restoredPoints++;
            }
          }
        }
      }
      if (decoded['profile'] is Map) {
        final prof = decoded['profile'] as Map;
        await settings.updateSurveyHeader(
            projectName: prof['projectName']?.toString(), observer: prof['observer']?.toString(), checker: prof['checker']?.toString(), instrument: prof['instrument']?.toString());
        if (prof['team'] != null) await settings.setSurveyorTeam(prof['team'].toString());
      }
      if (decoded['appearance'] is Map) {
        await settings.importAppearanceJson(jsonEncode(decoded['appearance']));
      }
      if (context.mounted) {
        SurveyToast.success(context, '已恢复 $restoredDrafts 份手簿、$restoredPoints 个控制点及档案配置');
      }
    } catch (_) {
      if (context.mounted) SurveyToast.error(context, '备份解析失败，请确认内容完整');
    }
  }

  Future<void> _editExportDir(BuildContext context, AppSettings s) async {
    final ctrl = TextEditingController(text: s.defaultExportDir);
    final ok = await SurveyModal.show<bool>(context,
        title: '设置默认导出位置',
        subtitle: '留空时使用系统默认下载/文档目录',
        maxWidth: 440,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
              controller: ctrl,
              decoration: InputDecoration(isDense: true, labelText: context.tr('导出文件夹路径'), hintText: Platform.isWindows ? r'D:\SurveyExports' : '/storage/emulated/0/Download')),
          const SizedBox(height: Insets.m),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(context.tr('取消'))),
            const SizedBox(width: 8),
            FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(context.tr('保存')))
          ])
        ]));
    if (ok == true) await s.setDefaultExportDir(ctrl.text);
    ctrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    final drafts = DraftScope.maybeOf(context);
    final cp = ControlPointScope.maybeOf(context);
    final scheme = Theme.of(context).colorScheme;

    final draftMem = drafts?.estimateStorageBytes() ?? (activeBytes: 0, archivedBytes: 0, snapshotBytes: 0);
    final cpBytes = cp == null ? 0 : utf8.encode(jsonEncode([for (final p in cp.points) p.toJson()])).length;
    final histBytes = settings.exportHistoryBytes + SurveyActivityTracker.instance.estimatedBytes;
    final totalBytes = draftMem.activeBytes + cpBytes + draftMem.archivedBytes + draftMem.snapshotBytes + histBytes;
    final denom = totalBytes <= 0 ? 1 : totalBytes;

    final segments = <(String, int, Color)>[
      ('手簿草稿', draftMem.activeBytes + draftMem.snapshotBytes, const Color(0xFFF59E0B)),
      ('控制点库', cpBytes, const Color(0xFF10B981)),
      ('已归档手簿', draftMem.archivedBytes, const Color(0xFF3B82F6)),
      ('历史与缓存', histBytes, scheme.outline)
    ];

    final archivedIds = drafts?.archivedIds ?? const <String>[];
    final history = settings.exportHistory;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // 1. Segmented Device Storage Bar
      Row(children: [
        Expanded(
            child: Text('${context.tr('本地存储占用')} ${formatStorageBytes(totalBytes)}',
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis)),
        if (Platform.isWindows)
          TextButton.icon(
              key: const ValueKey('storage-open-folder-btn'),
              onPressed: () => _openLocalFolder(context, _localDataDirHint()),
              icon: const Icon(Icons.folder_open_outlined, size: 15),
              label: Text(context.tr('浏览'), style: const TextStyle(fontSize: 12)))
      ]),
      const SizedBox(height: 8),
      ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
              height: 10,
              child: Row(children: [
                for (final seg in segments)
                  if (seg.$2 > 0) Expanded(flex: (seg.$2 * 1000 ~/ denom).clamp(1, 1000), child: Container(color: seg.$3)),
                if (totalBytes == 0) Expanded(child: Container(color: scheme.surfaceContainerHighest))
              ]))),
      const SizedBox(height: 8),
      Wrap(spacing: 12, runSpacing: 6, children: [
        for (final seg in segments)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(color: seg.$3, shape: BoxShape.circle)),
            const SizedBox(width: 5),
            Flexible(
                child: Text('${context.tr(seg.$1)} ${formatStorageBytes(seg.$2)}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)))
          ])
      ]),
      const SizedBox(height: Insets.m),
      const Divider(height: 1),
      // 2. Archive & Full Workspace Backup
      ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(context.tr('归档全部活跃手簿'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
          subtitle: Text(context.tr('当前活跃 {active} 份 · 已归档 {archived} 份', {'active': '${drafts?.savedCount ?? 0}', 'archived': '${archivedIds.length}'}),
              style: const TextStyle(fontSize: 11.5)),
          trailing: OutlinedButton(
              key: const ValueKey('storage-archive-all-btn'),
              onPressed: (drafts?.savedCount ?? 0) == 0
                  ? null
                  : () async {
                      final n = await drafts!.archiveAll();
                      if (context.mounted) SurveyToast.success(context, '已归档 $n 份手簿草稿');
                    },
              child: Text(context.tr('全部归档'), style: const TextStyle(fontSize: 12)))),
      if (archivedIds.isNotEmpty) ...[
        Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(10)),
            child: Column(children: [
              for (final id in archivedIds.take(6))
                Row(children: [
                  const Icon(Icons.archive_outlined, size: 15),
                  const SizedBox(width: 8),
                  Expanded(child: Text(toolById(id)?.title ?? id, style: const TextStyle(fontSize: 12.5), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  TextButton(
                      onPressed: () async {
                        await drafts!.restoreArchived(id);
                        if (context.mounted) SurveyToast.success(context, '已恢复手簿');
                      },
                      child: Text(context.tr('恢复'), style: const TextStyle(fontSize: 12))),
                  IconButton(iconSize: 16, visualDensity: VisualDensity.compact, onPressed: () => drafts!.deleteArchived(id), icon: Icon(Icons.delete_outline, color: scheme.error))
                ])
            ])),
        const SizedBox(height: Insets.s)
      ],
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(context.tr('全量工程备份与恢复'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
            subtitle: Text(context.tr('一键打包/恢复控制点库、手簿草稿、归档、外观与测绘员档案 (.sgtbackup.json)'), style: const TextStyle(fontSize: 11.5))),
        Wrap(spacing: 8, runSpacing: 6, children: [
          OutlinedButton(
              key: const ValueKey('storage-backup-export-btn'), onPressed: () => _exportFullBackup(context), child: Text(context.tr('导出备份'), style: const TextStyle(fontSize: 12))),
          OutlinedButton(
              key: const ValueKey('storage-backup-import-btn'), onPressed: () => _importFullBackup(context), child: Text(context.tr('恢复备份'), style: const TextStyle(fontSize: 12)))
        ]),
        const SizedBox(height: Insets.xs)
      ]),
      const Divider(height: 1),
      // 3. Export Path & Export History
      ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(context.tr('默认导出位置'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
          subtitle: Text(settings.defaultExportDir.isEmpty ? context.tr('系统默认下载/文档文件夹') : settings.defaultExportDir,
              style: const TextStyle(fontSize: 11.5), maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: OutlinedButton(
              key: const ValueKey('export-dir-change-btn'),
              onPressed: () => _editExportDir(context, settings),
              child: Text(context.tr('更改'), style: const TextStyle(fontSize: 12)))),
      SwitchListTile.adaptive(
          key: const ValueKey('export-ask-before-save'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: settings.askBeforeExport,
          onChanged: (v) => unawaited(settings.setAskBeforeExport(v)),
          title: Text(context.tr('导出前询问保存位置'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
          subtitle: Text(context.tr('每次导出 Excel / CSV / DXF 前弹出保存路径对话框'), style: const TextStyle(fontSize: 11.5))),
      ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text('${context.tr('导出历史记录')} (${history.length})', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
          subtitle: Text(context.tr('查看、定位或清理近期导出的成果报表'), style: const TextStyle(fontSize: 11.5)),
          trailing: history.isEmpty
              ? null
              : TextButton(onPressed: () => unawaited(settings.clearExportHistory()), child: Text(context.tr('清空记录'), style: const TextStyle(fontSize: 12)))),
      if (history.isNotEmpty)
        Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(10)),
            child: Column(children: [
              for (var i = 0; i < history.length && i < 6; i++)
                Row(children: [
                  const Icon(Icons.description_outlined, size: 15),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(history[i].fileName, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500), maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text('${history[i].toolTitle} · ${formatStorageBytes(history[i].bytes)}', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant))
                  ])),
                  if (Platform.isWindows)
                    IconButton(
                        iconSize: 16,
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _openLocalFolder(context, File(history[i].path).parent.path),
                        icon: const Icon(Icons.folder_open_outlined)),
                  IconButton(
                      iconSize: 16,
                      visualDensity: VisualDensity.compact,
                      onPressed: () => unawaited(settings.removeExportHistoryAt(i)),
                      icon: Icon(Icons.close, color: scheme.onSurfaceVariant))
                ])
            ]))
    ]);
  }
}
