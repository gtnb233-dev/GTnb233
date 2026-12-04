<div align="center">
  <img src="docs/screenshots/app_icon_256.png" width="88" height="88" alt="Survey GT 深色石墨包豪斯 K 图标" />
  <h1>Survey GT · 工程测量工具箱</h1>
  <p>面向工程测量外业、内业平差与测绘实训的开源工具箱，支持 Windows 和 Android，所有测量计算均在本机离线完成。</p>
  <p>内置 19 项测量工具，覆盖四等水准、导线平差、坐标转换、放样和 TIN 土方。可用 LivePlot 查看点位与路线，导出 DXF、Excel、CSV、TXT 和 PNG 成果。</p>
  <p>
    <a href="https://github.com/gtnb233-dev/GTnb233/releases/download/v1.2/survey_gt-1.2-windows-x64-setup.exe"><strong>Windows x64 安装版</strong></a> ·
    <a href="https://github.com/gtnb233-dev/GTnb233/releases/download/v1.2/survey_gt-1.2-windows-x64.zip"><strong>Windows x64 便携版</strong></a> ·
    <a href="https://github.com/gtnb233-dev/GTnb233/releases/download/v1.2/survey_gt-1.2-android-arm64-v8a.apk"><strong>Android ARM64</strong></a> ·
    <a href="https://github.com/gtnb233-dev/GTnb233/releases/tag/v1.2">查看 v1.2 发布说明</a> ·
    <a href="#源码与本地构建">源码与构建</a>
  </p>
</div>

本轮测试版 **v1.3.0-beta.2** 提供默认空白的计算页，以及支持转点结转、键盘操作与历史回填的高程测量计算器。三角高程统一按米录入与显示。 [测试版下载](https://github.com/gtnb233-dev/GTnb233/releases/tag/v1.3.0-beta.2)

## 下载与安装

当前正式版为 **Survey GT 1.2**（`1.2.0+23146`）。Windows 第一排将菜单合并进自绘标题栏，第二排提供图标导航；支持主画布左缘拖拽调宽、居中双栏设置弹窗（`Ctrl+,`）及自动隐藏滚动条，XLSX 导出支持合并单元格行高自适应与毫米级尾差调平。视图缩放按目标字号与布局重排，支持 Windows 的高 DPI 显示。Android 版沿用原有界面与导航。

| 平台 | 适用设备 | 下载 |
| --- | --- | --- |
| **Windows x64 安装版** | Windows 10／11，自动创建桌面快捷方式与卸载入口，推荐 | [下载 EXE](https://github.com/gtnb233-dev/GTnb233/releases/download/v1.2/survey_gt-1.2-windows-x64-setup.exe) |
| **Windows x64 便携版** | Windows 10／11，解压即用 | [下载 ZIP](https://github.com/gtnb233-dev/GTnb233/releases/download/v1.2/survey_gt-1.2-windows-x64.zip) |
| **Android ARM64** | 大多数 64 位手机，推荐 | [下载 APK](https://github.com/gtnb233-dev/GTnb233/releases/download/v1.2/survey_gt-1.2-android-arm64-v8a.apk) |
| **Android 通用版** | 不确定设备架构时选择 | [下载 APK](https://github.com/gtnb233-dev/GTnb233/releases/download/v1.2/survey_gt-1.2-android-universal.apk) |
| Android ARMv7 | 旧款 32 位 Android 设备 | [下载 APK](https://github.com/gtnb233-dev/GTnb233/releases/download/v1.2/survey_gt-1.2-android-armeabi-v7a.apk) |
| Android x86_64 | x86_64 模拟器或设备 | [下载 APK](https://github.com/gtnb233-dev/GTnb233/releases/download/v1.2/survey_gt-1.2-android-x86_64.apk) |

- **Windows**：安装版双击 `survey_gt-1.2-windows-x64-setup.exe` 即可安装至当前用户目录并生成桌面快捷方式（无需管理员权限）；便携版解压 ZIP 后运行 `survey_pro.exe`，请保留目录结构及同目录的 DLL。
- **Android**：需要 Android 7.0 或更高版本。从旧版覆盖安装时，请选择与原安装包相同的架构。 [SHA-256 校验清单](https://github.com/gtnb233-dev/GTnb233/releases/download/v1.2/SHA256SUMS.txt)

## 核心亮点

- **Windows 桌面工作台**顶部第一排左侧是文字菜单，中部可拖动或双击最大化与还原，右侧是窗口控件。侧栏宽度可在 200–360 dp 内拖拽调整。视图缩放为 80%–140%，Windows 正文优先使用 Segoe UI 和 Microsoft YaHei UI，测量数值保留 JetBrains Mono 和等宽数字。计算、保存和导出通知集中在窗口右下角。可从「Survey GT → 检查更新」主动连接 GitHub。
- **19 个工具页的智能导入**支持 DXF、CSV、DAT、TXT，或识别剪贴板中的 Excel 表格、聊天文本与坐标清单。Windows 从顶部「导入」菜单打开，Android 从工具页右上角打开。写入前可预览，并选择追加或覆盖。
- **外业采点与放样**支持读取 `$GPGGA`、`$GNGGA` 定位报文。Windows 和 Android 可从剪贴板填入，Android 还可连接已配对的蓝牙 SPP 接收机。后方交会结果可一键设为放样测站，进入下一步放样。
- **草稿快照与公式图解**支持保存、逐字段对比和恢复快照。公式计算器提供六种几何图解填槽、积木拼图和自由输入，可实时查看代入过程与结果。
- **轻量开屏与 Android 导航**支持可跳过的 K 字冷启动、设置与工具库全屏过渡、竖屏跟手返回，以及宽屏锚点菜单。Android 最近草稿可置顶、重命名和删除。
- **100% 本地离线 · 19 项工程测量全覆盖**
  涵盖控制点库、四等水准（双面尺法实时检核与自动跳格）、导线平差、坐标正反算与交会、坐标转换（高斯/四参/七参）、曲线放样、断面/方格网/TIN 土方计算；内置 22 套离线教案与标准算例，断网可用。
- **Rust + Flutter 混合计算引擎**
  `rust/survey_rust_core` 通过 Dart FFI 支持 DXF 解析、分层 DXF 导出、TIN 三角网土方、2D 空间索引与水准检核。适用的成果可按点位、高程和导线分层导出。角度支持 `DMS / DD / RAD` 随时切换。
- **全局 `LivePlot` 实时动态坐标图**
  采用工程坐标系（`X↑北 / Y→东`），随输入实时绘制点位、连线、闭合差与高程纵断面，支持缩放、平移和点选查坐标。Windows 可从首页或更多菜单打开 LivePlot，Android 宽屏支持右侧分屏联动。
- **浅色、深色与跟随系统**
  Windows 工作台使用灰阶外框与独立工作画布，第二排导航使用单色 K。Android 竖屏与窄窗使用覆盖式侧栏，可在「设置 → 外观与导航」开启液态玻璃底栏。测量页支持顶栏单位直切，Android 还支持跟手侧滑返回。
- **防丢草稿与全离线多格式导出**
  输入自动防抖保存草稿并支持 Undo/Redo；成果支持导出 **2.5x 高清图片（Android 自动入相册）**、**含导线略图的 `.xlsx` 表格**、**UTF-8 BOM `.csv`** 及 **`.txt` 文本报告**，且界面与导出文件均支持全球多语言无残留切换。

## 界面语言

默认跟随系统语言。可在「设置 → 语言」手动选择简体中文、英语、绍纳语（ChiShona）、津巴布韦北恩德贝莱语（isiNdebele）、法语、葡萄牙语或西班牙语。应用会记住选择，切换语言无需联网。系统语言列表无可用译文时使用英语。

多语言覆盖导航、设置、首页、全部 19 项测量工具、弹窗、22 套离线教案、42 个结构化错误提示及 Excel / CSV / TXT / PNG 导出模板（英文模式通过全量零汉字 Zero-CJK 巡检，小语种缺失词条统一回退至英文）。语言设置沿用现有测量坐标约定。

## v1.2 界面预览

截图由本版 Flutter 界面渲染，测量页使用示例数据。

**Windows x64 · 桌面工作台**

两排栏分别是标题菜单和图标导航。下图涵盖 Windows 浅色、深色及 100% / 125% DPI 渲染。

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/survey-gt-1.2/windows-light-100.png" width="480" alt="Windows 浅色桌面工作台，100% DPI" /><br />浅色 · 100%</td>
    <td align="center"><img src="docs/screenshots/survey-gt-1.2/windows-dark-100.png" width="480" alt="Windows 深色桌面工作台，100% DPI" /><br />深色 · 100%</td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/survey-gt-1.2/windows-light-125.png" width="480" alt="Windows 浅色桌面工作台，125% DPI" /><br />浅色 · 125%</td>
    <td align="center"><img src="docs/screenshots/survey-gt-1.2/windows-dark-125.png" width="480" alt="Windows 深色桌面工作台，125% DPI" /><br />深色 · 125%</td>
  </tr>
</table>

**Android 竖屏 · 首页、四等水准与公式图解**

首页顶部并排展示「继续上次」与「工具库」。左上圆钮打开侧栏，竖屏默认使用全宽页面。四等水准测量页展示双面尺手簿与逐站检核。

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/survey-gt-1.2/android-portrait-home.png" width="280" alt="Android 竖屏首页，顶部并排展示继续上次与工具库卡片" /><br />竖屏首页</td>
    <td align="center"><img src="docs/screenshots/survey-gt-1.2/android-leveling4.png" width="280" alt="Android 四等水准测量页，含智能导入和双面尺手簿" /><br />四等水准测量</td>
    <td align="center"><img src="docs/screenshots/survey-gt-1.2/android-formula-diagram.png" width="280" alt="Android 公式计算器，显示斜距改平距示意图与输入槽" /><br />公式图解</td>
  </tr>
</table>

## 内置工具

| 分类 | 包含工具 |
| --- | --- |
| 坐标与放样 | 控制点库、坐标反算、坐标正算／极坐标放样、放样数据计算、批量放样、交会计算 |
| 控制测量 | 导线平差、水准路线平差、四等水准测量、精度估算 |
| 线路与曲线 | 圆曲线、缓和曲线、竖曲线、路线中桩坐标 |
| 面积与土方 | 面积计算、土方量计算（平均断面法／方格网法／TIN 三角网） |
| 计算与换算 | 公式计算器、坐标转换、角度与坡度换算 |

- **查找和录入**：Windows 按 `Ctrl+K` 查找工具或控制点，按 `Ctrl+[` 和 `Ctrl+]` 浏览访问历史。计算页本地保存草稿，支持逐格录入和批量粘贴。
- **绘图和检核**：交互式坐标图支持缩放和图表联动。专项图表包括方格网挖填图、竖曲线纵断面及水准成果图。
- **成果导出**：按工具支持 Excel、CSV、TXT 或 PNG，适合整理手簿、成果表和附图。

## 源码与本地构建

Windows 和 Android 使用各自的平台壳层，共用 Flutter 测量功能与 Dart 测量核心。

| 目录 | 内容 |
| --- | --- |
| [`app/lib`](app/lib) | 工作台、测量工具、绘图、草稿与成果导出 |
| [`app/lib/ui/windows`](app/lib/ui/windows) | Windows 桌面壳层、菜单、缩放与通知 |
| [`app/windows`](app/windows) · [`app/android`](app/android) | Windows 和 Android 平台工程 |
| [`packages/survey_core`](packages/survey_core) | 可独立运行与测试的 Dart 测量计算库 |
| [`rust/survey_rust_core`](rust/survey_rust_core) | Rust FFI 计算核心，覆盖 DXF 解析与分层写入、TIN 三角网土方、2D 空间索引与水准检核 |
| [`app/test`](app/test) · [`tools`](tools) | 应用回归测试和构建辅助脚本 |

本版使用 Flutter **3.35.5** 和 Dart **3.9.2**。Windows 的常规构建需要 Visual Studio 的「使用 C++ 的桌面开发」工作负载。Android 需要 JDK 17 或更高版本及 Android SDK 36。 [Flutter Windows 环境](https://docs.flutter.dev/platform-integration/windows/setup) · [Flutter Android 构建说明](https://docs.flutter.dev/deployment/android)

```sh
git clone https://github.com/gtnb233-dev/GTnb233.git
cd GTnb233/app
flutter pub get
flutter analyze
flutter test
```

从 `app/` 目录按目标平台执行构建命令。

- **Windows** 运行 `flutter build windows --release`。使用 Zig 的 Windows x64 构建可从仓库根目录运行 `powershell -File tools/build_windows_zig.ps1`，需要 Zig、Python 3 和 Flutter 3.35.5，产物位于 `app/build/zig-windows/dist/survey_pro/`。
- **Android** 运行 `flutter build apk --release`。加入 `--split-per-abi` 可生成各架构 APK，产物位于 `app/build/app/outputs/flutter-apk/`。本地未配置发布密钥时使用调试签名。本地 APK 与官方 APK 的签名不同，因此需要使用独立的测试设备或测试环境安装。
- **测量核心** 在 `packages/survey_core/` 运行 `dart pub get` 和 `dart test`。Termux 也可使用独立入口 `dart run tool/run_core_checks.dart`。

Windows 安装程序用 NSIS 3.x 生成。完成 Zig 版 Windows 构建后，在仓库根目录运行以下命令。

`powershell -File tools/build_windows_installer.ps1`

精简的 Noto Sans SC 字体保留界面字符和常用汉字。需要更新字体子集时，使用 Python 3 和 fontTools，执行 `python tools/subset_ui_font.py <完整的静态 Noto Sans SC Regular 字体>`。

## 许可证

项目自有源码采用 [MIT 许可证](LICENSE)。Flutter 平台模板保留 [Flutter BSD 许可证](docs/FLUTTER-LICENSE.txt)。随源码提供的字体分别保留 [Noto Sans SC](app/assets/fonts/survey/NotoSansSC-OFL.txt)和 [JetBrains Mono](app/assets/fonts/survey/JetBrainsMono-OFL.txt) 的 SIL Open Font License。

## 版本与反馈

- [最新版与下载校验](https://github.com/gtnb233-dev/GTnb233/releases/tag/v1.2)
- [问题反馈](https://github.com/gtnb233-dev/GTnb233/issues) · 反馈计算或显示问题时，请附上应用版本、平台和可复现的输入示例。
