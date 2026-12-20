# Alpha.17 真实 Android 设备验证报告（Pixel 3 XL / Android 15）

- 日期：2026-12-20
- 分支/提交：`feat/alpha11-reading-studio` @ `7ca9ed9`（docs 基线上 Alpha.17 release；代码提交 `998e4b7` core、`eac1240` app，docs `d868457`，release `7ca9ed9`）
- 版本：`1.0.0-alpha.17+17`（核心 `1.0.0-alpha.17`）
- 被测产物：`dist/meowo-1.0.0-alpha.17-android-arm64.apk`，**32,734,702 B**，SHA256 **`a6e62026ed3beae86d2f5a3dcf5c97b6acb25cc19a2c4b54b785183df7723fdc`**；包名 `app.meowo`，versionCode `17`，versionName `1.0.0-alpha.17`，仅 `arm64-v8a`；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`（内部测试签名，不能用于商店）
- 设备：Google Pixel 3 XL（`crosshatch`），Android 15 / API 35，arm64-v8a，物理屏 1440×2960 @ 560 dpi，USB 连接（初始低电量 1%→3% 慢充，最终约 7% USB 充电，屏幕可能休眠）；此前未安装 `app.meowo`。文档不记录设备序列号。
- 安装：`adb install -r dist/meowo-1.0.0-alpha.17-android-arm64.apk` 返回 **Success**。
- 证据目录（本地，不随仓库提交）：`/tmp/opencode/meowo-device/shots/`（第一轮 `01..29.png` 与 `29-library-search-snippet.xml`，第二轮 `30..74.png`，后续 `75-page-labels-reader.png`、`76-page-label-ch5.png`、`77-library-sort-opened.png`、`78-final-library-3docs.png`、`79-library-favorites.png`、`80-settings-dark.png`）、受控标签 fixture `/tmp/opencode/meowo-device/labels-test.pdf`、拉取输出 `/tmp/opencode/meowo-device/{alpha17-device-test-notes.md,device-notes-notes.md,device-notes-annotated.md,device-notes-annotated-20261220.pdf,alpha17-device-test-annotated-20261220.pdf,alpha17-device-test-page-2.png,alpha17-device-test.meowo,...}`、设备输入 `device-notes.md`/`device-attachment.txt`、logcat `/tmp/opencode/meowo-device/logcat-after-cold-relaunch.log`、辅助脚本 `/tmp/opencode/meowo-device/d.py`。
- 状态：**Alpha.17 已在一台真实 Android 15 arm64 设备完成两轮安装、启动、核心及扩展阅读/搜索/导出/附件/持久化/编辑工具/200%+横屏验证，并完成受控 PDF 自定义页码标签、资料库 Recently opened 排序、收藏/文件夹/回收站与设置语言/主题补验**（第二轮 exhaustive 及后续补验见 §2.1）；x86_64 模拟器上的 Alpha.17 **仍未运行**；其它设备/OEM/Android 版本**未验证**（详见 §4）。验证后源码/测试/构建产物未改动，`dist/` 哈希与自动门禁数字保持不变；未 push、未发布；设备与测试数据仍保留（未清理，见 §4/§5）。

---

## 1. 设备/安装与启动基线

- 设备状态：Pixel 3 XL Android 15（API 35）arm64，无活动触控笔硬件（因此未测压感灵敏度/主动笔；压感曲线设置对话框 UI 在第二轮用手指操作验证），USB 物理连接。
- 安装精确 `dist` Alpha.17 debug APK 成功；启动进入资料库（截图 01/02 为锁屏/启动→资料库）。
- 冷启动：首次启动 `TotalTime` 1397 ms（唤醒屏幕解锁后）；后续 force-stop 冷启动（PID 7792）`TotalTime` 375 ms。
- logcat 在冷启动/测试后检查：`app.meowo` 无 `FATAL EXCEPTION`、无 ANR、无 `SIGSEGV`、无 `E/flutter`、无 `FileUriExposed`/`SecurityException`；第二轮 logcat 有一条来自系统 GMS 进程（PID 3048，`com.google.android.gms` `FirstPartyBroadcaster`/`GoogleCertificatesRslt`）的 `SecurityException` 消息，与 `app.meowo` 无关。
- 测试数据：推送受控 3 页 PDF `/sdcard/Download/alpha17-device-test.pdf`、受控 2 页标签 PDF `/sdcard/Download/alpha17-labels-test.pdf`、导入 Markdown `/sdcard/Download/device-notes.md`、附件 `device-attachment.txt`；生成/留存输出见 §3。最终设备状态（补验结束）：字体缩放恢复 1.0、自动旋转释放、竖屏 1440×2960 恢复；电池沿用约 7% USB 充电记录（屏幕可能休眠）；应用仍安装/运行并停在资料库（搜索已清空），资料库 All 3 文档：`alpha17-labels-test`（2 页自定义标签，恢复并位于 `DeviceFolder`）、`alpha17-device-test`（喵书籍·5 页`继续阅读: 第 4 / 5 页`）与 `device-notes`（书页·1 页含笔迹/附件）；设置恢复 Theme 跟随系统 / Language 跟随系统（中文界面）；测试输出与标签 PDF 留在 `/sdcard/Download/`，未卸载/未清数据。

---

## 2. 真实设备验证矩阵与观察结果（第一轮核心 + 第二轮 exhaustive）

第一轮核心矩阵如下；第二轮补充覆盖 §2.1。

| 范围 | 观察结果 | 证据 |
|---|---|---|
| 系统 SAF 导入 PDF | 从 Downloads 选择 `alpha17-device-test.pdf`（Alpha.11 同款 3 页测试 PDF：源文本、嵌套目录、内部/外部链接）导入后直接进入书籍阅读模式 `第 1 / 3 页`，顶部（资料库/书内搜索/目录/添加书签/更多）与底部（上一页/第 1/3 页/下一页/批注）chrome 正常；中央点击隐藏 chrome（仅画布语义残留），再次点击恢复 | 截图 03；logcat |
| 书签与目录 | 第 2 页添加书签出现 `已添加书签` SnackBar且 tooltip 变为移除；目录 sheet 显示 `Chapter One`/`Chapter Two`，点击 Chapter One 跳到 `第 1 / 3 页` | — |
| Alpha.17 搜索闭环：结果面板/活动行/持久条 | 书内搜索 `Quantum` 显示 `3 处匹配`，分组 `Page 1/3 Source`、`Page 2/3 Source`、`Page 3/3 Source`；点击 Page 2 结果后 sheet 关闭并跳 `第 2 / 3 页`，页面缩放到约 ≥2× 并以黄色 `Quantum` 高亮居中（页文本在视口边缘被裁切），底部底栏上方持久搜索条 `第 2 / 3 个` + 上一处/下一处/清除；点下一处→`第 3 / 3 页`/`第 3 / 3 个`，点上一处→`第 2 / 3 页`/`第 2 / 3 个`，点清除→搜索条消失并停留 `第 2 / 3 页`；搜索条未与底栏重叠 | 截图 04/05/06；与 widget 测试一致 |
| 连续滚动 + 滚动内文本选择 | More 切到 `连续滚动` 后挂载 page 1/2 tiles；两次上滑到 `第 2 / 3 页`、`第 3 / 3 页`（下一页禁用），截图显示上一页底部与第 3 页顶部；More 选 `选择文本` 后点击单词，出现选择覆盖层与选择条预览（`Three’`）+ `复制`/`取消`，点 `复制` 显示 `已复制` SnackBar，取消选择后切回 `分页阅读` | 截图 09/10/11/12 |
| 书签“复制为 Markdown” | 打开书签 sheet，显示第 2/3 页 Source 行（编辑标签/删除）；底部按钮 `复制为 Markdown`，点击后变为 `已复制`；无写入/无错误 | 截图 08 |
| 只读原生 `export_markdown`（未批注书） | 阅读器 More 菜单（`页面文本`/`页面`/`书签`/`选择文本`/`手势翻页`/`连续滚动`/`导出 Markdown 笔记`/`批注`）中 `导出 Markdown 笔记`，SAF 保存页建议名 `alpha17-device-test-notes.md`，保存成功 SnackBar `已导出到 alpha17-device-test-notes.md`；设备输出 48 B，拉取内容精确为 `# alpha17-device-test\n\n> Source: PDF · 3 pages\n`（源页无可见标注/正文/文本框按设计省略）；**真实 Android 运行期成功执行 SQLite JSON1/只读导出路径** | 截图 13/14；`/tmp/opencode/meowo-device/alpha17-device-test-notes.md` |
| SAF 同名第二次保存 | 再次保存同名文件时系统重命名为 `device-notes-notes (1).md`，应用 SnackBar 显示实际名 `已导出到 device-notes-notes (1).md` | 后述 Markdown 导出 |
| 富 Markdown 导入与渲染 | 导入 `device-notes.md`（H1、粗/斜体、行内 code、列表、静态任务、引用、围栏代码、表格）为 1 页书页文档，编辑器显示富渲染（标题、粗斜体、行内 code 底色、列表、`[x]` 任务、引用竖线、等宽底色代码块、表格扁平成 `A \| B`/`1 \| 2`；无原始标记）。编辑器 `导出` 菜单在设备上列出 导出 PDF / 导出当前页 PNG / 导出 .meowo 副本 / 导出 Markdown 笔记 / 附件 / 压感曲线。 | 截图 16 |
| Markdown 笔记导出（正文保留） | 编辑器导出 `device-notes-notes.md`（223 B）；拉取内容为 `# device-notes\n\n## Page 1\n\n` + 原始导入 Markdown 正文逐字节保留（含 `**bold**`、列表、引用、围栏代码、表格）；SnackBar `已导出到 device-notes-notes.md` | 截图 17；`device-notes-notes.md` |
| 真实手指绘制/形状/撤销重做/持久化 | 编辑器在空白区用笔滑动绘制黑色笔迹；选形状工具，类型弹窗显示 `直线/箭头/矩形/椭圆`，选矩形拖动绘制黑色矩形；撤销两次（矩形、笔迹依次移除，撤销禁用/重做可用），重做一次恢复笔迹（撤销可用）。force-stop 冷启动（PID 7792，TotalTime 375 ms）后资料库显示 2 个文档：`device-notes`（书页 1 页）与 `alpha17-device-test`（喵书籍 3 页，`继续阅读: 第 3 / 3 页`）；点击 `device-notes` 重开笔迹存在、矩形不存在（符合撤销后状态），阅读进度持久化 | 截图 18/20/21/22/23 |
| 带标注 Markdown 导出/计数 | 笔迹存在时再次导出 `device-notes-notes (1).md`（294 B）；拉取内容保留完整原始 Markdown 正文，末尾追加 `Annotations: 1 stroke(s), 0 text box(es), 0 image(s), 0 attachment(s)`；未转储笔迹几何点 | `/tmp/opencode/meowo-device/device-notes-annotated.md` |
| 附件/FileProvider/外部 viewer | 编辑器导出菜单 `附件` → `添加附件` → SAF Downloads 选择 `device-attachment.txt`（23 B）→ sheet 行 `device-attachment.txt / 23 B · 使用中 · 第 1 页`，删除按钮禁用（引用保护）；点击行打开 Android 15 系统 chooser（`com.android.intentresolver/.ChooserActivityLauncher`，选项 `浏览器` / `HTML 查看程序`），选 HTML 查看程序后外部 `com.android.htmlviewer/.HTMLViewerActivity` 显示 `device attachment text`；无 `FileUriExposed`/`SecurityException`，返回应用正常 | 截图 24/25/26；logcat |
| PDF 导出（1 页直接保存） | `device-notes` 编辑器 `导出` → `导出 PDF`；因 1 页直接进入 SAF 保存页（无 6-chip 范围对话框），建议名 `device-notes-annotated-20261220.pdf`；保存后对话框 `PDF 导出完成`、`已导出页面：1`；设备文件 106,943 B；`pdfinfo` 1 页、595.276×841.89 pts A4、PDF 1.7、未加密；`pdftotext` 无文本输出（静态压平/文字转轮廓符合设计）；无崩溃 | 截图 27/28；`device-notes-annotated-20261220.pdf` |
| Alpha.16 历史功能：资料库搜索片段 | 返回资料库搜索 `Quantum`，过滤到 1 个文档 `alpha17-device-test`，UI 暴露片段语义文本 `匹配上下文：b’Alpha Reading Studio’ b’Quantum notes and Zephyr search marker.’ ...` | 截图/XML 29 |
| 冷启动持久化/进度 | force-stop 冷启动 375 ms 后已导入文档、笔迹（按撤销状态）、附件、阅读进度 `继续阅读: 第 3 / 3 页` 保留；logcat 无异常 | 截图 22/23；`logcat-after-cold-relaunch.log` |

### 2.1 第二轮 exhaustive 与后续补验（2026-12-20 后续，同设备同精确 APK）

| 范围 | 观察结果（第二轮） | 证据 |
|---|---|---|
| 内部/外部链接 | 第 1 页点击内部链接 tinted box（`Quantum notes...` 屏幕约 720,970）→ 跳到 `第 2 / 3 页`，顶栏书签 tooltip 为 `移除书签`（既有书签保留）；第 2 页点击外部链接中心（约 720,1088）→ 应用内安全弹窗 `外部链接`/`此链接指向书籍外部，不会自动打开。如需访问，请复制地址后自行打开。`/`https://example.com/reader`/`关闭`/`复制`，`topResumedActivity` 仍为 `app.meowo/.MainActivity`（未自动拉起浏览器）；点 `复制` 按钮文案变 `已复制` 后关闭弹窗（未独立读回剪贴板；成功 UI 反馈） | 截图 30+；未记录序列号 |
| 书签编辑/删除 | 书签 sheet 行显示 `Page 2/3 Source`、编辑标签/移除/`复制为 Markdown`；编辑对话框标题 `书签名称`、计数 `还可输入 40 个字符`，输入 `ReadingStart` 计数 28，保存后行显示 `ReadingStart`；Copy 变 `已复制`；Remove 立即移除后空态 `还没有书签`/`为页面添加书签，方便快速返回。` 且复制按钮隐藏；无崩溃 | 截图 30+ |
| Alpha.16 PDF 导出范围 UI | 书籍 Annotate 模式 → 顶部 `阅读工具` → `导出 PDF`：对话框 `导出 PDF` 提示 `选择导出的页面，页码按当前文档顺序。`，6 chips：`全部（3 页）` 可用、`当前页（2）` 可用、`自定义范围` 可用、`有标注的页面（0）`/`笔记页（0）`/`已加书签的页面（0）` 禁用（当时无书签）；选 Current page → 导出 → SAF 建议名 `alpha17-device-test-annotated-20261220.pdf`，下载保存后结果对话框 `PDF 导出完成`/`已导出页面：2`/`完成`；设备文件 18,818 B，拉取 `pdfinfo` 1 页 300×400 pts、未加密（矢量源页导出） | 截图 36/37 |
| PNG 导出 | 书籍阅读工具 `导出当前页 PNG` → SAF 建议名 `alpha17-device-test-page-2.png`；保存文件 10,826 B；拉取 PIL 尺寸 `(600,800) RGBA`，深色像素采样 750、bbox `(57,81,420,258)`（内容非空） | 截图 38 |
| `.meowo` 快照导出 | 书籍阅读工具 `导出 .meowo 副本` → SAF 建议名 `alpha17-device-test.meowo`，保存后 Snackbar `已导出到 alpha17-device-test.meowo`；文件 98,304 B；`file` 识别 SQLite 3.x database、application id 1296387927（`0x4D454F57`）、user version 2、24 pages、UTF-8 schema4 | 截图 39 |
| 页面导航器全面操作 | sheet 头部/源页只读提示/计数/缩略图/当前页边框正常；数字跳转非法/空 → 本地化 `请输入 1 到 3 之间的页码。`（当时 3 页），输入 3 + 跳转 → 第 3/3 页；过滤 `笔记`/`有批注` 均显示笔记页 `第 4 / 4 页，3 处批注`，`全部` 显示全部；`插入笔记页` 对话框含 `空白/横线/方格/点阵` + `在当前页后/在文档末尾`，选 `方格` + `在文档末尾` + `插入一页` → 新 4/4 方格页插入并打开；`页面背景` 对话框（空白/横线/方格/点阵 + 取消/应用）改为 `点阵` 后缩略图/页面更新并在后续阅读保留；`复制当前页` 复制笔记页（5 页、3 处批注）；`删除当前页` 对话框 `删除此页及其内容？` 取消/删除，确认后回到 4 页；随后再复制得到两个相同笔记页（5 页） | 截图 40/41/42/58/59/60/61 |
| 笔记页拖拽重排 | 有两个相同笔记页（索引 4/5）时用 `adb shell input motionevent DOWN 374 2349; ... MOVE ...; UP 1066 1553`（原始 motion events；`input draganddrop` 未触发 LongPressDraggable）成功：重排前当前页边框在 `第 5 / 5 页`，重排后移到 `第 4 / 5 页`（同为相同缩略图但所选页移到另一笔记页之前，顺序标签重编号）；无崩溃。测试后书保留 5 页（源页 1–3 + 两个笔记页，当前笔记页位于索引 4/标签第 4） | 截图 71/72 |
| 形状/画笔/橡皮/颜色/压感曲线对话框 | 手指笔迹 + 形状工具（`直线/箭头/矩形/椭圆`）矩形拖动 + 撤销两次/重做一次正常；荧光笔黄色半透明粗笔迹；笔工具颜色对话框标题 `笔迹颜色`、`笔刷预设` `细 1.5 pt/标准 2.5 pt/粗 5.0 pt` + 8 色板、初始无最近颜色；选红色后关闭绘制红笔迹，重开对话框出现 `最近颜色` 且红色选中；选 `5.0 pt, 粗` 预设后工具栏显示 `5.0 pt`；压力曲线对话框 `笔压感曲线` 图表 `2/5 25%`、提示、重置/取消/应用，取消正常；橡皮拖过红笔迹将中段擦成两段，撤销恢复连续红笔迹 | 截图 51–57（含 18/20/21） |
| 文本框/页面正文与样式/文本框适应 | 横向滚动工具栏 `插入` → 文本框 → Markdown 编辑器 `插入文本框`（源码/预览）输入 `Device **Text** Box` 应用，选中显示选择栏（文本样式/适应文本框/复制/删除/清除）；文本样式对话框 `文本样式` 字号 16→`30 pt`、行高 1.5→`2.0`、透明度 100%、8 色板/对齐/实时预览，选蓝色+居中应用后渲染蓝色居中 30pt 富粗体 `Text` 换行并显示选择框；点 `适应文本框` 后选择框高度收缩贴合两行（无错误）。`插入`→`页面正文` 对话框 `添加页面正文` 输入 `Page **body** note` 应用；`页面正文样式` 对话框字号 16→24 pt、绿色、居中应用后页面顶部渲染绿色居中 24pt 富正文。观察（次要 a11y 现象，未改代码）：正文样式颜色对话框多出一个当前自定义色块，content-desc 为 `笔迹颜色` 而非具体颜色名 | 截图 46/47/50/51 等 |
| 200% 字体缩放 + 横屏人工回归 | `settings put system font_scale 2.0` 及旋转设置（事后恢复）：资料库 200% 竖屏标题/搜索/chips/按钮/卡片（含片段/元数据/进度）无溢出条纹；阅读器 200% 竖屏标题省略/顶图标/底栏进度/chrome 正常，200% 搜索 sheet 显示 3 命中与活动行，关闭后持久搜索条 `第 1 / 3 个` 位于底栏上方、下一处定位第 2 命中 `第 2 / 3 个` 不重叠；编辑器 200% 正常；横屏 200% 阅读器（2960×1440）顶/底 chrome 正常，横屏资料库页签全部显示且关闭按钮完整，横屏页面导航器 sheet 3 列瓦片可滚动无溢出。**次要 P3 观察（未修复）**：200% 竖屏资料库在资料库+两个文档标签时最右标签 `alpha17-device-test` 被屏幕右缘裁切，关闭按钮仅约 8 px 可见（`[1432,171][1440,311]`），无崩溃/异常；横屏 200% 正常。结束后恢复 `font_scale 1.0`、自动旋转、竖屏 1440×2960 | 截图 62–70 |
| PDF 自定义页码标签（Alpha.16 历史能力真机补验） | 本地生成受控 2 页 PDF `/tmp/opencode/meowo-device/labels-test.pdf`，含 `/PageLabels << /Nums [0 << /S /r >> 1 << /S /D /St 5 /P (Ch.) >>] >>`；推送 `/sdcard/Download/alpha17-labels-test.pdf` 经 SAF 导入。阅读器底栏立即显示自定义标签 `第 i / 2 页`，点下一页后显示 `第 Ch.5 / 2 页`；无崩溃/无 `E/flutter` 错误。仅验证该受控 fixture；malformed/重复/超长/控制字符等边界仍由自动测试覆盖 | `shots/75-page-labels-reader.png`、`shots/76-page-label-ch5.png` |
| 资料库 Recently opened 排序 | 资料库含 3 文档（`alpha17-labels-test`、`alpha17-device-test`、`device-notes`），排序菜单显示 `最近修改`/`最近打开`/`最近创建`/`标题 A–Z`；选择 `最近打开` 后顺序为 `alpha17-labels-test`（最近打开）、`alpha17-device-test`、`device-notes`；恢复默认 `最近修改` 后资料库显示 3 文档。仅验证 Recently opened 与默认最近修改恢复；其余排序模式（最近创建/标题 A–Z）未逐项手动复测 | `shots/77-library-sort-opened.png`、`shots/78-final-library-3docs.png` |
| 收藏/Favorites 过滤 | 卡片菜单显示 `打开`/`导出 .meowo 副本`/`重命名`/`收藏`/`移动到文件夹`/`移到回收站`；对 `alpha17-labels-test` 点 `收藏`，Favorites chip 过滤显示 `收藏 · 1 个文档` 且仅 `alpha17-labels-test`（更早空收藏过滤也曾验证） | `shots/79-library-favorites.png` |
| 文件夹新建/移动 | 顶部文件夹 sheet 列出 `全部`/`收藏`/`回收站` + 文件夹列表与 `新建文件夹` 按钮；对话框标题 `新建文件夹`、计数 `还可输入 80 个字符`，创建 `DeviceFolder`；卡片 `移动到文件夹` 对话框列出 `未分类`/`DeviceFolder`；将 `alpha17-labels-test` 移入后 folder filter chip 显示 `DeviceFolder · 1 个文档` 且仅该书；移入回收站后 folder chip 保留在顶部显示 0 文档、恢复后回到 1 文档；无崩溃。文件夹重命名/删除未测 | 本轮操作观察（无单独编号截图） |
| 回收站移入/恢复 | 卡片菜单 `移到回收站` → 确认对话框 `移到回收站`/`将 1 个文档移到回收站。`/`取消`/`确定`；确认后 folder 显示 0 文档；Trash chip 显示 `回收站 · 1 个文档`，卡片 `alpha17-labels-test`，头部 `清空回收站`；卡片 more 菜单显示 `恢复`/`永久删除`；点 `恢复` 后回收站空态 `回收站是空的`（0 文档），All 过滤恢复 3 文档；无崩溃。永久删除/清空回收站 purge 未测 | 本轮操作观察（无单独编号截图） |
| 设置语言/主题 | 齿轮对话框标题 `设置`：语言 `跟随系统`/`简体中文`/`English`，主题 `跟随系统`/`浅色`/`深色`，资料库位置 `/data/user/0/app.meowo/files/library`，`版本 · 1.0.0-alpha.17`；点 English 后对话框与资料库标签立即切英文（`Settings`/`Language`/`Theme`/`System/Light/Dark`/`Library location`/`Version · 1.0.0-alpha.17`/`Close`）；点 Dark 后主题即时变深色且语义列表保留；恢复 Theme 跟随系统、Language 跟随系统后回到中文界面并关闭对话框，资料库正常中文。未测重启后持久化及其它 locale/theme 组合 | `shots/80-settings-dark.png` |
| 日志与最终状态 | `app.meowo` 无 FATAL/ANR/SIGSEGV/E/flutter/FileUriExposed；一条无关 GMS（PID 3048）`SecurityException`/GoogleCertificatesRslt 系统日志，非 `app.meowo`；标签/收藏/文件夹/回收站/设置测试亦无崩溃/E/flutter。最终设备状态：字体缩放 1.0、竖屏；应用仍安装/运行在资料库（搜索已清空），All 3 文档（`alpha17-labels-test` 恢复且位于 `DeviceFolder`、`alpha17-device-test` 5 页进度第 4/5、`device-notes` 1 页含笔迹/附件）；设置恢复 Theme 跟随系统/Language 跟随系统中文界面；测试输出与 `alpha17-labels-test.pdf` 留存 `/sdcard/Download/`（未清理） | logcat；截图 62–80 |

---

## 3. 设备输出文件与实测字节

设备 `/sdcard/Download/` 创建/消费文件：`alpha17-device-test.pdf`、`device-notes.md`、`device-attachment.txt`、`alpha17-labels-test.pdf`（受控 2 页 `/PageLabels` fixture 副本，本地源 `/tmp/opencode/meowo-device/labels-test.pdf`）、`alpha17-device-test-notes.md`、`device-notes-notes.md`、`device-notes-notes (1).md`、`device-notes-annotated-20261220.pdf`、`alpha17-device-test-annotated-20261220.pdf`（第二轮 current 页 18,818 B）、`alpha17-device-test-page-2.png`（10,826 B）、`alpha17-device-test.meowo`（98,304 B）。

- `alpha17-device-test-notes.md`（48 B）：`# alpha17-device-test\n\n> Source: PDF · 3 pages\n`
- `device-notes-notes.md`（223 B）：`# device-notes\n\n## Page 1\n\n` + 导入的原始 Markdown 正文（字节级保留）
- `device-notes-annotated.md` / `device-notes-notes (1).md`（294 B）：完整原始正文 + `Annotations: 1 stroke(s), 0 text box(es), 0 image(s), 0 attachment(s)`
- `device-notes-annotated-20261220.pdf`（106,943 B）：1 页 A4 PDF 1.7，无文本层，可由外部工具解析
- `alpha17-device-test-annotated-20261220.pdf`（18,818 B）：1 页 300×400 pts、未加密，源页 2 矢量导出（PDF 范围对话框 Current page 提交）
- `alpha17-device-test-page-2.png`（10,826 B）：600×800 RGBA，深色像素采样 750，非空内容 bbox `(57,81,420,258)`
- `alpha17-device-test.meowo`（98,304 B）：SQLite 3.x，application id `0x4D454F57`（1296387927），user_version 2，24 pages，UTF-8 schema4

说明：真机上只做了 UI 成功反馈观察的剪贴板项（书签复制/滚动文本复制/外部链接复制）未独立读取系统剪贴板原始内容；`export_markdown` 输出文件、PDF、PNG、`.meowo` 快照、受控标签 fixture 已拉取并解析/检查。截图（`01..80.png`）与拉取文件均在本地 `/tmp/opencode/meowo-device/`，**未提交到仓库**。

---

## 4. 未在真机验证/仍属限制（第二轮+补验后更新）

- **仅一台设备/一个系统**：Pixel 3 XL（Android 15 / API 35，arm64-v8a）。其它品牌/OEM、Android 16/API 36、其它 Android 版本、平板/折叠屏、低内存设备未验证；x86_64 Android 模拟器未运行 Alpha.17（Alpha.11 x86_64 审计模拟器 E2E 仅历史）。
- **无主动触控笔硬件**：压感灵敏度/侧键/悬停未测（压感曲线设置对话框 UI 已用手指操作验证）；完整掌拒/多指误触/触控延迟未系统化测试（仅手指触控/滑动/点击）。
- **SAF/外部应用范围**：未验证云盘或其它 SAF provider、系统分享/其它 viewer 选择（仅系统 chooser→HTMLViewer 打开附件）；未做 PDF 重复名报告 UI、PDF 导出取消/失败路径；PDF 导出范围仅验证 3 页书 All/Current（及单页直存），以及零计数的 annotated/notes/bookmarked 禁用与 custom 可用 UI；未提交多页 custom/annotated/notes/bookmarked 子集导出。
- **PDF 自定义页码标签仅受控 fixture**：已用 2 页 `/PageLabels` fixture 真机验证 `i`/`Ch.5` 标签显示与翻页更新（截图 75/76）；其它复杂/畸形/重复/超长/控制字符/非法树等边界仍仅自动测试覆盖，未在真机构造。
- **未逐项真机验证**：书签复制失败（copyFailed）路径与滚动选择反向/多行/手柄；附件未引用删除/删除竞态；资料库其它排序模式（最近创建/标题 A–Z）、文件夹重命名/删除、永久删除/清空回收站 purge；设置重启持久化及其它 locale/theme 组合（本轮已验证收藏、文件夹新建/移动、回收站移入/恢复、语言/主题即时应答与恢复）；长时稳定性/帧率/PSS/发热/耗电/主动笔延迟未测；系统剪贴板原始内容未独立读回（书签复制/滚动复制/外链复制仅 UI `已复制` 反馈）。
- **Android 7 天临时目录清理（Alpha.15 Kotlin）**：仍仅静态断言 + Dart 测试，真机运行期未验证；原生 `meowo-open` 清理运行期同样未验证。
- **已记录次要观察（未修改源码）**：200% 字体竖屏资料库在打开两个文档标签时，最右标签及关闭按钮被屏幕右缘轻微裁切（约 8 px 可见），无崩溃/异常，横屏 200% 正常；页面正文样式颜色对话框的自定义当前色块 content-desc 显示为 `笔迹颜色` 而非具体颜色名（次要无障碍命名，无功能失败）。
- **性能/稳定性**：未做长时间稳定性、滚动帧率/PSS 真机测量；仅记录两次冷启动时间与操作无崩溃。
- **未提交/发布状态**：验证后源码/测试/产物未改动，`dist/` 哈希不变；未 push、未发布。应用与测试数据仍留在设备上（应用仍安装/运行于资料库、All 3 文档/`alpha17-labels-test` 位于 `DeviceFolder`/书 5 页、`/sdcard/Download/` 测试文件与输出），未清理/未卸载，清理由负责人决定；最终字体 1.0/竖屏/自动旋转恢复，设置恢复 Theme 跟随系统/Language 跟随系统（中文），电池沿用约 7% USB 记录（屏幕可能休眠）。

---

## 5. 结论与文档影响

- Alpha.17 的 `dist/` arm64 debug APK 已在单台 Pixel 3 XL Android 15 真机完成两轮及后续补验。第一轮覆盖：安装启动、SAF PDF/Markdown 导入、阅读 chrome、书内搜索 `Quantum` 3 命中/自动缩放定位/持久搜索条步进与清除、连续滚动、滚动内选择复制、书签添加、书签复制 Markdown、编辑器导出菜单/富 Markdown 渲染、`export_markdown`（未批注书籍头、正文保留、标注计数，Android SQLite JSON1 运行期通过）、手指笔迹/矩形形状/撤销重做/冷启动持久化、附件添加/FileProvider/外部 HTML 查看程序、1 页 PDF 导出、Alpha.16 搜索片段 UI。第二轮 exhaustive 覆盖：内部/外部链接与安全复制弹窗、书签编辑/移除/复制、Alpha.16 6-chip PDF 范围 UI 与 Current 页导出（18,818 B）、PNG 导出（10,826 B）、`.meowo` 快照导出（98,304 B/SQLite schema v2）、页面导航器数字跳转/过滤/插入笔记页（方格）/背景改点阵/复制/删除确认、笔记页拖拽重排、矩形形状/荧光笔/红笔/颜色预设与最近颜色/压感曲线对话框/橡皮擦除与撤销、文本框与正文插入/样式/适应文本框、200% 字体与横屏竖屏（资料库/编辑器/阅读器/搜索/页面导航器）人工回归及日志检查。后续补验：受控 2 页 `/PageLabels` PDF 真机导入后底栏 `i` → 下一页 `Ch.5` 标签显示正常（截图 75/76，仅受控 fixture）；资料库 Recently opened 排序在 3 文档上顺序为 `alpha17-labels-test`、`alpha17-device-test`、`device-notes`（截图 77）并恢复默认最近修改显示 3 文档（截图 78）；收藏 `alpha17-labels-test` 后 Favorites 过滤 `收藏 · 1 个文档`（截图 79）；新建 `DeviceFolder` 并将文档移入后 folder chip 显示 1 文档（回收站期间保留 0、恢复后 1）；移入回收站确认/Trash 过滤 `回收站 · 1 个文档`/恢复后空态 `回收站是空的` 且 All 恢复 3 文档；设置对话框切换 English/Dark 即时生效（截图 80），恢复跟随系统后回中文界面。
- 第二轮后仍属限制/未验证：其它设备/OEM/Android 16 API36/平板、x86_64 模拟器 Alpha.17、主动笔压感/悬停/完整掌拒、云盘与其它 SAF provider/system viewer、PDF 重复名报告与取消路径、多页范围 custom/annotated/notes/bookmarked 子集提交、PDF 自定义页码标签仅受控 fixture（复杂/畸形边界仅自动测试）、书签复制失败路径、滚动选择反向/多行/手柄、附件未引用删除/竞态、资料库其它排序模式（最近创建/标题 A–Z）、文件夹重命名/删除、永久删除/清空回收站 purge、设置重启持久化及其它 locale/theme 组合、长时稳定性/性能 PSS/发热、剪贴板原始内容独立读回、Android 7 天 Kotlin/原生清理运行期，以及已记录的 200% 竖屏多标签关闭按钮轻微裁切和正文样式自定义色块 a11y 命名观察（未修复）。最终设备仍安装并运行于资料库 All 3 文档（`alpha17-labels-test` 位于 `DeviceFolder`）与测试数据，未清理。
- 长期文档已从“Alpha.17 真机未验证”更新为“Pixel 3 XL Android 15 真机两轮验证及后续补验（页面标签/排序/收藏/文件夹/回收站/设置，范围见本报告），其它设备/系统及列明未覆盖项未验证”；Alpha.16/15/14/13/12/11 历史真机未验证记录保持不变。
