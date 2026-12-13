import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 已保存的草稿版本快照（用于「平差前 / 复测版」对比与一键回退）。
class DraftSnapshot {
  const DraftSnapshot({required this.id, required this.label, required this.createdAt, required this.fields});

  final String id;
  final String label;
  final DateTime createdAt;
  final Map<String, String> fields;

  Map<String, dynamic> toJson() => <String, dynamic>{'id': id, 'label': label, 'createdAt': createdAt.toIso8601String(), 'fields': fields};

  static DraftSnapshot? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString();
    final label = raw['label']?.toString();
    final createdRaw = raw['createdAt']?.toString();
    final createdAt = createdRaw == null ? null : DateTime.tryParse(createdRaw);
    final fieldsRaw = raw['fields'];
    if (id == null || id.isEmpty || label == null || createdAt == null || fieldsRaw is! Map) {
      return null;
    }
    return DraftSnapshot(
        id: id,
        label: label,
        createdAt: createdAt,
        fields: Map<String, String>.unmodifiable(<String, String>{for (final e in fieldsRaw.entries) e.key.toString(): e.value.toString()}));
  }
}

/// 计算页的输入草稿：输入即落盘（防抖 400ms），重开页面自动回填。
///
/// 存储结构：`draft.<pageId>` = JSON 字符串（字段名 → 文本）。
/// 之所以存文本而不是数值：用户可能正停在 `123.45`、`123.4` 甚至 `-` 这半截，
/// 回填时要原样还给他，而不是被解析成 123.4 再格式化回去。
class DraftStore extends ChangeNotifier {
  DraftStore();

  static const Duration debounce = Duration(milliseconds: 400);
  static const String _prefix = 'draft.';
  static const String _stampPrefix = 'draft_at.';
  static const String _projectPrefix = 'draft_project.';
  static const String _snapshotPrefix = 'draft_snapshots.';
  static const String _namePrefix = 'draft_name.';
  static const String _pinPrefix = 'draft_pinned.';
  static const String _archivePrefix = 'draft_archived.';

  final Map<String, Map<String, String>> _cache = {};
  final Map<String, Map<String, String>> _archived = {};
  final Map<String, DateTime> _archivedAt = {};
  final Map<String, DateTime> _savedAt = {};
  final Map<String, String> _projects = {};
  final Map<String, String> _names = {};
  final Set<String> _pinned = {};
  final Map<String, List<DraftSnapshot>> _snapshots = {};
  final Map<String, int> _restoreRevisions = {};
  final Map<String, Timer> _timers = {};
  bool _loaded = false;
  Future<void> _writes = Future<void>.value();

  bool get loaded => _loaded;

  /// 启动时把已存草稿全部读进内存（数量很小，一次读完成本可以忽略）。
  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    for (final key in p.getKeys()) {
      if (key.startsWith(_prefix)) {
        final pageId = key.substring(_prefix.length);
        final raw = p.getString(key);
        if (raw == null) continue;
        try {
          final map = json.decode(raw);
          if (map is Map) {
            _cache[pageId] = {for (final e in map.entries) e.key.toString(): e.value.toString()};
          }
        } catch (_) {
          // 坏数据直接忽略，不要因为一条脏草稿让整页打不开。
        }
        final stamp = p.getString('$_stampPrefix$pageId');
        final parsed = stamp == null ? null : DateTime.tryParse(stamp);
        if (parsed != null) _savedAt[pageId] = parsed;
        final proj = p.getString('$_projectPrefix$pageId');
        if (proj != null && proj.isNotEmpty) _projects[pageId] = proj;
      } else if (key.startsWith(_namePrefix)) {
        final title = p.getString(key);
        if (title != null && title.isNotEmpty) {
          _names[key.substring(_namePrefix.length)] = title;
        }
      } else if (key.startsWith(_pinPrefix)) {
        if (p.getBool(key) == true) {
          _pinned.add(key.substring(_pinPrefix.length));
        }
      } else if (key.startsWith(_snapshotPrefix)) {
        final pageId = key.substring(_snapshotPrefix.length);
        final raw = p.getString(key);
        if (raw == null) continue;
        try {
          final decoded = json.decode(raw);
          if (decoded is List) {
            final list = <DraftSnapshot>[];
            for (final item in decoded) {
              final snap = DraftSnapshot.fromJson(item);
              if (snap != null) list.add(snap);
            }
            if (list.isNotEmpty) _snapshots[pageId] = list;
          }
        } catch (_) {
          // 忽略损坏的快照列表。
        }
      } else if (key.startsWith(_archivePrefix)) {
        final pageId = key.substring(_archivePrefix.length);
        final raw = p.getString(key);
        if (raw == null) continue;
        try {
          final decoded = json.decode(raw);
          if (decoded is Map) {
            final fieldsRaw = decoded['fields'];
            if (fieldsRaw is Map) {
              _archived[pageId] = {for (final e in fieldsRaw.entries) e.key.toString(): e.value.toString()};
            }
            final at = DateTime.tryParse(decoded['archivedAt']?.toString() ?? '');
            if (at != null) _archivedAt[pageId] = at;
          }
        } catch (_) {}
      }
    }
    _loaded = true;
    notifyListeners();
  }

  /// 读取某页草稿（没有则空表）。
  Map<String, String> read(String pageId) => Map.unmodifiable(_cache[pageId] ?? const <String, String>{});

  String? value(String pageId, String field) => _cache[pageId]?[field];

  DateTime? savedAt(String pageId) => _savedAt[pageId];

  int restoreRevision(String pageId) => _restoreRevisions[pageId] ?? 0;

  /// 读取某页已保存的版本快照列表（按时间倒序）。
  List<DraftSnapshot> snapshotsOf(String pageId) => List.unmodifiable(_snapshots[pageId] ?? const <DraftSnapshot>[]);

  /// 保存当前草稿为命名快照并持久化到 SharedPreferences。
  Future<DraftSnapshot> saveSnapshot(String pageId, String label) async {
    await flushPage(pageId, notify: false);
    final now = DateTime.now();
    final trimmed = label.trim();
    final snapshot = DraftSnapshot(
        id: '${now.microsecondsSinceEpoch}',
        label: trimmed.isEmpty ? 'Snapshot' : trimmed,
        createdAt: now,
        fields: Map<String, String>.unmodifiable(Map<String, String>.from(_cache[pageId] ?? const <String, String>{})));
    final list = _snapshots.putIfAbsent(pageId, () => <DraftSnapshot>[]);
    list.insert(0, snapshot);
    notifyListeners();
    await _persistSnapshots(pageId);
    return snapshot;
  }

  /// 删除指定版本快照。
  Future<void> deleteSnapshot(String pageId, String snapshotId) async {
    final list = _snapshots[pageId];
    if (list == null) return;
    final before = list.length;
    list.removeWhere((s) => s.id == snapshotId);
    if (list.length == before) return;
    if (list.isEmpty) _snapshots.remove(pageId);
    notifyListeners();
    await _persistSnapshots(pageId);
  }

  /// 恢复指定版本快照到当前草稿并立即落盘。
  Future<bool> restoreSnapshot(String pageId, String snapshotId) async {
    final list = _snapshots[pageId];
    if (list == null) return false;
    DraftSnapshot? target;
    for (final s in list) {
      if (s.id == snapshotId) {
        target = s;
        break;
      }
    }
    if (target == null) return false;
    _timers.remove(pageId)?.cancel();
    _cache[pageId] = Map<String, String>.from(target.fields);
    _restoreRevisions[pageId] = (_restoreRevisions[pageId] ?? 0) + 1;
    await _flush(pageId, notify: true);
    return true;
  }

  /// 外部流程（如智能导入）直接写入目标页草稿并触发页面立即回填刷新。
  Future<void> applyExternalFields(String pageId, Map<String, String> fields, {bool replace = false}) async {
    _timers.remove(pageId)?.cancel();
    if (replace) {
      _cache[pageId] = Map<String, String>.from(fields);
    } else {
      final map = _cache.putIfAbsent(pageId, () => <String, String>{});
      map.addAll(fields);
    }
    _restoreRevisions[pageId] = (_restoreRevisions[pageId] ?? 0) + 1;
    await _flush(pageId, notify: true);
  }

  Future<void> _persistSnapshots(String pageId) async {
    final list = _snapshots[pageId];
    if (list == null || list.isEmpty) {
      await _enqueue((p) => p.remove('$_snapshotPrefix$pageId'));
      return;
    }
    final encoded = json.encode([for (final s in list) s.toJson()]);
    await _enqueue((p) => p.setString('$_snapshotPrefix$pageId', encoded));
  }

  String? projectOf(String pageId) => _projects[pageId];

  List<String> get projects {
    final set = <String>{
      for (final p in _projects.values)
        if (p.trim().isNotEmpty) p.trim()
    };
    final list = set.toList()..sort();
    return list;
  }

  Future<void> setProject(String pageId, String? project) async {
    final trimmed = project?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      if (_projects.remove(pageId) == null) return;
      notifyListeners();
      await _enqueue((p) => p.remove('$_projectPrefix$pageId'));
      return;
    }
    if (_projects[pageId] == trimmed) return;
    _projects[pageId] = trimmed;
    notifyListeners();
    await _enqueue((p) => p.setString('$_projectPrefix$pageId', trimmed));
  }

  List<String> idsInProject(String? project) {
    if (project == null || project.trim().isEmpty) {
      return recentIds.where((id) => !_projects.containsKey(id)).toList();
    }
    final target = project.trim();
    return recentIds.where((id) => _projects[id] == target).toList();
  }

  /// 当前已保存草稿的页面数量。
  int get savedCount => recentIds.length;
  String? displayName(String id) => _names[id] ?? _cache[id]?['_title'];
  bool isPinned(String id) => _pinned.contains(id);

  Future<void> rename(String id, String title) async {
    final value = title.trim();
    if (!_cache.containsKey(id) || value.isEmpty) return;
    _names[id] = value;
    notifyListeners();
    await _enqueue((p) => p.setString('$_namePrefix$id', value));
  }

  Future<void> togglePinned(String id) async {
    if (!_cache.containsKey(id)) return;
    final pin = !_pinned.remove(id);
    if (pin) _pinned.add(id);
    notifyListeners();
    await _enqueue((p) => p.setBool('$_pinPrefix$id', pin));
  }

  List<String> get recentIds {
    final ids = _cache.keys.where((id) => !id.startsWith('_')).toList();
    ids.sort((a, b) {
      final first = _savedAt[a]?.millisecondsSinceEpoch ?? 0;
      final second = _savedAt[b]?.millisecondsSinceEpoch ?? 0;
      return second != first ? second.compareTo(first) : a.compareTo(b);
    });
    return ids;
  }

  Future<String> createLevelRoute(String title) async {
    var stamp = DateTime.now().microsecondsSinceEpoch;
    while (_cache.containsKey('leveling4/$stamp')) {
      stamp++;
    }
    final id = 'leveling4/$stamp';
    putAll(id, {'_title': title, 'rowCount': '1'});
    await flushPage(id);
    return id;
  }

  /// 写入单个字段：内存立即生效，落盘走防抖。
  void put(String pageId, String field, String value) {
    final map = _cache.putIfAbsent(pageId, () => <String, String>{});
    if (map[field] == value) return;
    map[field] = value;
    _schedule(pageId);
  }

  /// 批量写入（页面初次回填或整体替换时用）。
  void putAll(String pageId, Map<String, String> values) {
    final map = _cache.putIfAbsent(pageId, () => <String, String>{});
    var changed = false;
    for (final e in values.entries) {
      if (map[e.key] != e.value) {
        map[e.key] = e.value;
        changed = true;
      }
    }
    if (changed) _schedule(pageId);
  }

  Future<void> clear(String pageId) async {
    await _removeDraft(pageId);
  }

  Future<void> delete(String pageId) async {
    _snapshots.remove(pageId);
    await _removeDraft(pageId, includeSnapshots: true);
  }

  Future<void> _removeDraft(String pageId, {bool includeSnapshots = false}) async {
    _timers.remove(pageId)?.cancel();
    _cache.remove(pageId);
    _savedAt.remove(pageId);
    _projects.remove(pageId);
    _names.remove(pageId);
    _pinned.remove(pageId);
    notifyListeners();
    await _enqueue((p) async {
      await p.remove('$_prefix$pageId');
      await p.remove('$_stampPrefix$pageId');
      await p.remove('$_projectPrefix$pageId');
      await p.remove('$_namePrefix$pageId');
      await p.remove('$_pinPrefix$pageId');
      if (includeSnapshots) await p.remove('$_snapshotPrefix$pageId');
    });
  }

  /// 清空全部工具页的本地草稿并取消待定防抖。
  Future<void> clearAll() async {
    final ids = recentIds;
    for (final id in ids) {
      _timers.remove(id)?.cancel();
      _cache.remove(id);
      _savedAt.remove(id);
      _projects.remove(id);
      _names.remove(id);
      _pinned.remove(id);
    }
    notifyListeners();
    await _enqueue((p) async {
      for (final id in ids) {
        await p.remove('$_prefix$id');
        await p.remove('$_stampPrefix$id');
        await p.remove('$_projectPrefix$id');
        await p.remove('$_namePrefix$id');
        await p.remove('$_pinPrefix$id');
      }
    });
  }

  List<String> get archivedIds {
    final ids = _archived.keys.toList();
    ids.sort((a, b) => (_archivedAt[b] ?? DateTime(0)).compareTo(_archivedAt[a] ?? DateTime(0)));
    return ids;
  }

  int get archivedCount => _archived.length;
  DateTime? archivedAt(String pageId) => _archivedAt[pageId];
  Map<String, String> readArchived(String pageId) => Map.unmodifiable(_archived[pageId] ?? const {});

  /// 将活跃手簿移入已归档区（非破坏性，支持日后一键恢复）。
  Future<void> archiveDraft(String pageId) async {
    await flushPage(pageId, notify: false);
    final data = _cache[pageId];
    if (data == null || data.isEmpty) return;
    final now = DateTime.now();
    _archived[pageId] = Map<String, String>.of(data);
    _archivedAt[pageId] = now;
    _cache.remove(pageId);
    _savedAt.remove(pageId);
    _pinned.remove(pageId);
    notifyListeners();
    final payload = json.encode({'archivedAt': now.toIso8601String(), 'fields': _archived[pageId]});
    await _enqueue((p) async {
      await p.setString('$_archivePrefix$pageId', payload);
      await p.remove('$_prefix$pageId');
      await p.remove('$_stampPrefix$pageId');
      await p.remove('$_pinPrefix$pageId');
    });
  }

  /// 一键归档全部活跃手簿草稿。
  Future<int> archiveAll() async {
    final ids = _cache.keys.where((id) => (_cache[id]?.isNotEmpty ?? false)).toList();
    for (final id in ids) {
      await archiveDraft(id);
    }
    return ids.length;
  }

  /// 从已归档区恢复手簿至活跃区。
  Future<void> restoreArchived(String pageId) async {
    final data = _archived.remove(pageId);
    _archivedAt.remove(pageId);
    if (data == null) return;
    final now = DateTime.now();
    _cache[pageId] = Map<String, String>.of(data);
    _savedAt[pageId] = now;
    _restoreRevisions[pageId] = (_restoreRevisions[pageId] ?? 0) + 1;
    notifyListeners();
    final payload = json.encode(data);
    await _enqueue((p) async {
      await p.remove('$_archivePrefix$pageId');
      await p.setString('$_prefix$pageId', payload);
      await p.setString('$_stampPrefix$pageId', now.toIso8601String());
    });
  }

  /// 彻底删除一条已归档手簿。
  Future<void> deleteArchived(String pageId) async {
    if (_archived.remove(pageId) == null) return;
    _archivedAt.remove(pageId);
    notifyListeners();
    await _enqueue((p) => p.remove('$_archivePrefix$pageId'));
  }

  /// 估算草稿、归档与快照本地存储占用（字节）。
  ({int activeBytes, int archivedBytes, int snapshotBytes}) estimateStorageBytes() {
    var active = 0;
    for (final e in _cache.values) {
      active += utf8.encode(json.encode(e)).length;
    }
    var archived = 0;
    for (final e in _archived.values) {
      archived += utf8.encode(json.encode(e)).length;
    }
    var snaps = 0;
    for (final list in _snapshots.values) {
      snaps += utf8.encode(json.encode(list.map((s) => s.toJson()).toList())).length;
    }
    return (activeBytes: active, archivedBytes: archived, snapshotBytes: snaps);
  }

  /// 导出全量草稿与归档备份 Map（供 `.sgtbackup.json` 工程包使用）。
  Map<String, dynamic> exportBackupData() => <String, dynamic>{
        'active': {for (final e in _cache.entries) e.key: Map<String, String>.of(e.value)},
        'archived': {
          for (final e in _archived.entries) e.key: {'archivedAt': (_archivedAt[e.key] ?? DateTime.now()).toIso8601String(), 'fields': Map<String, String>.of(e.value)}
        },
        'names': Map<String, String>.of(_names),
        'projects': Map<String, String>.of(_projects)
      };

  /// 从 `.sgtbackup.json` 恢复全量草稿与归档。
  Future<int> importBackupData(Map<String, dynamic> data) async {
    var restored = 0;
    final activeRaw = data['active'];
    if (activeRaw is Map) {
      for (final e in activeRaw.entries) {
        if (e.value is Map) {
          final id = e.key.toString();
          final fields = {for (final f in (e.value as Map).entries) f.key.toString(): f.value.toString()};
          _cache[id] = fields;
          _savedAt[id] = DateTime.now();
          _restoreRevisions[id] = (_restoreRevisions[id] ?? 0) + 1;
          restored++;
          final payload = json.encode(fields);
          await _enqueue((p) async {
            await p.setString('$_prefix$id', payload);
            await p.setString('$_stampPrefix$id', DateTime.now().toIso8601String());
          });
        }
      }
    }
    final archivedRaw = data['archived'];
    if (archivedRaw is Map) {
      for (final e in archivedRaw.entries) {
        if (e.value is Map) {
          final id = e.key.toString();
          final inner = e.value as Map;
          final fieldsRaw = inner['fields'];
          if (fieldsRaw is Map) {
            final fields = {for (final f in fieldsRaw.entries) f.key.toString(): f.value.toString()};
            final at = DateTime.tryParse(inner['archivedAt']?.toString() ?? '') ?? DateTime.now();
            _archived[id] = fields;
            _archivedAt[id] = at;
            restored++;
            final payload = json.encode({'archivedAt': at.toIso8601String(), 'fields': fields});
            await _enqueue((p) => p.setString('$_archivePrefix$id', payload));
          }
        }
      }
    }
    notifyListeners();
    return restored;
  }

  Future<void> _enqueue(Future<void> Function(SharedPreferences) write) {
    final pending = _writes.then((_) async => write(await SharedPreferences.getInstance()));
    // Allow later saves to proceed if a particular preferences operation fails.
    _writes = pending.catchError((Object _) {});
    return pending;
  }

  void _schedule(String pageId) {
    _timers[pageId]?.cancel();
    _timers[pageId] = Timer(debounce, () => _flush(pageId));
  }

  Future<void> _flush(String pageId, {bool notify = true}) async {
    _timers.remove(pageId);
    final map = _cache[pageId];
    if (map == null) return;
    final now = DateTime.now();
    _savedAt[pageId] = now;
    if (notify) notifyListeners();
    final payload = json.encode(map);
    await _enqueue((p) async {
      await p.setString('$_prefix$pageId', payload);
      await p.setString('$_stampPrefix$pageId', now.toIso8601String());
    });
  }

  /// 立刻落盘某一页并取消它的待定防抖定时器。
  ///
  /// 只有防抖定时器确实仍在等待（说明本页有未落盘的改动）时才写入，
  /// 避免无改动退出页面也重写磁盘或刷新时间戳；[notify] 在 `dispose()` 里传 false。
  Future<void> flushPage(String pageId, {bool notify = true}) async {
    final timer = _timers.remove(pageId);
    if (timer == null) return;
    timer.cancel();
    if (_cache.containsKey(pageId)) {
      await _flush(pageId, notify: notify);
    }
  }

  /// 只取消定时器、不落盘。
  void cancelPending(String pageId) {
    _timers.remove(pageId)?.cancel();
  }

  /// 立刻落盘（切后台、导出前都该调一次）。
  Future<void> flushAll() async {
    final ids = _timers.keys.toList();
    for (final id in ids) {
      _timers.remove(id)?.cancel();
      await _flush(id);
    }
  }

  @override
  void dispose() {
    for (final t in _timers.values) {
      t.cancel();
    }
    super.dispose();
  }
}

/// 把 [DraftStore] 注入 widget 树。
class DraftScope extends InheritedNotifier<DraftStore> {
  const DraftScope({super.key, required DraftStore store, required super.child}) : super(notifier: store);

  static DraftStore of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<DraftScope>();
    assert(scope != null, 'DraftScope 未挂载');
    return scope!.notifier!;
  }

  /// 可选订阅：未挂载 [DraftScope] 时返回 null。
  static DraftStore? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<DraftScope>()?.notifier;

  /// 不订阅变更（回调 / initState 里用）。
  static DraftStore read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<DraftScope>();
    assert(scope != null, 'DraftScope 未挂载');
    return scope!.notifier!;
  }

  /// 可选不订阅读取：未挂载 [DraftScope] 时返回 null。
  static DraftStore? maybeRead(BuildContext context) => context.getInheritedWidgetOfExactType<DraftScope>()?.notifier;
}
