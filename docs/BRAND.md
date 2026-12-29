# 品牌规范

BatteryHarbor 的视觉语言：**电池是一座港湾，每个设备都有自己的泊位。**

品牌图标自 2026-11 起改为**单色（纯黑 + 纸白）**，不再使用蓝色位图：App 图标是一块**描边电池**，电池内部下方是**实心海面**，一艘**双帆小船**停在浪里；菜单栏用同一构图，18pt 下省略小船，只留电池与海面。所有转角圆润，线帽全圆。

- 1024 母版：`design/brand/final/harbor-monochrome-1024.png`（squircle 半径 22.37%，纸白 `#FFFFFF → #FBFBFB`，近黑 `#050505`）
- 内置图标：`Assets/AppIcon.icns`
- 菜单栏：`Assets/MenuBarIcon.png` 和 `Assets/MenuBarWarningIcon.png`（template，只有 alpha）

## 配色

色板以 [BoardUI 颜色变量](https://www.boardui.com/zh-hans/components/color) 的 neutral 层级与语义反馈色为底，强调色换成 BoardUI 的四个 accent。所有颜色都通过 `HarborColor` / `ThemePalette` 取用，视图里不写硬编码色值。

| 角色 | 色值 | 用途 |
| --- | --- | --- |
| Canvas | `#F4F5F7` / 深色 `#121214` | 页面底色 |
| Surface | `#FFFFFF` / 深色 `#202024` | 内容卡、设置组 |
| Surface subtle | `#F7F8FA` / 深色 `#26262B` | 内嵌控件底 |
| Ink | `#121212` / 深色 `#F5F5F5` | 标题与关键数字 |
| Secondary | `#5C5C5C` / 深色 `#A8A8A8` | 说明文字 |
| Tertiary | `#8A8A8E` / `#8A8A8E` | 弱提示、计数 |
| Hairline | 黑 8% / 白 14% | 1px 分隔与描边 |
| Harbor Blue | `#437EF7`（深色 `#8DB2FF`） | 默认主题、选中态、交互强调 |
| Lagoon | `#1BB4CE` | 潟湖青主题 |
| Coral | `#E34798` | 珊瑚粉主题（不是警告橙） |
| Iris | `#8554F6` | 暮光紫主题 |
| Battery Low（橙） | `#B26800` / 深色 `#F0A93B` | 20–60%，不随主题 |
| Battery Critical（红） | `#CF0100` / 深色 `#FF6B6B` | < 20%，不随主题 |
| Battery Healthy（绿） | `#009040` / 深色 `#55BA82` | > 60%；也用于充电、授权正常、健康状态点 |

规则：

- **电量三档固定为红 / 橙 / 绿**：`< 20%` 红、`20–60%` 橙、`> 60%` 绿。数字、进度条、hero 圆环与「平均 / 最低电量」统一走这套语义色；主题强调色不再表示电量。
- 主题色只负责选中态、交互强调与设备图标；低电、严重低电、充电、权限失败等语义色固定，避免主题把警告吞掉。
- 珊瑚粉与严重低电红同属暖色，实施时用更深的 critical 红，并保留文案与图形提示，不只靠色相区分。
- 图标是单色线性语言：设备 PNG 以 template 渲染，由 `ThemePalette` 着色；不再内置 Harbor Blue 位图色。
- 深色模式 accent 自动提亮（`Color.adaptive`），内容卡与 Canvas 至少保留一档明度差。

## 桌面与通知中心小组件

四环、电量尺、潮汐和分耳共用系统小组件材质，不叠加壁纸。系统管理外轮廓、透明度和着色模式。全彩模式沿用 `HarborBatteryPalette`，单色模式保留数字、进度和充电闪电。潮汐的双帆位置对应剩余电量。读数不明时隐藏帆船，分件电量缺失时用短横线和虚线轨道。

## 液态玻璃与内容卡

材质分两层，不再一律用玻璃：

- **功能层（玻璃）**：侧栏、菜单栏面板、概览 hero、浮动按钮与布局切换器。它们需要“浮在背景上”，
  所以保留材质 + 渐变描边 + 顶部高光。
- **内容层（纸感）**：设备行、设备卡、显示器卡、设置分组卡。用 `harborCard` →
  material + 强覆盖（浅色 0.72 / 深色 0.56，壁纸下 0.66 / 0.52）+ hairline 描边 + 轻阴影，
  不再叠渐变描边与高光。理由：HIG 明确不要在内容层用 Liquid Glass；系统设置实测正文区也是纯色卡片。
  深色页因此不再退化成灰塑料。

玻璃分三层：背景 → 材质（模糊 + tint）→ 高光 / 描边 / 阴影。只用在需要“浮起来”的层：

- 主窗口：概览 hero、浮动按钮与侧栏走玻璃（`harborGlass`）；内容卡走纸感（`harborCard`），见上一节。顶部的「重新扫描 / 刷新全部」与布局切换器用接近实色的 surface + 阴影，任何壁纸下都保持可读。
- 菜单栏面板使用一块原生玻璃。macOS 26 及以上使用 `NSGlassEffectView(.regular)`，14/15 使用 `NSVisualEffectView`（`.hudWindow` + behind-window）。内容区根据系统外观叠加半透明浅底或深底，开启「降低透明度」或「提高对比度」时使用实色底。面板保留 26pt 连续圆角、无箭头、无边框窗口，贴菜单栏下方 8pt。
- 尊重“降低透明度 / 提高对比度 / 减少动态”，三条分支都要真的实现：
  - 开启**减少动态**时，页面切换使用纯淡入（`.opacity`），设备行错峰入场、圆环扫描、数字滚动和开关/段控弹簧停用。充电条保留静态闪电，停止轨道内的柔光。
  - **降低透明度**：`harborCard` 与 `harborGlass` 改实色 surface，侧栏从 `NSVisualEffectView` 换成实色。
  - **提高对比度**：卡片描边换 `hairlineStrong` 并加粗到 1.5pt，玻璃渐变描边同步提亮，设置行分隔线加粗。
- 离屏截图强制走材质分支（原生玻璃无法被 `cacheDisplay` 合成），并按实测覆盖度近似真机观感。
- **壁纸模式反色规则**：文字颜色跟着「背景的实际明度」走，而不是「有没有图」。`AppearanceStore`
  用 12×12 网格采样图片亮度，再乘上暗度得到有效亮度；> 0.40 判为浅色背景（深色文字），否则深色背景
  （白字）。页面标题、分组标题、分区标题、页脚统一读 `harborInk` 环境值（`standard` /
  `onLightBackdrop` / `onDarkBackdrop` 三套），浅色背景配白色描边光晕、深色背景配黑色阴影。
  卡片内部的文字仍跟随系统外观，与卡片底色一致。

### 菜单栏面板

- 宽度 368pt，高度随内容变化，最高 560pt。头部、在线统计、分隔线、分组标题、设备图标、更新条和底部操作共享左右 16pt 的内容边线。
- `PanelMetrics` 同时决定窗口高度和列表排版。列表上下各留 8pt，分组相隔 8pt，每组标题下留 4pt。普通设备行高 42pt，显示器行高 52pt，行内已经留白，行间无需再加间距。列表超出可用高度时独立滚动，底部操作保持可见。
- 顶部左侧是 `在线数/总数`（含显示器）。右侧只统计有当前电量读数的在线设备。红色优先，显示低于 20% 的台数。其次是橙色，显示 20%–39% 的台数。当前读数均达到 40% 时显示绿色「电量健康」，无有效读数时留空。
- 设备行第二行以时间开头：`17:34 更新`；接收器在线但设备没有信号时显示 `接收器在线 · 25 小时无信号`；接收器断开时显示 `接收器未连接`；均按离线排序。没有读数时只显示 `尚未读取`。
- AirPods / Beats 在右侧按左耳、右耳和充电盒分列显示。保留三列专用尺寸，长设备名优先省略。主窗口与面板共用 `DeviceOrder`，离线设备排在同组在线设备之后。
- 面板显示范围可选「全部设备」（默认）或「仅在线」。切换范围只过滤设备列表，顶部在线数和电量提醒都独立于列表筛选。
- **只显示电量**：2.4G / 蓝牙行没有系统映射开关；映射统一回主界面。显示器保留亮度 / 音量（紧凑的竖向小滑块）。
- 打开/关闭是**一块整体的动效**：窗口 alpha 与玻璃表面的缩放共用同一条曲线（0.24s 进 / 0.16s 出），内部内容没有独立的淡入或弹簧动画，不会出现“卡片先展开、内容后浮现”的两段感。点外部、Esc、失焦或点主界面都会收起。

## 设置页（外观与主题 / 通用设置）

外观与通用设置共用相同的标题、行高和卡片规则。

| 角色 | 字号 / 高度 | 说明 |
| --- | --- | --- |
| 页标题 | 26 bold | `HarborType.pageTitle`，副标题 11.5 |
| 节标题 | 13 semibold | 右侧可带一句 10.5 的说明 |
| 行标题 | 13 medium | `HarborSettingsRow` |
| 行说明 | 11 | 不再出现 9pt；说明文字下限 10pt |
| 胶囊 / 控件标签 | 10.5 | 段控、popup、状态胶囊统一 |
| 设置行最小高度 | 44 / 58 | 单行 / 带说明，长内容允许增高 |
| 分组间距 | 16 | 标题离本组卡片 8，常规卡片圆角 14 |
| 控件高度 | 26 | 段控与 popup 同高；行内小按钮 24 |
| 页头控件 | 30 | 「恢复默认」「刷新全部」「重新扫描」与段控外框同高（`HarborType.headerControlHeight`） |

- **控件语言**：2–4 个选项用 `HarborSegmented`（自绘、带滑动选中），长列表用 `HarborPopup`（原生菜单、闭合态自绘），开关用 `HarborSwitch`。不再混用原生 popup 与原生分段。
- **外观页两种结构**：`预览优先`（默认，顶部一扇 `HarborMiniWindow` 实时预览 + 主题色/壁纸/布局三块）与 `精简`（一行一项，系统设置式）。页头右侧的分段开关切换，写入 `Preferences.appearancePageStyle`。
- **主题色**：四个预设圆点 + 8 个策展色 + 系统取色器，右侧整窗预览；低电琥珀与严重低电红不跟随主题，文案常驻。
- **壁纸**：无壁纸 / 晨雾 / 深海 / 沙丘 / 极夜 / 自己的图片 六格画廊；启用后同一张卡里出现模糊与暗度滑杆。内置壁纸写入 `Preferences.backgroundWash`，与图片互斥。
- **外观模式**：跟随系统 / 浅色 / 深色，写 `NSApp.appearance` 并持久化到 `Preferences.appearanceMode`。
- **权限**：三态（未确定 / 被拒绝 / 已授权）+ 行内动作 + 节标题右侧「n/2 已就绪」；不再用一行「重新请求权限」一次弹三个框。
- **关于**：单行（图标 + 名称 / 版本 + 本地徽章 + 更新日志 + 源码），不再两张卡撑页尾。
- **「登录时启动」默认开启**：`Preferences.autoStart` 在键不存在时返回 true，首次启动即登记登录项；
  开关绑定的是「用户意图」，点击立刻落盘并回读 `SMAppService` 真实状态，因此不会出现点了没反应。
  需要批准或当前副本不在「应用程序」文件夹时，说明文字转琥珀色并在行内出现「打开系统设置」。

离屏渲染：`cacheDisplay` 无法合成材质与原生玻璃，`harborMaterialOnly` 分支用实测填充（深色 0.60 / 浅色 0.82，壁纸模式下 0.88 / 0.92）近似真机观感；否则深色截图会退化成灰塑料。

## 设备状态与操作

- 两个独立状态：`connected` 是接收器 / 主机的连接，`fresh` 是设备最近是否上报。`DeviceOrder.isOnline` 要求两者同时成立（显示器只看 `connected`）。
- 离线文案由 `DeviceOrder.offlineState` 统一生成：接收器在线、设备离线时说明「25 小时没有收到信号 · 上次 22:58」；接收器断开时说明「接收器未连接」；避免把「接收器插着」误判成设备在线。
- 右键设备：重命名、重新读取、映射到系统电量（仅 2.4G 接收器设备）、删除。
- **系统映射放在哪**：映射是「这台设备要不要发布到系统电量」的偏好，不是一个读数。原先每行都摆一个
  开关，等于每行都多一个像设置项的控件，所以改成三选一的设计开关 `MappingAffordance`：
  `.menu`（当前默认）行尾只留一枚状态徽标 —— 已映射是绿色 `battery.100percent.bolt`，未映射是淡描边，
  切换放进右键菜单；`.icon` 同位置换成带底框的图标开关，一次点击切换；`.actions` 行尾收成一簇
  操作（映射胶囊 + 刷新 + 更多），悬停才提亮。蓝牙设备不参与映射，因此没有这一列。
- **分组刷新**：显示器 / 2.4G / 蓝牙 三个分组标题右侧各有一个刷新按钮（`HarborSectionActionButton`），
  对应三套完全不同的数据源（DDC、HID 接收器、CoreBluetooth），不必滚回页头去点「刷新全部」。重命名只改显示名，写入 `DeviceDisplayNames`；删除把稳定 ID 与“删除时是否在线”写入 `DeletedDevices`，列表立即隐藏，并关闭该设备的系统电量映射。
- 「重新扫描」只恢复“删除时在线、扫描时仍在线”的设备；删除时已离线的设备不会被扫描复活，而是在下一次真正连接时自动出现。重命名保留。删除确认框里按设备当前状态写明对应结果。
- AirPods 与 Beats 来自 `system_profiler SPBluetoothDataType -json`（左 / 右 / 盒字段），每 60 秒和手动刷新时更新；iPhone / Apple Watch 不提供电池字段，因此不显示。

## 应用内壁纸与动效

### 四款内置壁纸

四款是**成片**，不是画出来的渐变：晨雾（珍珠丝缎）、深海（青玻璃）、沙丘（雾中沙脊）、
极夜（极光雪原）。前两款与最后一款由生图模型出画面（Qwen Image 3.0 Pro / Gemini 3 Pro Image），
沙丘是水墨方向（GPT Image 2），四张来自三个模型，靠一条统一调色管线洗成一套。

**调色管线**（`design/wallpaper-directions/grade.swift`，可复现）：Lanczos 放大到 2560×1707 →
曝光 / 对比 / 饱和 → 通道级白平衡（浅色两款暖 +2%、深色两款冷 −1.4%）→ 胶片曲线（黑位抬到
0.020–0.028、白位滚到 0.970–0.986）→ 高光光晕（26px 模糊回叠 28%）→ 暗角 0.24–0.46 →
确定性胶片颗粒（soft-light 1.6–2.1%）→ 微对比（unsharp 2.2 / 0.42）。**黑位与高光滚降是四张能
成为一套的关键**：真实胶片不会到纯黑纯白，抬黑之后四张的「空气感」才一致。

**资产**：`Sources/BatteryHarbor/Resources/Wallpapers/wallpaper-<wash>.heic`（2560×1707，q0.85）与
`wallpaper-<wash>-thumb.heic`（640×400，1.4× 中心裁切，给 100×62 的画廊格用）。八张合计 1.3 MB。
`HarborWashAssets` 懒加载并缓存：只有当前选中的壁纸会读全尺寸图，画廊只读缩略图。

**回退**：`swift build` 出来的裸二进制没有 bundle 资源，`HarborWashArtwork` 会自动退回
程序化绘制（`baseGradient` + `blooms` + 构图 + 暗角 + 颗粒），保证开发态不空屏。

- **明度**：`BackgroundWash.nominalLuminance` 记录四张的实测均值（0.73 / 0.12 / 0.78 / 0.31），
  乘上用户设的暗度得到有效亮度，> 0.40 判浅色（深字 + 白色光晕），否则白字 + 黑阴影。
  所以把浅色壁纸的暗度拉到 0.7 时，界面会自动翻成白字。
- **模糊与暗度对内置壁纸同样生效**：`HarborWashBackground` 现在接受 blur / dim，带 overscan
  防止大模糊时窗口边缘发虚。默认暗度 `Preferences.backgroundDimDefault = 0.18`（成片已经压过，
  不需要再盖 30%）。

- 侧栏跟随壁纸：有壁纸时侧栏不再用 `NSVisualEffectView`（它采样的是窗口背后的桌面，会把壁纸压成灰），
  改成一层着色片 —— 浅色背景 `white 0.55`、深色背景 `black 0.42`，颜色随背景明度切换，所以沙丘的
  侧栏是暖奶油色、深海的是冷墨蓝。
- **卡片在有壁纸时加厚**：`harborOnBackdrop` 为真时 `harborCard` 的覆盖度提到 0.80 / 0.84
  （玻璃 0.32 / 0.36）。深色模式下浅色壁纸不再把卡片洗成灰汤。
- 自定义图片：外观页选图，复制到 `~/Library/Application Support/BatteryHarbor/Background.<ext>`，
  路径与模糊 / 暗度写入 `UserDefaults`；原图移动或删除不影响。`HarborCustomBackground` 负责
  `scaledToFill`、模糊、暗度和品牌色渐变。
- 页头可读性：有壁纸时在标题区叠一层 148pt 的柔光（浅色背景白色 0.42 / 深色背景黑色 0.42），
  保证任何图片下标题都有对比度。
- `HarborMotion` 统一主题、壁纸、布局等值变化（0.25s）、悬停（0.16s）和段控选中、列表重排（0.26s 弹簧）。侧栏高亮在目标行就地展开。切换主页面时，新页以完整不透明度从下方 5pt 归位。两处动效均为 0.16s，开启「减少动态效果」时直接就位。电量数字用 `contentTransition(.numericText())`，圆环有自己的弹簧。
- 颜色：`harborAmber = #FF9801`（数字 / 环 / 进度），`harborAmberText = #C46A00`（浅色面上的小号警告文字，深色模式 #FFB340）；红色 / 绿色不变。

## 布局

主窗口 1000×800，最小 920×640。布局使用 `HarborSpacing` 的 4pt 步进，相邻元素之间的空白由共同父容器控制。

| 间距 | 适用位置 |
| --- | --- |
| 4pt | 图标与短标签、标题与紧凑副文 |
| 8pt | 分组标题与内容、同组操作 |
| 12pt | 设备图标与名称、卡片网格、紧凑内边距 |
| 16pt | 独立分组、常规卡片左右内边距 |
| 20pt | 主内容区顶部 |
| 24pt | 主内容区左右和底部、对话框内边距 |

- 标题、可选提示和所属内容放入同一个 `HarborSectionStack`。验收时从文字边缘量到下一块可见内容，同时检查字体行框、控件热区和容器内边距。图标绘制、细分隔线、胶囊和光学对齐可按实际尺寸微调。
- 概览的 7pt 电量条在 22pt 悬停区内居中。数字和图例到色条的可见距离应接近，悬停时保持卡片高度不变。
- 侧栏通高，宽 218pt。分类过多时，中间导航独立滚动，顶部品牌和底部状态卡保持可见。
- 更新弹窗按内容增高，遇到长说明或长错误信息时只滚动正文，标题与操作按钮保持可见。
- 侧栏「工作台」= 概览 + 动态分组。按连接方式：2.4G 设备 / 蓝牙设备 / 显示器；按设备类型：鼠标 / 键盘 / 耳机 / 手柄…，只显示非空分组，并按设备数量从多到少排列。「全部设备」页已移除，避免和概览重复；分组方式在「通用设置 → 侧栏分组」切换并持久化。
- 设备布局：列表（默认）或卡片；两种模式共用同一套 `UIDevice` 和操作，切换只为展示服务。
- 普通设备行最小高度 54pt，未识别接收器行至少 56pt。列表文字与分隔线共用 64pt 起点，由卡片内边距 16pt、图标 36pt、图文间距 12pt 相加得出。数字使用等宽数字字体。

## 图标

| 文件 | 用途 |
| --- | --- |
| `Assets/AppIcon.icns` | App 图标，含 16–1024 全尺寸 |
| `design/brand/final/harbor-monochrome-1024.png` | 1024 母版（icns 的再生成源） |
| `design/brand/final/reference-2026-11.png` | 定稿参考图（描边电池 + 实心海面 + 双帆小船） |
| `Assets/MenuBarIcon.png`、`Assets/MenuBarWarningIcon.png` | 菜单栏普通与低电 template，72×72（18pt @4x） |
| `Assets/DeviceIcons/*.png` | 9 个设备类别字形，256×256，线性 Harbor Blue |
| `design/brand/device-icons/*.svg` | 设备图标矢量源（24 格） |

App 图标与主题色无关：它只使用纸白底与近黑字形，放到浅色/深色 Dock、Finder、面板头部都成立。主题里的 Harbor Blue / Lagoon / Coral / Iris 仍然只作用于应用内 UI。

### 菜单栏

- 18pt 画布内将图形等比放大约 11%。字形由电池轮廓、右端端子和内部海浪组成。
- 「通用设置 → 菜单栏」可选黑白（默认）或彩色。任一在线设备的当前读数低于 20% 时进入低电状态，与面板顶部的低电判断一致。
- 黑白图标由系统着色。低电时用居中的三角感叹号替换海浪。彩色图标沿用海浪字形，正常为绿色 `#16804F` / `#68D5A0`，低电为蜜桃红 `#D45C50` / `#FF9382`，分别适配浅色与深色菜单栏。
- `menubar.swift` 生成两张模板及 `menu-proof.png`，用于核对浅色和深色背景上的 2× 实际尺寸。
- 类别图标在菜单栏里不使用彩色版本。

### 设备类别

设备图标采用**线性语言**：24 格坐标系、1.4 线宽（约为图标本体的 11%）、圆头圆角。源文件是单色线性 PNG；`DeviceGlyph` 用 `.renderingMode(.template)` 渲染，由当前主题着色，因此同一套资源能覆盖四套主题和深色模式。几何参考 [Lucide](https://lucide.dev)（ISC 许可）的设备图标，并按项目线宽重绘；每个图标只保留必要结构（鼠标的顶边连线与滚轮、键盘两行键位、手柄十字键加两点、耳机头梁加耳罩、显示器支架）。

`DeviceIcon` 把类别映射到资源，未知类别回退到 SF Symbol：

| 类别 | 资源 |
| --- | --- |
| Mouse | `mouse` |
| Keyboard | `keyboard` |
| Display | `display` |
| Gamepad | `gamepad` |
| Headset / Headphones / Audio | `headset` |
| Speaker | `speaker` |
| Camera | `camera` |
| Trackpad | `trackpad` |
| Receiver / System | `dongle` |

## 再生成

```sh
# 矢量母版（1024，含帆船）
swift design/brand/tools/appicon.swift master design/brand/final/harbor-monochrome-1024.png

# 逐尺寸渲染图标集（≥128px 带帆船，≤64px 只留潮线）→ icns
swift design/brand/tools/appicon.swift iconset design/brand/final/AppIcon.iconset
iconutil -c icns design/brand/final/AppIcon.iconset -o Assets/AppIcon.icns

# 菜单栏 template（72 / 36 px）与光学尺寸对比板
swift design/brand/tools/menubar.swift design/brand/icons/menubar
cp design/brand/icons/menubar/menu-plain-72.png Assets/MenuBarIcon.png
cp design/brand/icons/menubar/menu-warning-72.png Assets/MenuBarWarningIcon.png

# README 截图（在图形会话中；加 --offscreen 可脱离窗口渲染，滑块与玻璃改用静态绘制）
# $APP --snapshot-demo /tmp/batteryharbor-main-window.png --scene full --size 1000x800
# $APP --snapshot-panel-demo docs/assets/status-panel.png
# $APP --theme lagoon --layout cards --snapshot-demo docs/assets/main-window-cards.png --section devices
# $APP --snapshot-demo docs/assets/appearance.png --section appearance --size 1000x820
#
# themes.png / wallpapers.png 是拼版：先用 --theme / --wash 出四张 920x690（或 1000x800）
# 的单图，再按 20px 外边距、20px 间隔拼成 2x2（带主题名）与横排（带标题与壁纸名）。

# README 横幅与展示板
cd design/brand
swiftc -module-cache-path /tmp/mc -O tools/render.swift -o tools/render
./tools/render hero hero/harborblue-mono.png final/harbor-monochrome-1024.png harborblue \
  "Every battery, one harbor." "2.4G · Bluetooth · DDC · macOS menu bar"
sips -z 520 1600 hero/harborblue-mono.png --out ../../docs/assets/hero.png
```

`design/brand/tools/appicon.swift` 负责母版、iconset 与对比板；`menubar.swift` 负责菜单栏字形和 2× 光学尺寸板。两者都输出精确像素尺寸，不依赖屏幕缩放。

## 设计过程

- 三个方向（Beacon / Berth / Tide）与取舍见 `design/brand/BRIEF.md`。
- 2026-11 的单色改版：先用 `codex/gpt-image-2` 出了四个方向（实心电池 + 港湾水面/帆船、舷窗帆船、灯塔电池、泊位口），再用 `qwen-image-3.0-pro` 与 `wan2.7-image-pro` 复刻「电池 + 水面 + 帆船」。
- 定稿以参考图 `design/brand/final/reference-2026-11.png` 为准：**描边电池 + 实心海面 + 双帆小船**（属于 qwen / wan 的线框家族，而不是 GPT 的实心剪影）。
- 定稿用矢量重画（`appicon.swift` 的 `vectorIcon`），每个尺寸独立渲染：64px 及以上保留小船，32 / 16px 省略；菜单栏 18pt 同样省略小船。生成稿只用于方向对比，留在本地 `design/brand/icons/`（不随仓库分发）。

## 参考

- [Apple：使用图标制作器创建 App 图标](https://developer.apple.com/cn/documentation/xcode/creating-your-app-icon-using-icon-composer)
- [Bjango：Designing macOS menu bar extras](https://bjango.com/articles/designingmenubarextras/)
