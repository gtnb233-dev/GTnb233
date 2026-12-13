import 'package:flutter/material.dart';

import '../l10n/survey_strings.dart';
import '../state/control_points.dart';

/// 功能分组，用于工具库分区展示。
enum ToolGroup {
  coordinates('坐标与放样', Icons.place_outlined),
  network('控制测量', Icons.hub_outlined),
  route('线路与曲线', Icons.timeline_outlined),
  earthwork('面积与土方', Icons.landscape_outlined),
  formula('计算与换算', Icons.calculate_outlined);

  const ToolGroup(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// 一个测量工具条目。
class ToolDef {
  const ToolDef({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.group,
    required this.icon,
    this.keywords = const <String>[],
  });

  final String id;
  final String title;
  final String subtitle;
  final ToolGroup group;
  final IconData icon;
  final List<String> keywords;
}

/// 全部工具注册表（顺序即展示顺序）。
const List<ToolDef> kTools = [
  // ── 坐标与放样 ──────────────────────────────────────────
  ToolDef(
    id: 'inverse',
    title: '坐标反算',
    subtitle: '两点坐标 → 距离、方位角、坐标增量',
    group: ToolGroup.coordinates,
    icon: Icons.straighten,
    keywords: [
      '坐标反算',
      '反算',
      '方位角',
      '象限角',
      '平距',
      '距离',
      '坐标增量',
      'dx',
      'dy',
      'azimuth',
      'bearing',
      'distance',
      'inverse',
      'zuobiaofansuan',
      'zbfs',
      'fwj',
    ],
  ),
  ToolDef(
    id: 'polar',
    title: '坐标正算 / 极坐标放样',
    subtitle: '已知点 + 方位角 + 距离 → 待放点坐标',
    group: ToolGroup.coordinates,
    icon: Icons.navigation_outlined,
    keywords: [
      '坐标正算',
      '正算',
      '极坐标',
      '极坐标放样',
      '放样',
      '方位角',
      '距离',
      '待放点',
      'polar',
      'forward',
      'stakeout',
      'zuobiaozhengsuan',
      'zbzs',
      'jzb',
      'fy',
    ],
  ),
  ToolDef(
    id: 'stakeout',
    title: '放样数据计算',
    subtitle: '测站 + 后视 → 目标点的水平角与距离',
    group: ToolGroup.coordinates,
    icon: Icons.gps_fixed,
    keywords: [
      '放样',
      '放样数据',
      '放样计算',
      '施工放样',
      '全站仪放样',
      '水平角',
      '拨角',
      '转角',
      '测站',
      '后视',
      '定向',
      'stakeout',
      'layout',
      'fangyang',
      'fy',
      'fysj',
    ],
  ),
  ToolDef(
    id: 'batch_stakeout',
    title: '批量放样',
    subtitle: '一次定向，批量算多个目标点的水平角与平距',
    group: ToolGroup.coordinates,
    icon: Icons.playlist_add_check_circle_outlined,
    keywords: [
      '批量放样',
      '批量',
      '放样',
      '放样表',
      '批量计算',
      '转角',
      '拨角',
      '水平角',
      '平距',
      'batch',
      'stakeout',
      'piliangfangyang',
      'plfy',
      'fy',
    ],
  ),
  ToolDef(
    id: 'intersection',
    title: '交会计算',
    subtitle: '前方交会 / 距离交会求待定点坐标',
    group: ToolGroup.coordinates,
    icon: Icons.call_merge,
    keywords: [
      '交会计算',
      '交会',
      '交会测量',
      '三角测量',
      '三角交会',
      '前方交会',
      '后方交会',
      '测边交会',
      '距离交会',
      '边角交会',
      '自由设站',
      '危险圆',
      'intersection',
      'resection',
      'triangulation',
      'trilateration',
      'sanjiao',
      'sanjiaoceliang',
      'jiaohui',
      'sjcl',
      'jhjs',
      'qfj',
      'hfj',
      'cbj',
      'jljh',
    ],
  ),
  ToolDef(
    id: 'cass_dat',
    title: '南方 CASS 数据转换',
    subtitle: '点号,编码,东Y,北X,高程H 双向转换与防颠倒校验',
    group: ToolGroup.coordinates,
    icon: Icons.compare_arrows_rounded,
    keywords: [
      '南方 CASS 数据转换',
      '南方',
      'CASS',
      'dat',
      'CASS转换',
      '北东转换',
      '坐标颠倒',
      '地物编码',
      '编码',
      '展点',
      'nanfang',
      'cassdat',
      'nfcass',
      'zbzh',
    ],
  ),

  // ── 控制测量 ────────────────────────────────────────────
  ToolDef(
    id: 'elevation_calc',
    title: '工程计算器',
    subtitle: '科学 / 水准高程 · 三角高程 · 测量公式与变量',
    group: ToolGroup.network,
    icon: Icons.height,
    keywords: [
      '工程计算器',
      '高程测量计算器',
      '高程测量',
      '高程计算',
      '高程',
      '标高',
      '海拔',
      '水准高程',
      '水准',
      '视线高',
      '仪高法',
      '后视',
      '前视',
      '高差',
      '转点',
      '三角高程',
      '三角测量',
      '竖直角',
      '天顶距',
      '斜距',
      '平距',
      '球气差',
      '仪器高',
      '目标高',
      '棱镜高',
      '公式计算器',
      '公式',
      '表达式',
      '计算器',
      '测量公式',
      '科学计算',
      'elevation',
      'height',
      'leveling',
      'trig',
      'trigonometric',
      'triangulation',
      'formula',
      'expression',
      'calculator',
      'gaocheng',
      'gaochengceliang',
      'sanjiaogaocheng',
      'sanjiao',
      'gongshi',
      'gc',
      'gccl',
      'gcjs',
      'gcjsq',
      'sjgc',
      'sjcl',
      'szgc',
      'gs',
      'gsjsq',
    ],
  ),
  ToolDef(
    id: 'traverse',
    title: '导线平差',
    subtitle: '附合 / 闭合导线角度闭合差与坐标平差',
    group: ToolGroup.network,
    icon: Icons.polyline_outlined,
    keywords: [
      '导线平差',
      '导线',
      '导线测量',
      '附合导线',
      '闭合导线',
      '支导线',
      '平差',
      '闭合差',
      '角度闭合差',
      '坐标闭合差',
      '全长相对闭合差',
      '左角',
      '右角',
      'traverse',
      'adjustment',
      'daoxian',
      'daoxianpingcha',
      'dx',
      'dxpc',
    ],
  ),
  ToolDef(
    id: 'leveling',
    title: '水准路线平差',
    subtitle: '附合 / 闭合水准高差闭合差调整与高程',
    group: ToolGroup.network,
    icon: Icons.water_outlined,
    keywords: [
      '水准路线平差',
      '水准路线',
      '水准平差',
      '水准',
      '水准测量',
      '附合水准',
      '闭合水准',
      '高差',
      '高程',
      '平差',
      '高差闭合差',
      'leveling',
      'elevation',
      'shuizhun',
      'shuizhunpingcha',
      'sz',
      'szpc',
      'szlx',
      'gc',
    ],
  ),
  ToolDef(
    id: 'leveling4',
    title: '四等水准测量',
    subtitle: '双面尺手簿 + 路线闭合差与高程成果',
    group: ToolGroup.network,
    icon: Icons.water_damage_outlined,
    keywords: [
      '四等水准测量',
      '三等水准测量',
      '二等水准测量',
      '二等水准',
      '三四等水准',
      '二等',
      '三等',
      '四等',
      '电子水准',
      '电子水准仪',
      '数字水准仪',
      '单面条码尺',
      '水准',
      '水准手簿',
      '双面尺',
      '红黑面',
      '手簿',
      '高程',
      '高差',
      'K+黑-红',
      '视距差',
      '闭合差',
      'GB/T 12897',
      'GB/T 12898',
      'leveling',
      'handbook',
      'erdengshuizhun',
      'sidengshuizhun',
      'sandengshuizhun',
      'edsz',
      'dzsz',
      'sdsz',
      'szsb',
      'sz',
      'gc',
    ],
  ),
  ToolDef(
    id: 'precision',
    title: '精度估算',
    subtitle: '中误差、相对误差、限差判定',
    group: ToolGroup.network,
    icon: Icons.rule,
    keywords: [
      '精度估算',
      '精度',
      '中误差',
      '标准差',
      '相对误差',
      '相对中误差',
      '限差',
      '误差传播',
      'precision',
      'rmse',
      'accuracy',
      'error',
      'jingdu',
      'jdgs',
      'zwc',
    ],
  ),
  ToolDef(
    id: 'control_points',
    title: '控制点库',
    subtitle: '工程控制点管理、搜索、导入与单点坐标选用',
    group: ToolGroup.network,
    icon: Icons.pin_drop_outlined,
    keywords: [
      '控制点库',
      '控制点',
      '点库',
      '已知点',
      '水准点',
      '基准点',
      '坐标库',
      'control',
      'point',
      'benchmark',
      'DXF',
      'CSV',
      'CASS',
      'kongzhidian',
      'kzd',
      'kzdk',
    ],
  ),
  ToolDef(
    id: 'settlement_monitor',
    title: '沉降变形监测',
    subtitle: '本期沉降 Δh · 累计沉降 ΣΔh · 日速率 mm/d · 双控阈值预警',
    group: ToolGroup.network,
    icon: Icons.trending_down_rounded,
    keywords: [
      '沉降变形监测',
      '沉降观测',
      '沉降',
      '变形监测',
      '变形测量',
      '基坑监测',
      '累计沉降',
      '沉降速率',
      '预警',
      '报警',
      'JGJ 8',
      'GB 50026',
      'settlement',
      'deformation',
      'monitoring',
      'chenjiang',
      'bxjc',
      'cjgc',
      'cj',
    ],
  ),
  ToolDef(
    id: 'direction_book',
    title: '测回法方向手簿',
    subtitle: '盘左盘右 2C 互差 · 半测回归零差 · 多测回方向较差与均值平差',
    group: ToolGroup.network,
    icon: Icons.explore_outlined,
    keywords: [
      '测回法方向手簿',
      '测回法',
      '方向观测法',
      '水平角',
      '全站仪手簿',
      '盘左',
      '盘右',
      '2C',
      '2C互差',
      '半测回归零差',
      '归零差',
      'DJ1',
      'DJ2',
      'DJ6',
      'direction',
      'theodolite',
      'cehuifa',
      'chf',
      'fxsb',
    ],
  ),

  // ── 线路与曲线 ──────────────────────────────────────────
  ToolDef(
    id: 'circular_curve',
    title: '圆曲线要素',
    subtitle: '切线长、曲线长、外距、切曲差与主点里程',
    group: ToolGroup.route,
    icon: Icons.roundabout_left_outlined,
    keywords: [
      '圆曲线要素',
      '圆曲线',
      '平曲线',
      '曲线放样',
      '切线长',
      '曲线长',
      '外矢距',
      '外距',
      '切曲差',
      '主点',
      '交点',
      'curve',
      'circular',
      'yuanquxian',
      'yqx',
    ],
  ),
  ToolDef(
    id: 'clothoid',
    title: '缓和曲线要素',
    subtitle: '回旋线参数、内移值、切垂距与要素计算',
    group: ToolGroup.route,
    icon: Icons.gesture,
    keywords: [
      '缓和曲线要素',
      '缓和曲线',
      '回旋线',
      '内移值',
      '切垂距',
      '缓和段',
      'spiral',
      'clothoid',
      'transition',
      'huanhequxian',
      'hhqx',
      'hxx',
    ],
  ),
  ToolDef(
    id: 'vertical_curve',
    title: '竖曲线要素',
    subtitle: '变坡点、竖曲线长、切线与设计高程',
    group: ToolGroup.route,
    icon: Icons.show_chart,
    keywords: [
      '竖曲线要素',
      '竖曲线',
      '纵断面',
      '纵坡',
      '坡度',
      '变坡点',
      '设计高程',
      '高程',
      'vertical',
      'grade',
      'slope',
      'shuquxian',
      'sqx',
      'gc',
    ],
  ),
  ToolDef(
    id: 'route_stake',
    title: '路线中桩坐标',
    subtitle: '直线段逐桩坐标与边桩放样',
    group: ToolGroup.route,
    icon: Icons.route_outlined,
    keywords: [
      '路线中桩坐标',
      '中桩',
      '边桩',
      '逐桩',
      '逐桩坐标',
      '里程',
      '桩号',
      '放样',
      '中边桩',
      'route',
      'alignment',
      'station',
      'zhongzhuang',
      'lxzz',
      'zz',
      'fy',
    ],
  ),
  ToolDef(
    id: 'curve_inverse',
    title: '曲线桩号反算',
    subtitle: '由实测 X/Y 反算里程桩号 K+xxx 与左右偏距（左负右正）',
    group: ToolGroup.route,
    icon: Icons.alt_route_rounded,
    keywords: [
      '曲线桩号反算',
      '桩号反算',
      '里程反算',
      '路线反算',
      '偏距反算',
      '偏距',
      '左右偏距',
      '中边桩反算',
      '曲线反算',
      '垂足',
      'chainage',
      'station',
      'offset',
      'alignment',
      'zhuanghaofansuan',
      'zhfs',
      'qxfs',
      'lcfs',
    ],
  ),

  // ── 面积与土方 ──────────────────────────────────────────
  ToolDef(
    id: 'area',
    title: '面积计算',
    subtitle: '坐标法（鞋带公式）面积、周长与亩换算',
    group: ToolGroup.earthwork,
    icon: Icons.crop_free,
    keywords: [
      '面积计算',
      '面积',
      '多边形面积',
      '地块面积',
      '坐标法面积',
      '鞋带公式',
      '鞋带',
      '周长',
      '亩',
      '公顷',
      'area',
      'polygon',
      'shoelace',
      'perimeter',
      'mianji',
      'mj',
      'mjjs',
    ],
  ),
  ToolDef(
    id: 'earthwork',
    title: '土方量计算',
    subtitle: '平均断面法与方格网法土方量',
    group: ToolGroup.earthwork,
    icon: Icons.terrain_outlined,
    keywords: [
      '土方量计算',
      '土方量',
      '土方',
      '土石方',
      '挖方',
      '填方',
      '断面法',
      '断面',
      '平均断面',
      '方格网法',
      '方格网',
      '三角网',
      'TIN',
      'earthwork',
      'volume',
      'cut',
      'fill',
      'tufang',
      'tf',
      'tfl',
      'fgw',
    ],
  ),

  // ── 计算与换算 ──────────────────────────────────────────
  ToolDef(
    id: 'projection',
    title: '坐标转换',
    subtitle: '高斯投影正反算（3°/6°带）、平面四参数与七参数转换',
    group: ToolGroup.formula,
    icon: Icons.swap_horiz,
    keywords: [
      '坐标转换',
      '高斯投影',
      '高斯',
      '投影',
      '正算',
      '反算',
      '经纬度',
      'BLH',
      'XYZ',
      'CGCS2000',
      'WGS84',
      '四参数',
      '七参数',
      '布尔莎',
      'Bursa-Wolf',
      '中央子午线',
      '带号',
      'projection',
      'gauss',
      'transform',
      'zuobiaozhuanhuan',
      'zbzh',
      'gs',
      'ty',
    ],
  ),
  ToolDef(
    id: 'convert',
    title: '角度与坡度换算',
    subtitle: '度分秒↔十进制、坡度百分比、方位角象限',
    group: ToolGroup.formula,
    icon: Icons.sync_alt,
    keywords: [
      '角度与坡度换算',
      '角度换算',
      '坡度换算',
      '角度',
      '换算',
      '坡度',
      '度分秒',
      '十进制',
      '弧度',
      '象限角',
      '方位角',
      'dms',
      'radian',
      'degree',
      'slope',
      'convert',
      'jiaodu',
      'podu',
      'jdhs',
      'pdhs',
    ],
  ),
];

List<ToolDef> toolsOf(ToolGroup group) =>
    kTools.where((t) => t.group == group).toList(growable: false);

final _toolsById = {for (final tool in kTools) tool.id: tool};

ToolDef? toolById(String? id) {
  if (id == null) return null;
  if (id == 'formula') return _toolsById['elevation_calc'];
  return _toolsById[id];
}

final RegExp _queryTokenSplit = RegExp(r'[\s,，;/、|]+');

/// 将查询词归一化并拆分为非空检索词（大小写不敏感）。
List<String> tokenizeSearchQuery(String query) {
  final trimmed = query.trim().toLowerCase();
  if (trimmed.isEmpty) return const <String>[];
  return trimmed
      .split(_queryTokenSplit)
      .where((token) => token.isNotEmpty)
      .toList(growable: false);
}

int _scoreTextMatch(
  String token,
  Iterable<String> fields, {
  required int exactScore,
  required int prefixScore,
  required int containsScore,
}) {
  var best = 0;
  for (final raw in fields) {
    final field = raw.toLowerCase();
    if (field == token) {
      if (exactScore > best) best = exactScore;
    } else if (field.startsWith(token)) {
      if (prefixScore > best) best = prefixScore;
    } else if (field.contains(token)) {
      if (containsScore > best) best = containsScore;
    }
  }
  return best;
}

/// 统一工具搜索匹配器：支持分词、子串、大小写不敏感、拼音全拼/首字母匹配，
/// 按「标题命中 > 关键词命中 > 副标题/分组命中」排序，同分保持注册顺序。
List<ToolDef> searchTools(String query, {SurveyStrings? strings}) {
  final tokens = tokenizeSearchQuery(query);
  if (tokens.isEmpty) return kTools;

  final scored = <(ToolDef, int, int)>[];
  for (var i = 0; i < kTools.length; i++) {
    final tool = kTools[i];
    final titles = <String>[
      tool.title,
      tool.id,
      if (strings != null) strings.translate(tool.title),
    ];
    final keywords = <String>[
      ...tool.keywords,
      if (strings != null)
        for (final kw in tool.keywords) strings.translate(kw),
    ];
    final subtitles = <String>[
      tool.subtitle,
      tool.group.label,
      if (strings != null) strings.translate(tool.subtitle),
      if (strings != null) strings.translate(tool.group.label),
    ];

    var totalScore = 0;
    var allMatched = true;
    for (final token in tokens) {
      final titleScore = _scoreTextMatch(
        token,
        titles,
        exactScore: 120,
        prefixScore: 95,
        containsScore: 70,
      );
      final keywordScore = _scoreTextMatch(
        token,
        keywords,
        exactScore: 60,
        prefixScore: 48,
        containsScore: 36,
      );
      final subtitleScore = _scoreTextMatch(
        token,
        subtitles,
        exactScore: 24,
        prefixScore: 18,
        containsScore: 12,
      );
      final best = [titleScore, keywordScore, subtitleScore]
          .reduce((a, b) => a > b ? a : b);
      if (best == 0) {
        allMatched = false;
        break;
      }
      totalScore += best;
    }
    if (allMatched) {
      scored.add((tool, totalScore, i));
    }
  }

  scored.sort((a, b) {
    final cmp = b.$2.compareTo(a.$2);
    return cmp != 0 ? cmp : a.$3.compareTo(b.$3);
  });
  return [for (final item in scored) item.$1];
}

/// 统一控制点库搜索匹配器：支持多词、大小写不敏感匹配点名、分组与备注。
List<ControlPoint> searchControlPoints(
  String query,
  Iterable<ControlPoint> points,
) {
  final tokens = tokenizeSearchQuery(query);
  if (tokens.isEmpty) return const <ControlPoint>[];

  final scored = <(ControlPoint, int, int)>[];
  var index = 0;
  for (final pt in points) {
    var totalScore = 0;
    var allMatched = true;
    final nameFields = <String>[pt.name];
    final metaFields = <String>[
      pt.group,
      pt.note,
      pt.x.toStringAsFixed(3),
      pt.y.toStringAsFixed(3),
      if (pt.h != null) pt.h!.toStringAsFixed(3),
    ];
    for (final token in tokens) {
      final nameScore = _scoreTextMatch(
        token,
        nameFields,
        exactScore: 100,
        prefixScore: 80,
        containsScore: 55,
      );
      final metaScore = _scoreTextMatch(
        token,
        metaFields,
        exactScore: 35,
        prefixScore: 25,
        containsScore: 15,
      );
      final best = nameScore > metaScore ? nameScore : metaScore;
      if (best == 0) {
        allMatched = false;
        break;
      }
      totalScore += best;
    }
    if (allMatched) {
      scored.add((pt, totalScore, index));
    }
    index++;
  }

  scored.sort((a, b) {
    final cmp = b.$2.compareTo(a.$2);
    return cmp != 0 ? cmp : a.$3.compareTo(b.$3);
  });
  return [for (final item in scored) item.$1];
}
