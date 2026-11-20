# BatteryHarbor 交接说明（2026-11-18）

这是 0.9.0 Swift 重写版 + 0.9.0 UI 重构后的状态记录，用于在其他环境继续开发。

产品名为 **BatteryHarbor**；内部 bundle id 为 `io.github.caigg188.batteryharbor`，身份前缀为 `app.batteryharbor.`。TCC 权限与登录项由系统设置授权。

## 代码结构

```
Package.swift                SwiftPM，Swift 6，macOS 14+
Sources/BatteryHarborCore/    无 UI 的底层，可单独测试
  Policy.swift               上报周期、新鲜度、错误宽限
  ReceiverTable.swift        接收器 VID/PID → 协议族（logitech / compx / qhw / aula / …）
  HID.swift                  IOHIDManager 枚举 + 同步 exchange / exchangeVerified / feature report
  BatteryEngine.swift        2.4G 引擎：按接收器分派协议、缓存、状态发布、诊断文件
  BluetoothBattery.swift     CoreBluetooth 0x180F / 0x2A19 + 缓存
  DDC.swift                  DDC/CI 报文编解码
  DisplayController.swift    显示器发现、IOAVService 通道、亮度/音量、媒体键监听、映射
  Preferences.swift          UserDefaults 键与默认值
Sources/BatteryHarbor/        进程外壳
  Theme.swift                四套 BoardUI 主题、自定义色、布局与外观持久化
  HarborStyle.swift          neutral / 语义 token、Liquid Glass 修饰符、滑块 / 开关 / 圆环
  MainWindow.swift           主窗口、侧栏、概览 / 全部设备 / 显示器页面
  DeviceViews.swift          接入情况 hero、显示器卡、设备行 / 卡片、布局切换
  SettingsViews.swift        外观与主题、通用设置、取色器
  StatusPanel.swift          菜单栏面板内容（无映射开关、玻璃由宿主提供）
  StatusPanelWindow.swift    无边框玻璃 NSPanel 控制器（定位 / 收起 / 动画 / 监听）
  DeviceStore.swift          ObjC/IOKit → SwiftUI 的桥
  DemoData.swift             截图 / UI 预览用固定演示数据
  LoginItem.swift            SMAppService 登录项
  main.swift                 AppDelegate + CLI（--dump / --hid / --ddc / --probe / --snapshot…）
docs/PROTOCOL-REFERENCE.md   协议事实、开源实现索引、后续设置能力入口
tests/BatteryHarborTests/     70 项 XCTest（协议 + 策略 + 每设备调度 + 设备身份迁移 + 蓝牙行状态 + 电源源 + 接收器表 + 外观偏好 + 标准 HID 电量）
```

## 常用命令

```bash
swift test                     # 70 项测试
./build.sh                     # release 编译 + 组装 + Apple Development 签名
ditto --noextattr --norsrc build.noindex/BatteryHarbor.app /Applications/BatteryHarbor.app && xattr -cr /Applications/BatteryHarbor.app
```

调试用 CLI（加 `BB_DEBUG=1` 打印收发的 HID 帧）：

```bash
/Applications/BatteryHarbor.app/Contents/MacOS/BatteryHarbor --dump 12     # 设备快照 JSON
/Applications/BatteryHarbor.app/Contents/MacOS/BatteryHarbor --hid         # 接口枚举 + 协议识别
/Applications/BatteryHarbor.app/Contents/MacOS/BatteryHarbor --ddc         # DDC 通道发现细节
/Applications/BatteryHarbor.app/Contents/MacOS/BatteryHarbor --probe       # 对罗技接收器发一帧 HID++
/Applications/BatteryHarbor.app/Contents/MacOS/BatteryHarbor --render out.png              # 离屏渲染主窗口
/Applications/BatteryHarbor.app/Contents/MacOS/BatteryHarbor --render-panel out.png        # 离屏渲染弹出面板
/Applications/BatteryHarbor.app/Contents/MacOS/BatteryHarbor --snapshot-demo out.png       # 主界面截图（演示数据，1000×800）
/Applications/BatteryHarbor.app/Contents/MacOS/BatteryHarbor --snapshot-panel-demo out.png # 玻璃面板截图（演示数据，448×640 画布）
/Applications/BatteryHarbor.app/Contents/MacOS/BatteryHarbor --theme lagoon --layout cards --snapshot-demo out.png
/Applications/BatteryHarbor.app/Contents/MacOS/BatteryHarbor --section appearance --snapshot-demo out.png
/Applications/BatteryHarbor.app/Contents/MacOS/BatteryHarbor --dark --snapshot-demo out.png
/Applications/BatteryHarbor.app/Contents/MacOS/BatteryHarbor --show-panel                     # 打开真实玻璃面板并打印 shown
/Applications/BatteryHarbor.app/Contents/MacOS/BatteryHarbor --show-window                    # 打开主窗口并打印 shown
```

## 已验证（实机）

- 罗技 GPX（046d:c547，slot 1）HID++ 0x1004 电量，实测 94–95%
- ATK A9 Pro（373b:11d9，Compx report 8）电量，实测 95%
- Keychron K3 Max 蓝牙 0x2A19，实测 68%
- 外接显示器 VX2457-2K-PRO：DDC 亮度 51%、音量 54%，与旧版一致
- 状态栏面板可弹出，主窗口正常显示
- 自定义玻璃面板实机弹出（`panel shown=true`），NSGlassEffectView + behind-window 模糊可见；主窗口实机显示，侧栏 / hero / 面板布局正常
- `codesign --verify --strict` 通过；`./build.sh` 产出可运行 app
- 70 项 XCTest 全绿；浅色 / 深色、列表 / 卡片、四主题截图已生成

## 已知问题与坑

- **Keychron K3 Max 不通过 2.4G / 有线报电量**：固件层面不回应，只有 BLE 能读。不要再在这条路上投入。
- **Swift 里 `dlsym(nil, "IOAVServiceCreateWithService")` 返回 NULL**：必须 `dlopen("/System/Library/Frameworks/IOKit.framework/IOKit")` 再取符号，否则 DDC 通道永远 0 个。
- **签名身份影响权限**：TCC 的输入监控绑定签名；`build.sh` 固定用 Apple Development 证书，换成 ad-hoc 会每次重建掉权限。
- **`CFDisplayIsBuiltin` 等返回 `boolean_t`**，Swift 里要 `!= 0`。
- **键盘鼠标会自动休眠**：休眠时接收器只回错误帧，读不到电量不算 bug。引擎在「到点查询但没拿到读数」时 60 秒后重试。
- **`swift test --sanitize=thread` 会把 `.build/debug/BatteryHarbor` 换成插桩版**（自带约 75 MB 的 Sanitizer 区域，启动即 80 MB，而且慢得多）。量内存/性能之前先 `swift build --disable-sandbox` 还原，否则数字全是错的。
- **偏好域**：直接跑 `.build/debug/BatteryHarbor` 用的是另一套 UserDefaults，看不到应用缓存；需要真实缓存时用 bundle 里的二进制。不再有旧域迁移，当前数据都读 `io.github.caigg188.batteryharbor`。
- **`IOPSReleasePowerSource` 必须从 `dlopen` 句柄取**：`dlsym(nil, …)` 看不到 IOKit 的这组 SPI（实测三个符号都只有走句柄才能解析）。之前只有 release 用了 `nil`，于是「取消映射」的电源源永远留在系统电量菜单里，直到会话结束才随进程消失。`PowerSourceTests` 守着这条。
- **监听通道的生命周期**：Keychron Link / YJX 的通道跨轮次常驻，原本在 `listeners.removeAll()` 时既不 `close()` 也不注销回调，`deinit` 还先释放了回调写入的 buffer；现在退出时在扫描线程上逐个 `close()`，接收器拔掉时也会清理，`deinit` 里先 close 再释放 buffer。
- **`stop()` 会中断在途查询**：`HIDChannel.isCancelled` 每 20 ms 轮询一次，避免退出时把每个接收器的超时都等完（以前一次扫描能挂十几秒，`start()`→`stop()`→`start()` 的测试因此超时）。
- **`start()` 可重复调用**：第二次调用不会起第二个扫描循环；`stop()` 是异步的，重启前要等 `isRunning` 变 false。
- **行数据没有百分比就不发布电源源**：充电线模式下设备只报「正在充电」没有百分比，发布 0 % 会在系统菜单里变成一个永久空电池并触发低电量告警。
- **后台线程的空 run loop 会把「等待」变成忙等**：`BatteryEngine.run()` 原本用 `CFRunLoopRunInMode(.defaultMode, 1, false)` 当 sleep。后台 `Thread` 的 default mode 里没有任何 source/timer 时，这个调用**立刻返回**，于是扫描循环一秒跑上千次；加上后台线程没有 autorelease pool，每次扫描的 Foundation 临时对象（`JSONSerialization` + `write(to:)` 的 `_NSJSONWriter`、`NSURL`、`_FileCache`…）全部留到进程结束。实测 34 分钟涨到 17 GB（`heap` 里 276 万个 `_NSJSONWriter`，正好等于扫描次数）。修法：在 run loop 里挂一个「停车」timer 让 mode 非空（顺便保住 Keychron/YJX 的输入回调），扫描体外加 `autoreleasepool`，诊断文件与 UserDefaults 只在行数据变化时写。`EngineCadenceTests` 守住这个回归。

## 品牌图标与面板动效（2026-11-18）

- **图标方向**：`codex/gpt-image-2` 先出了四个方向，`qwen-image-3.0-pro` / `wan2.7-image-pro` 各复刻一版；定稿以 `design/brand/icons/reference-2026-11.png` 为准 —— **描边电池 + 实心海面 + 双帆小船**（线框家族）。
- **生成稿不要直接发货**：线条和帆船在小尺寸下会糊。最终用矢量重画（`appicon.swift` 的 `vectorIcon`），每个尺寸单独渲染：64px 及以上保留小船，32 / 16px 省略；菜单栏 18pt 也省略小船（否则船只是一个黑点）。
- **生成稿查看用 `raster-master`**：黑字白纸可以用亮度 → alpha（0.86 透明、0.46 不透明）合成到纸白底，负空间会透出渐变；但源图边缘有 JPEG 抖动，只适合对比，不适合发货。
- **菜单栏尺寸**：旧 template 的墨迹 13 × 9.5pt，在 22pt 状态栏里偏小。新字形是 15.5 × 8.5pt、stroke 1.4pt；`Assets/MenuBarIcon.png` 为 72×72（18pt @4x），`NSStatusItem` 里仍按 18pt 绘制。
- **App 图标高度**：电池外框从 600×320 加到 600×340，内部留出 20pt 以上的上边距，双帆小船不再被顶边裁掉；iconset 仍是 ≥64px 带船、≤32px 只留海面。
- **面板两段动效的根因**：窗口 alpha/位移由 AppKit 动画，内容又有一层 SwiftUI `scaleEffect + opacity + spring`，后者还晚一个 runloop 触发，于是“卡片先展开、内容再浮现”。现在只保留一层动画：给窗口 contentView 加动画容器，同时对整块玻璃做 alpha + 顶部锚点缩放（0.24s 进 / 0.16s 出），SwiftUI 内容不参与入场动画。
- **玻璃缩放要注意**：缩放的是窗口 contentView 的 layer（玻璃与内容一起），不是 SwiftUI 视图；窗口阴影不会跟着缩放，但 0.24s 内不可见。修改 `StatusPanelWindow.applySurfaceScale` 时不要改成 `panelWindow.animator().setFrame`，宿主的 hosting view 是固定尺寸，会裁切而不是缩放。
- **hero 圆环的两处修正**：进度弧原来用 `Circle().stroke()`，轨道用 `strokeBorder`，弧会向外多出半个线宽，看起来像没对齐 / 被卡片裁掉；现在弧先 `.inset(by: lineWidth / 2)`。另外 hero 的总宽度在 1000pt 窗口下会顶到卡片右缘，已把间距、圆环尺寸收紧并给圆环 `layoutPriority(1)`。
- **圆环入场动画**：`HarborRing` 内部用 `@State drawn`，`onAppear` 从 0 扫到当前值（0.85s easeOut），之后 `onChange` 用 spring 跟随数据更新。
- **电量三档**：`HarborColor.battery(percent:)` 是唯一入口，`<20` 红、`20…60` 橙、`>60` 绿；行、卡片、面板和 hero 都用它。旧的 `level(_:palette:)` 现在只做转发，主题色不再参与电量色。
- **侧栏分组**：`DeviceGroups.swift` 定义 `DeviceGroupKey` / `DeviceGroup` 与 `DeviceStore.groups(for:)`；`DeviceGrouping` 持久化在 `DeviceGroupingStyle`。分组只列非空项，品类按数量降序、同数按 `DeviceCategoryCatalog.rank`；显示器始终走 `.displays` 的 DDC 页。
- **面板信息结构**：顶部只保留 `在线数/总数` 与「需要充电」数量（阈值 `ChargeReminderThreshold`，默认 20，档位 10/15/20/25/30）；设备行第二行是 `HH:mm 更新`，未连接或不在 `fresh` 状态显示 `已离线 · HH:mm`。面板范围 `PanelDeviceScope`（all / online）在「通用设置 → 菜单栏面板」切换。
- **面板高度**：`PanelMetrics` 按可见分组、行高、显示器行和权限提示算出内容高度，最小 372、最大 560；`StatusPanelController.show` 用同一个函数 `setContentSize`，所以不再固定 560、底部也不留空。改行高/留白时两边要一起改。
- **离线排序**：`DeviceOrder.sorted` 把 `connected && fresh`（显示器只看 connected）的排前，其余排后，同一状态保持引擎发布顺序；主窗口的 `HarborDeviceCollection`、显示器列表和面板的 `PanelMetrics.visible` 都走它。

## 本轮 UI 重构的坑

- **原生 Liquid Glass 无法离屏截图**：`.glassEffect` / `NSGlassEffectView` 在 `cacheDisplay` 里会变黑或丢背景。截图 CLI 用 `\.harborMaterialOnly` 强制走 `Material` 分支；真实面板才用原生玻璃。比较截图与真机时不要当成 bug。
- **面板玻璃只能有一层**：之前在 `NSGlassEffectView` 里又叠了 SwiftUI 的 `HarborVisualEffect` + 34% 表面色，结果整个面板变成不透明浅灰，桌面完全透不上来。现在宿主用 `NSGlassEffectView(.regular)`，SwiftUI 背景保持透明；只有“降低透明度”时才画实色。改这里请对着彩色桌面截图验证。
- **主窗口标题栏要忽略顶部安全区**：`fullSizeContentView` + 透明标题栏后，SwiftUI 内容默认仍让出标题栏高度；`MainWindowView` 需要 `.ignoresSafeArea(.container, edges: .top)`，侧栏顶部留 38pt 给原生红绿灯。否则会出现一条灰色标题栏带、内容整体下移。
- **原生 `Toggle(.switch)` 在非 key 窗口 / 截图里是灰色**，且 `.tint` 不可靠；本轮换成自绘 `HarborSwitch`。同理显示器滑块换成 `HarborSlider`，避免离屏截图和实际颜色不一致。
- **面板外点关闭不能只靠 global monitor**：键盘全局监听需要辅助功能授权，鼠标事件在部分环境也不稳定。现在的兜底是 `hidesOnDeactivate` + 本地监听 + 点主界面隐藏；状态栏按钮点击用坐标排除，避免“刚关又被按钮重新打开”。
- **`ColorPicker` 在 macOS 的默认控件太宽**，会压住“自定义…”文字；改成自绘圆形色块 + `NSColorPanel.shared`，由 `ColorPanelController` 转发颜色。
- **旧窗口尺寸**：主窗口 autosave 名改为 `BatteryHarborMainWindow`，避免继承 720×720 的旧布局；老用户首次打开会得到 1000×800。

## Apple 音频、设备管理与应用内壁纸（2026-11-19）

- `AppleBattery.swift`：`AppleBatteryScanner` 每 60 秒在后台跑 `/usr/sbin/system_profiler SPBluetoothDataType -json`，解析 `device_batteryLevelLeft / Right / Case`（也兼容 `device_batteryLevel`），生成 `UIDevice(kind: .bluetooth, category: "Headset")` 并写入 `batteryDetail`；连接状态取自 `device_connected`。在 `DeviceStore.reload` 里按名字去掉重复的标准 BLE 行后合并。iPhone / Apple Watch 没有电池字段，不处理。
- `DeviceOrder.offlineState` 区分「接收器在线、设备离线」与「接收器未连接」，并用 `signalAge` 生成「25 小时 / 35 分钟 / 3 天」；主窗口行、卡片与面板共用。
- 设备管理：`Preferences.deviceNames`（`DeviceDisplayNames`）与 `Preferences.deletedDevices`（`DeletedDevices`，值为删除时是否在线）；`DeviceStore.renameDevice / deleteDevice / rescan`，删除状态机在 `BatteryHarborCore/DeviceDeletion.swift`。右键菜单在 `HarborDeviceRow` / `HarborDeviceCard`，重命名 sheet 为 `RenameDeviceSheet`；rescan 按钮在 `HarborRescanButton`（概览、分组、显示器页头）。
- 应用内壁纸：`AppearanceStore.setBackgroundImage / clearBackground` 复制到 Application Support；`HarborCustomBackground` + `harborOnPhoto` 环境值；设置卡在外观页 `backgroundSection`。快照 store（`persist:false`）不会加载用户背景。
- 动效：`HarborMotion`（selection / hover / list）；侧栏 `navSelection` matched geometry；`HarborDeviceCard` hover；列表 `ordered.map(\.id)`。
- **页面切换不要整页淡入淡出**：之前 `page` 上挂 `.transition(.opacity + .scale)` 和 `.animation(value: router.section)`，切「概览 ↔ 显示器」时新旧两页的标题和右上角按钮会重叠半透明，看起来像整页闪一下；而「2.4G ↔ 蓝牙」是同一个页面只换数据，所以不会。现在 `page` 用 `.transition(.identity)` 一帧换完，标题和按钮直接换文字/内容，与分组切换一致。
- 颜色：`harborAmber #FF9801`，`harborAmberText #C46A00`；小号警告文字用后者。
- **所有卡片统一玻璃**：`harborCard` 现在转发到 `harborGlass`（0.44 tint），`HarborGlass` 在 macOS 26 的 glass 上叠加 0.32 的 `HarborColor.surface` 薄纱；深色壁纸下文字仍可读。主题卡、布局卡、设备卡、显示器卡、设置卡都走这一层。
- **顶部控件不透明化**：`HarborGlassButtonStyle`（重新扫描 / 刷新 / 移除等）从 `.ultraThinMaterial + 0.18 tint` 改成 `surface.opacity(0.96) + 阴影`；`HarborLayoutSwitcher` 与外观页“自定义…”胶囊同样提高表面不透明度。
- **壁纸滑块与窗口拖动冲突**：主窗口 `window.isMovableByWindowBackground` 从 true 改为 false；窗口仍可从标题栏拖动，但拖 Slider 不会再带走整窗。
- **蓝牙图标**：SF Symbols 没有 `bluetooth`，`BluetoothRune` 使用标准符文路径（两条对角线贯穿全宽 + 竖线），`9.2 × 13.6pt`、stroke 1.5、圆头，视觉宽度与 2.4G 天线、显示器图标对齐。改字形时别把对角线缩回 0.42 宽，否则会显得又小又细。
- **命名清理**：`legacy/objc`、`docs/YJX-XUNSHE.md`、`backup/` 与 `Preferences` 的旧域迁移代码均已删除；README/HANDOFF 不再包含旧产品名。
- **外观页**：用户可见标题从“背景图片”改为“应用内壁纸”，并去掉 Magpie 类比；设置键 `BackgroundImagePath` 等保持不变，旧壁纸继续可用。
- **GitHub 卡片**：通用设置 → 关于底部是 `HarborGitHubCard`（`owner / repo` 面包屑 + 一行说明 + 「打开」胶囊），地址常量在 `HarborProject` 里，点卡片开浏览器、右键复制地址。仓库公开前点击会 404，属于预期。
- **Octocat 是矢量**：`GitHubMark` 用 Octicons 的 24 × 24 官方路径，配一个 ~130 行的 `SVGOutline` 解析器（支持 M/L/H/V/C/S/Q/T/Z，不支持圆弧）。GitHub 品牌规范要求图形只用单一纯色、不缩放变形、不加阴影，所以猫永远是 `ink`（暗色卡上是白），颜色只给容器。解析器有个坑：`.6.113` 是两个数，tokenizer 里第二个小数点必须结束当前数字，否则整条路径塌成一小块。
- **卡片方向选型**：做过 A 官方单行 / B clone 地址条 / C 仓库信息卡 / D GitHub 暗色卡 / E 设置行 五版，最终选 A —— 和上方版本卡的图标方块语言一致，信息量刚好。渲染图留在 `design/brand/preview/github-card-*.png`（不进 Git）。

## 引擎优化（2026-11-19 起）

这一轮只动 `BatteryHarborCore` 与 `DeviceStore` 的发布路径，目标是把「能读」变成「读得快、读得准、坏掉也说得清」。

- **HID++ 错误帧即时终止**：接收器在空槽位其实 10 ms 就回 `10 <slot> 8f 00 0d …`（HID++ 错误帧，pseudo feature `0x8f`）。`HIDChannel.exchange(exchangeVerified)` 新增 `reject:` 回调，匹配 `Logitech.isError(data, slot:subID:)` 后立刻置 `rejected`、返回 `kIOReturnNotFound`，不再等三个超时。实测罗技一次到期查询从 **36 帧降到 6 帧**；`isError` 必须同时校验 slot 与 subID，避免上一请求的错误帧取消当前请求。
- **按设备调度 + 时间预算**：`BatteryEngine` 从「一个全局 `lastQuery` + 一次扫描查完所有接收器」改成 `jobs: [physical: Job]`，每个接收器各自 `dueAt`。`drain()` 每轮最多 2 秒（`passBudget`），没轮到的留在下一 tick（1 秒）继续。成功读数 → 下一周期 + 0…60 秒抖动；没读到 → 60 秒后重试、按失败次数退避到最多 120 秒（`ReportPolicy.nextDue`）。实测两次重试区间中间不再空转。
- **枚举与查询缓存**：设备列表 10 秒重建一次（`enumerateInterval`），其余 tick 只处理到期项；罗技 feature index（`0x1004/0x1000/0x0005`）与设备名/品类缓存在 `features` / `names`，命中后不再每轮重问。缓存 index 失效（重新配对）时 `readLogitechBattery` 会清缓存重解析一次。
- **设备身份迁移**：拔下换 USB 口会改变 `locationID`（绑定在 `physicalID` 里）。`adoptableIdentities(known:present:)` 在同 `vid:pid` 且**恰好一个**旧端口组、**恰好一个**新接收器时才迁移，并把映射开关、改名、隐藏记录一起搬过去；两个同型号接收器同时在场时放弃，不猜。已迁移数据在 `migrate(identity:to:physical:)` 内一并更新 `UserDefaults`。
- **蓝牙生命周期**：`BluetoothBattery` 分离「链路状态」与「读数新鲜度」。`connected` 取 `CBPeripheral.state`，不再用读数年龄推；断开/失败立即移除对象，下次唤醒重新 `connect` 并 `discoverServices`；每 60 秒对已连接设备重读一次 `0x2A19`，覆盖只应答 read 不回 notify 的设备。行的判定抽成纯函数 `BluetoothBattery.row(identity:entry:linked:now:)` 供测试。
- **未识别接收器**：`ReceiverTable.looksLikeReceiver` 只对厂商 Usage Page、名字含 receiver/dongle、且没有任何接口被识别的设备生效，生成一条 `Accessory` 行、`selectable=false`、状态提示「可导出诊断反馈」；不会打开或查询它。
- **罗技接收器识别补充**：除 product 名含 "receiver" 外，Unifying `0xc52b` / `0xc532`、Bolt `0xc548`、Lightspeed `0xc539` 这些可能没有产品串的 PID，也接受——前提是描述符里真有 6 字节的 HID++ report `0x10`。
- **品类不再丢设备**：`0x0005` 设备类型 1（遥控器）、6+ 等未知类型回退成 `Accessory`（`Logitech.category(forType:)`），不再因为 `Unknown` 被 `store()` 丢弃；新增 `Joystick`（飞行摇杆）品类。旧缓存把设备记成 `Accessory` 时，新协议认清后会覆盖。
- **UI 发布去抖**：`DeviceStore.reload()` 先算好三组数组再比较赋值（`assign(_:_:)`），1 Hz 的空闲刷新不再每秒重绘整窗；`customize` 不再写 `@Published` 自身。

测试：`EngineSchedulingTests`（9 项：退避、抖动、身份提取/迁移/歧义）、`ReceiverTableTests`（新增 2 项：知名 PID 需 HID++ 集合、未识别 dongle）、`ProtocolTests`（新增 2 项：错误帧识别、品类回退）。共 49 项全绿。

## 兼容性对照开源实现（2026-11-19 第二批）

对照了三个开源项目的实现来校正与扩充协议，**全部只验证到解码层，未在本机实机验证**。

- **SteelSeries 修正**：原实现只认 `0xD2`，把 `0x92` 当无关报文拒绝。rivalcfg / sanshoku 都说明 `0x92` 是 Aerox / Prime 的旧命令、`0xD2` 是现命令，二者应答同构——五步长 `((v & 0x7f) - 1) * 5`，0 值解出 −5 是「空应答」不是空电池。现在 `SteelSeries.commands = [0x92, 0xD2]`，`decode` 同时接受两者，`query(command:)` 供引擎逐个尝试。
- **罗技 HID++ 状态位**：原实现 `bytes[2] < 4` 只放行 0–3，把状态 4（慢速充电）当非法。按 sanshoku / Linux `hid-logitech-hidpp` 的语义，1/2/4 都是充电、3 是满、5–7 是故障（温度 / 充电异常）应拒绝。抽出 `isCharging / isFull / isErrorStatus`，`decodeBattery` 改用它们。**注意这一改动让 `[40, 8, 4]` 从「拒绝」变成「充电」，原测试断言已同步修改。**
- **标准 HID 电量字段（新增兜底策略）**：`StandardBattery.field(in:)` 解析报告描述符，找 `0x0006/0x0020`（Battery Strength）、`0x0085/0x0065|0x0066|0x0001` 这类标准 usage，要求单字节字段、逻辑最大值 1–255，取 Feature 主项。命中后 `ReceiverTable` 生成 `.standardHID` profile，引擎用 `featureQuery` 读一个字节再按逻辑最大值缩放。这是**唯一不依赖任何厂商私有协议**的路径，覆盖没人逆向过 dongle。它排在 `modernProfile` 最末，只有前面所有精确匹配都落空才生效，且要求 `usagePage >= 0xff00` 或 `0x0006`，不会去碰普通鼠标/键盘的输入集合。
- **三家新协议**（参数来自 `2.4G-battery-viewer` 的实测表）：Endgame Gear（`0x3367`/`0xFF01`/feature `0xA1`，状态码 0x01 有效 / 0x03 忙 / 0x07 不支持 / 0x08 休眠，电量@16、电压@17–18，首读只唤醒需重发）；VAXEE（`0x3057`/`0xFF05`/feature `0x0E`，5% 步长）；Nordic 通用（`0x1915`/`0xFFA0`/32 字节 feature 5，电量@9）。
- **踩坑记录**：报告描述符解析里 Logical Maximum 的 HID 全局项标签是 **0x2**（不是 6，6 是 Unit），Logical Minimum 是 1。最初写成 5/6 导致标准电量字段永远解析不到，靠 `testStandardBatteryDescriptorParsing` 抓出来。
- 测试：57 项（新增 Endgame / VAXEE / Nordic 解码、标准电量描述符解析与缩放、罗技状态位全覆盖）。`--hid` 实机确认本机两个接收器识别结果与改动前一致，没有误认。

## 实机：G304 与小米遥控器暴露的两个 bug（2026-11-19 晚）

用户接入 Logitech G304（2.4G，nano 接收器 `046d:c53f`）与小米蓝牙语音遥控器后实测，发现并修复两个真问题。

- **`channel.rejected` 是粘性状态，导致 G304 偶发读不到**。`HIDChannel.rejected` 在每次 `exchange` 开头清零，但会一直保留到下一次收发；`queryLogitech` 里用 `if reading != nil || channel.rejected { break }` 决定是否继续试下一个电量特性。G304 只有 `0x1000`、没有 `0x1004`，查询 `0x1004` 时接收器回错误帧把 `rejected` 置 true，于是**直接跳过 `0x1000`**。能不能读到取决于那次查询是“快速报错”还是“超时”——实测清空缓存后必现读不到，而用户先前那次碰巧读到了 90%。
  - 修法：新增 `FeatureProbe { index / absent / rejected }` 与 `BatteryProbe { reading / absent / rejected }`，把「特性不存在」和「槽位没设备」拆成两种结果；两个电量特性无论前一个是否被拒都要试。`probeFeature` 不再让通道级 `rejected` 外溢到调用方的控制流。
  - 实机证据：`11 01 00 0d 00`（0x1004 不存在）→ `11 01 00 0d 05`（0x1000 = index 5）→ `11 01 05 0d 5a 32 00`（0x5a = 90%）。名称走 `0x0005` → index 3。
- **小米遥控器被分到「键盘」组**。BLE 遥控器通常枚举成 Keyboard HID（usage page 1 / usage 6），`BluetoothBattery.category(forProduct:)` 按 usage 判定就会归成 Keyboard，图标和分组都不对。
  - 修法：新增 `looksLikeRemote(_:)`（`遥控` 或整词 `remote`，并排除名字里含 mouse/keyboard 的），命中则归为新的 `Remote` 品类；`DeviceCategoryCatalog` 与 `UIDevice.symbol` 同步（SF Symbol `appletvremote.gen1`，已确认 macOS 上存在）。
  - 同时把 `didUpdateValueFor` 里的品类改成**每次重算**（按产品名缓存，代价可忽略），这样旧版本存下的错误品类会自愈，不用清缓存。实测缓存从 `Keyboard` 变为 `Remote`。
- **附带**：`ReceiverTable` 的罗技知名接收器 PID 补上 `c53f`（G304 的 nano 接收器，实测带 HID++ 短报文）；`--probe` 从“发一帧”扩成逐槽位协议诊断（特性索引 + 原始回包 + HID++ 1.0 寄存器 0x07/0x0D），已写进 README 命令行表。
- 测试：57 → 66，新增 G304 捕获回包、遥控器命名判定。

## VGN S99 的 2.4G 电量（2026-11-19 深夜）

- **现象**：S99 插上 2.4G dongle 后，2.4G 页什么都不显示（连占位行都没有），只能看到蓝牙那条。
- **dongle 身份**：`320f:5088`，产品串 “VGN S99 2.4G Dongle”。两个接口的**主 Usage 都是键盘（0x0001/6）**，但接口 1 的描述符里还有一个次级厂商集合 `06 1c ff 09 92`（Usage Page `0xFF1C` / Usage `0x92` / Report ID 4，63 字节输入+输出）。`0x320F` 是 Evision 半导体平台 VID，VGN / ATK / CIDOO / IQUNIX / Ajazz / EPOMAKER 共用。
- **两个坑**：
  1. `looksLikeReceiver` 原来要求主 Usage Page ≥ 0xFF00，键盘形态的 dongle 因此被整个跳过，连占位行都没有。改为：名字含 receiver/dongle **且**描述符里出现任意厂商 Usage Page（`hasVendorCollection`）就算接收器。注意还必须把它的 physicalID 插入 `present`，否则占位行会显示“接收器未连接”。
  2. 协议本身：**VGN S99 复用 ATK V75X 的帧**（`[seq_lo, seq_hi, 0x1a, 0,0,0,0]`，电量在 payload[7]、状态在 payload[8]），只是报文长度是 **63 字节而不是 31**。`ATKKeyboard.query/decode` 增加 `length` 参数，`ReceiverProfile` 增加 `payloadLength`。
- **探测过程的关键教训**：键盘还连着蓝牙时，向 2.4G vendor collection 发任何命令都只回 `01 00 FF`（所有命令字 0x00–0x20 都一样）；切到纯 2.4G 后再发，`0x1a` 立刻返回 `04 01 00 1a 00 00 00 00 64 00`（100%）。**测 2.4G 协议前必须确认蓝牙链路已断**，否则会误判成“不支持”。
- **实机结果**：VGN S99 2.4G 读到 100%，品类 Keyboard，名称显示 “VGN S99”。
- 测试：70 项（新增 63 字节 ATK/VGN 编解码、VGN dongle 匹配、键盘形态 dongle 的占位判定）。

## 尚未完成 / 可继续的方向

- QMK 系 2.4G 键盘（NuPhy / iQunix / Akko / Ducky / Varmilo / MelGeek）：`KeychronLink` 的 `0xa7` 帧已是现成骨架，但各家帧格式不同，需要实机抓帧后再抽成可配置帧，不要按品牌整体放开。
- Corsair Slipstream（K70/K100/M75）、HyperX、手柄与飞行摇杆的 2.4G dongle：目前没有协议实现，遇到时先用 `--hid` 抓 `VID:PID + 描述符` 提 issue。
- 蓝牙侧的三个结构性缺口：BT Classic 键鼠（CoreBluetooth 看不见）、不暴露 `0x180F` 的游戏外设、已配对但未连接的设备（未用 `scanForPeripherals`）。
- 多显示器：DDC 通道匹配按 Location / 端口属性推断，多屏同型号时可能无法唯一匹配，需要实测补充。
- 外观页仍有较多留白；可以再加“面板实时预览 / 快捷键”卡片，但要先确认是否值得增加维护面。
- 自定义取色器的 `NSColorPanel` 目标在视图销毁时没有显式清理；当前外观页是常驻导航页，风险很低，后续可加 `onDisappear`。
- DMG 需要在有完整磁盘访问的终端执行：`RELEASE=1 ./package-swift.sh release`。
