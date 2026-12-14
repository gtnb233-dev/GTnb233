part of 'data_intelligence_page.dart';

const _ids = {'点号', '前点', '监测点', '序号', '行号'};
String _reason(SurveyDataRecord r, bool zh) => r.issues.map((s) => zh ? s : StudioText.english(s)).join(' / ');

extension _StudioWorkspace on _DataIntelligencePageState {
  Widget _workspace(SurveyDataAnalysisReport report, List<SurveyDataRecord> active) {
    final busy = _pending || _filtering;
    final zh = _isZh(context);
    final cs = Theme.of(context).colorScheme;
    final rows = active.skip(_offset).take(200).toList();
    final selected = _selected == null ? null : rows.where((r) => r.rowIndex == _selected).firstOrNull;
    final columns = report.columns.where((k) => !_ids.contains(k)).toList();
    final points = <PlotPoint>[
      for (final r in rows)
        if (r.coordinate case final p?)
          PlotPoint(
              x: p.x,
              y: p.y,
              label: r.id,
              emphasis: _selected == r.rowIndex,
              draggable: false,
              color: r.verdict == DataVerdict.pass ? null : cs.error)
    ];
    Widget command(IconData icon, String label, VoidCallback? action) => IconButton(onPressed: action, tooltip: label, icon: Icon(icon, size: 19));
    Widget chip(String text, bool on, VoidCallback change) =>
        ChoiceChip(label: Text(text), selected: on, showCheckmark: false, onSelected: (_) => _filterChange(change));
    Widget card(List<Widget> items) => SurfaceCard(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: items));
    Widget source() => card([
          Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, runSpacing: 6, children: [
            FilledButton.tonalIcon(onPressed: _importDataFile, icon: const Icon(Icons.file_open_outlined, size: 18), label: Text(t('导入', 'Import'))),
            OutlinedButton.icon(
                onPressed: _ocrBusy ? null : _pickImageForOcr,
                icon: const Icon(Icons.document_scanner_outlined, size: 18),
                label: Text(t('识图', 'OCR'))),
            if (!busy && _inputCtrl.text.trim().isNotEmpty) command(Icons.view_column_outlined, t('坐标列映射', 'Map coordinate columns'), _mapPoints),
            command(Icons.history, t('本地快照', 'Local snapshots'), _history),
            command(Icons.save_outlined, t('保存工程 .sgt', 'Save .sgt'), _inputCtrl.text.isEmpty ? null : _saveProject),
            command(Icons.undo, t('撤销', 'Undo'), undoDraft),
            command(Icons.redo, t('重做', 'Redo'), redoDraft),
            if (report.totalCount > 0)
              command(Icons.content_copy, t('复制当前页', 'Copy visible page'),
                  () => Clipboard.setData(ClipboardData(text: rows.map((r) => r.rawLine).join('\n')))),
            if (!busy && report.totalCount > 0)
              FilledButton.icon(onPressed: _exportStudio, icon: const Icon(Icons.ios_share, size: 18), label: Text(t('导出 Excel', 'Export XLSX'))),
          ]),
          if (busy || _ocrBusy) const LinearProgressIndicator(),
          if (_analysisError != null) Text(t('解析失败，请检查格式', 'Check input format'), style: TextStyle(color: cs.error)),
          const SizedBox(height: 10),
          if(_legacyArchive)
            Text(t('旧版把工程包读成了文本，请重新导入原始 .sgt 或 .xlsx 文件。','Reopen the original .sgt or .xlsx file to recover this legacy import.'))
          else if (_inputCtrl.text.length < 32768)
            TextField(
                controller: _inputCtrl,
                minLines: 2,
                maxLines: 4,
                style: const TextStyle(fontFamily: 'JetBrains Mono', fontSize: 13),
                onChanged: (_) {
                  _accepted.clear();
                  _excluded.clear();
                  _scope = 'all';
                  _applyFilters();
                  saveDraftOptions();
                },
                decoration: InputDecoration(hintText: t('粘贴测量记录', 'Paste observations'), border: const OutlineInputBorder()))
          else
            Text('${_source.isEmpty ? '' : '$_source · '}${_inputCtrl.text.length} ${t('字符', 'characters')}'),
          if (report.totalCount == 0 && !busy) Padding(padding: const EdgeInsets.only(top: 12), child: Text(t('载入示例', 'Load example'))),
          if (report.totalCount == 0 && !busy)
            Wrap(spacing: 6, children: [
              for (final e in {
                'leveling4': t('四等水准', 'Leveling'),
                'cass': 'CASS .dat',
                'settlement': t('沉降监测', 'Settlement'),
                'gnss': 'GNSS',
                'traverse': t('导线观测', 'Traverse')
              }.entries)
                ActionChip(label: Text(e.value), onPressed: () => _loadSample(e.key))
            ]),
        ]);
    Widget inspector() => card([
          Row(children: [
            Expanded(child: Text(selected?.id ?? t('检核与分组', 'Inspection'), style: Theme.of(context).textTheme.titleMedium)),
            if (selected != null) command(Icons.edit_outlined, t('修改原始行', 'Edit row'), () => _editRow(selected)),
          ]),
          if (selected != null) ...[
            SelectableText('#${selected.rowIndex}   ${selected.rawLine}'),
            if (selected.issues.isNotEmpty) Text(_reason(selected, zh), style: TextStyle(color: cs.error)),
            Wrap(spacing: 6, children: [
              chip(t('采用', 'Accept'), _accepted.contains(selected.rowIndex), () {
                _excluded.remove(selected.rowIndex);
                if (!_accepted.add(selected.rowIndex)) _accepted.remove(selected.rowIndex);
              }),
              chip(t('排除', 'Exclude'), _excluded.contains(selected.rowIndex), () {
                _accepted.remove(selected.rowIndex);
                if (!_excluded.add(selected.rowIndex)) _excluded.remove(selected.rowIndex);
              }),
            ]),
            for (final e in selected.values.entries)
              Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(children: [
                    Expanded(child: Text(zh ? e.key : StudioText.english(e.key))),
                    Flexible(child: SelectableText(e.value, style: const TextStyle(fontFamily: 'JetBrains Mono')))
                  ])),
          ] else ...[
            Text(t('匹配 ${active.length} / ${report.totalCount} 条', '${active.length} / ${report.totalCount} rows')),
            Text(t('已采用 ${_accepted.length} · 已排除 ${_excluded.length}', '${_accepted.length} accepted · ${_excluded.length} excluded')),
          ],
          if (report.kind == SurveyDatasetKind.settlementMonitor) ...[
            TextButton(
                onPressed: () async {
                  final value = await _edit(t('累计限值 (mm) / 日速率 (mm/d)', 'Total (mm) / rate (mm/d)'), '$_settlement / $_rate');
                  if (value == null || !mounted) return;
                  final limits = value.split('/').map((s) => double.tryParse(s.trim())).toList();
                  if (limits.length != 2 || limits.any((v) => v == null || !v.isFinite || v <= 0)) {
                    SurveyToast.error(context, t('请输入两个正数', 'Enter two positive numbers'));
                    return;
                  }
                  _settlement = limits.first!;
                  _rate = limits.last!;
                  _accepted.clear();
                  _schedule(force: true);
                  saveDraftOptions();
                },
                child: Text('${t('项目限值', 'Project limits')} · $_settlement mm / $_rate mm/d'))
          ],
          if (report.kind == SurveyDatasetKind.levelingOptical) ...[
            const SizedBox(height: 8),
            Text(t('单站视距差限差', 'Station sight difference')),
            Wrap(spacing: 6, children: [
              for (final lim in [5, 3])
                ChoiceChip(
                    label: Text('$lim m'),
                    selected: _limit == lim,
                    onSelected: (_) {
                      _limit = lim;
                      _accepted.clear();
                      _schedule(force: true);
                      saveDraftOptions();
                    })
            ]),
          ],
          const Divider(),
          Text(t('按分组查看', 'Group')),
          if (report.groupStats.length > 120)
            TextButton(
                onPressed: () async {
                  final v = await _edit(t('分组名 · 留空查看全部', 'Group · blank for all'), _groupFilter ?? '');
                  if (v != null && mounted) _filterChange(() => _groupFilter = v.isEmpty ? null : v);
                },
                child: Text(_groupFilter ?? t('全部分组', 'All groups')))
          else
            DropdownButton<String>(
                isExpanded: true,
                value: report.groups.contains(_groupFilter) ? _groupFilter : null,
                hint: Text(t('全部分组', 'All groups')),
                items: [
                  DropdownMenuItem(value: '', child: Text(t('全部分组', 'All groups'))),
                  for (final g in report.groupStats)
                    DropdownMenuItem(
                        value: g.group,
                        child: Text('${zh ? g.group : StudioText.english(g.group, raw: true)} (${g.total})', overflow: TextOverflow.ellipsis))
                ],
                onChanged: (v) => _filterChange(() => _groupFilter = v == '' ? null : v)),
          if (points.isNotEmpty) ...[
            SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero, title: const Text('LivePlot'), value: _showPlot, onChanged: (v) => _refresh(() => _showPlot = v)),
            if (_showPlot)
              RepaintBoundary(
                  child: LivePlot(
                      points: points,
                      surveyNorthUp: true,
                      height: 216,
                      showToolbar: false,
                      onTap: (p) {
                        final i = points.indexOf(p);
                        if (i >= 0) _refresh(() => _selected = rows.where((r) => r.coordinate != null).elementAt(i).rowIndex);
                      })),
            Text(t('当前页点位 · ${points.length}', 'Current page · ${points.length}')),
          ],
        ]);
    Widget grid(double width) => card([
          Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(zh ? report.kind.zhLabel : report.kind.enLabel, style: Theme.of(context).textTheme.titleMedium),
            Text('${(report.confidence * 100).round()}%', style: TextStyle(color: cs.onSurfaceVariant)),
            PopupMenuButton<SurveyDatasetKind>(
                tooltip: t('指定识别类型', 'Choose format'),
                onSelected: (k) {
                  _forceKind = k;
                  _accepted.clear();
                  _schedule(force: true);
                  saveDraftOptions();
                },
                itemBuilder: (_) => [for (final k in SurveyDatasetKind.values) PopupMenuItem(value: k, child: Text(zh ? k.zhLabel : k.enLabel))]),
            if (_forceKind != null)
              TextButton(
                  onPressed: () {
                    _forceKind = null;
                    _schedule(force: true);
                    saveDraftOptions();
                  },
                  child: Text(t('自动', 'Auto'))),
          ]),
          Wrap(spacing: 6, children: [
            chip(t('全部 ${report.totalCount}', 'All ${report.totalCount}'), _verdictFilter == null, () => _verdictFilter = null),
            for (final v in DataVerdict.values)
              chip('${zh ? v.zhLabel : v.enLabel} ${[report.passCount, report.warnCount, report.failCount][v.index]}', _verdictFilter == v,
                  () => _verdictFilter = v)
          ]),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
                child: TextField(
                    controller: _queryCtrl,
                    focusNode: _findFocus,
                    decoration: InputDecoration(
                        isDense: true,
                        hintText: t('查找点号、数值、异常', 'Search rows'),
                        prefixIcon: const Icon(Icons.search, size: 18),
                        suffixIcon: _queryCtrl.text.isEmpty ? null : IconButton(icon: const Icon(Icons.clear), onPressed: _queryCtrl.clear)))),
            command(Icons.tune, t('筛选与排序', 'Filter and sort'), _filters),
            command(_showGrid ? Icons.view_list_outlined : Icons.table_rows_outlined, t('切换视图', 'Switch view'),
                () => _refresh(() => _showGrid = !_showGrid)),
            if (points.isNotEmpty) command(Icons.transform, t('批量处理', 'Batch'), _batch),
          ]),
          const SizedBox(height: 10),
          if (active.isEmpty)
            Text(t('无匹配记录', 'No matching rows'))
          else if (_showGrid && width >= 460)
            WideTable(columns: [
              t('点号', 'ID'),
              t('判定', 'Status'),
              for (final c in columns) zh ? c : StudioText.english(c),
              t('问题', 'Issues')
            ], rows: [
              for (final r in rows)
                [
                  r.id,
                  zh ? r.verdict.zhLabel : r.verdict.enLabel,
                  for (final c in columns) c == '解状态' && !zh ? StudioText.english(r.values[c] ?? '') : r.values[c] ?? '—',
                  _reason(r, zh)
                ]
            ], highlightRows: {
              if (selected != null) rows.indexOf(selected)
            }, errorRows: {
              for (final e in rows.indexed)
                if (e.$2.verdict == DataVerdict.fail) e.$1
            }, copyable: false, onRowSelected: (i) => _refresh(() => _selected = rows[i].rowIndex))
          else
            SizedBox(
                height: math.min(390, rows.length * 82.0),
                child: ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (_, i) {
                      final r = rows[i];
                      return ListTile(
                          contentPadding: EdgeInsets.zero,
                          selected: r.rowIndex == _selected,
                          title: Text('${r.id}  ·  ${zh ? r.verdict.zhLabel : r.verdict.enLabel}'),
                          subtitle: Text(
                              r.issues.isNotEmpty
                                  ? _reason(r, zh)
                                  : columns.map((c) => '${zh ? c : StudioText.english(c)} ${r.values[c] ?? "—"}').join('   '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis),
                          onTap: () => _refresh(() => _selected = r.rowIndex),
                          trailing: command(Icons.edit_outlined, t('编辑', 'Edit'), () => _editRow(r)));
                    })),
          if (selected != null && width >= 460)
            Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                    onPressed: () => _editRow(selected), icon: const Icon(Icons.edit_outlined, size: 16), label: Text(t('编辑记录', 'Edit record')))),
          if (active.isNotEmpty)
            Row(children: [
              Expanded(child: Text('${_offset + 1}–${_offset + rows.length} / ${active.length}')),
              if (active.length > 200) ...[
                command(Icons.chevron_left, t('上一页', 'Previous'), _offset == 0 ? null : () => _refresh(() => _offset -= 200)),
                command(Icons.chevron_right, t('下一页', 'Next'), _offset + 200 >= active.length ? null : () => _refresh(() => _offset += 200))
              ]
            ]),
        ]);
    return LayoutBuilder(builder: (_, box) {
      final split = box.maxWidth >= 810;
      final side = math.min(box.maxWidth * .4, _panelWidth);
      final main = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        source(),
        if (report.totalCount > 0) ...[const SizedBox(height: 12), grid(split ? box.maxWidth - side - 16 : box.maxWidth)]
      ]);
      if (!split || report.totalCount == 0) {
        return Column(children: [
          main,
          if (report.totalCount > 0) ...[const SizedBox(height: 12), inspector()]
        ]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: main),
        MouseRegion(
            cursor: SystemMouseCursors.resizeColumn,
            child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragUpdate: (d) => _refresh(() => _panelWidth = (_panelWidth - d.delta.dx).clamp(258, box.maxWidth * .4).toDouble()),
                child: const SizedBox(width: 16, height: 370, child: VerticalDivider(indent: 12, endIndent: 12)))),
        SizedBox(width: side, child: inspector())
      ]);
    });
  }

  Future<void> _mapPoints() => _guard(() async {
        final raw = _inputCtrl.text;
        final first = const LineSplitter().convert(raw.substring(0, math.min(raw.length, 8192))).where(StudioPointMapping.isData).firstOrNull;
        if (first == null) return;
        final cols = StudioPointMapping.fields(first);
        if (cols.length < 3) {
          SurveyToast.info(context, t('至少需要三列', 'At least three columns required'));
          return;
        }
        final map = SurveyDataAnalyzer.coordinateHeader(first);
        final cass = _report.kind == SurveyDatasetKind.cassDat && cols.length >= 5;
        final selected = [
          map?.id ?? 0,
          map?.x ?? (cass ? 3 : 1),
          map?.y ?? 2,
          map?.h ??
              (cass
                  ? 4
                  : cols.length > 3
                      ? 3
                      : -1)
        ];
        var header = map != null, unit = 1;
        final labels = [t('点号', 'ID'), t('北坐标 X', 'Northing X'), t('东坐标 Y', 'Easting Y'), t('高程 H', 'Elevation H')];
        final mapping = await showDialog<StudioPointMapping>(
            context: context,
            builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
                  final ids = selected.where((e) => e >= 0);
                  return AlertDialog(
                      title: Text(t('坐标列映射', 'Map coordinate columns')),
                      content: SizedBox(
                          width: 440,
                          child: SingleChildScrollView(
                              child: Column(mainAxisSize: MainAxisSize.min, children: [
                            CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                value: header,
                                onChanged: (v) => refresh(() => header = v!),
                                title: Text(t('首行为表头', 'Header row'))),
                            for (final label in labels.indexed)
                              DropdownButtonFormField<int>(
                                  isExpanded: true,
                                  decoration: InputDecoration(labelText: label.$2),
                                  initialValue: selected[label.$1],
                                  items: [
                                    if (label.$1 == 3) DropdownMenuItem(value: -1, child: Text(t('无', 'None'))),
                                    for (final c in cols.indexed)
                                      DropdownMenuItem(value: c.$1, child: Text('${c.$1 + 1}  ${c.$2}', overflow: TextOverflow.ellipsis))
                                  ],
                                  onChanged: (v) => refresh(() => selected[label.$1] = v!)),
                            DropdownButtonFormField<int>(
                                initialValue: unit,
                                decoration: InputDecoration(labelText: t('原始单位', 'Source units')),
                                items: [
                                  for (final e in {1: 'm', 100: 'cm', 1000: 'mm'}.entries) DropdownMenuItem(value: e.key, child: Text(e.value))
                                ],
                                onChanged: (v) => refresh(() => unit = v!)),
                            if (ids.length != ids.toSet().length) Text(t('每列只能使用一次', 'Select distinct columns')),
                          ]))),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(t('取消', 'Cancel'))),
                        FilledButton(
                            onPressed: ids.length != ids.toSet().length
                                ? null
                                : () => Navigator.pop(
                                    ctx,
                                    StudioPointMapping(
                                        id: selected[0],
                                        north: selected[1],
                                        east: selected[2],
                                        height: selected[3],
                                        hasHeader: header,
                                        unitsPerMetre: unit)),
                            child: Text(t('预览', 'Preview')))
                      ]);
                }));
        if (mapping == null || !mounted) return;
        final converted = await _convertPoints(mapping, raw);
        if (!mounted || _inputCtrl.text != raw) return;
        final sample = const LineSplitter().convert(converted.substring(0, math.min(converted.length, 1024))).take(6).join('\n');
        if (await _confirm(t('确认转换为米', 'Convert to metres'), 'ID, X, Y, H\n$sample') && mounted && _inputCtrl.text == raw) {
          _replace(
              StudioProject(converted, source: _source, original: _original.isEmpty ? raw : _original, options: const {'kind': 'controlPoints'}));
        }
      });
  Future<void> _filters() async {
    var sort = _sort, scope = _scope, min = _minCtrl.text, max = _maxCtrl.text;
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: Text(t('筛选与排序', 'Filter and sort')),
                content: SingleChildScrollView(
                    child: Form(
                        key: form,
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          DropdownButtonFormField<String>(
                              initialValue: sort,
                              items: [
                                for (final e in {
                                  '': t('原始行序', 'Source order'),
                                  'id': t('点号', 'ID'),
                                  'group': t('分组', 'Group'),
                                  'asc': t('数值升序', 'Ascending'),
                                  'desc': t('数值降序', 'Descending')
                                }.entries)
                                  DropdownMenuItem(value: e.key, child: Text(e.value))
                              ],
                              onChanged: (v) => sort = v!),
                          DropdownButtonFormField<String>(
                              initialValue: scope,
                              items: [
                                for (final e in {
                                  'all': t('所有记录', 'All'),
                                  'accepted': t('已采用', 'Accepted'),
                                  'excluded': t('已排除', 'Excluded'),
                                  'issues': t('异常', 'Findings')
                                }.entries)
                                  DropdownMenuItem(value: e.key, child: Text(e.value))
                              ],
                              onChanged: (v) => scope = v!),
                          for (final low in [true, false])
                            TextFormField(
                                initialValue: low ? min : max,
                                decoration: InputDecoration(labelText: low ? t('主数值下限', 'Metric minimum') : t('主数值上限', 'Metric maximum')),
                                onChanged: (v) {
                                  if (low) {
                                    min = v;
                                  } else {
                                    max = v;
                                  }
                                },
                                validator: (s) =>
                                    s == null || s.isEmpty || double.tryParse(s)?.isFinite == true ? null : t('请输入数值', 'Enter a number')),
                        ]))),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx), child: Text(t('取消', 'Cancel'))),
                  FilledButton(
                      onPressed: () {
                        if (form.currentState!.validate()) Navigator.pop(ctx, true);
                      },
                      child: Text(t('应用', 'Apply')))
                ]));
    if (ok == true && mounted) {
      _filterChange(() {
        _sort = sort;
        _scope = scope;
        _minCtrl.text = min;
        _maxCtrl.text = max;
      });
    }
  }
}

Future<String> _convertPoints(StudioPointMapping mapping, String raw) => Isolate.run(() => mapping.convert(raw));
