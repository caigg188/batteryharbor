<p align="center">
  <img src="./docs/assets/hero.png" width="960" alt="BatteryHarbor：每个设备都有泊位，所有电量汇入同一个港">
</p>

<h1 align="center">BatteryHarbor</h1>

<p align="center"><strong>Every battery, one harbor.</strong><br>
2.4G 与蓝牙外设的电量、外接显示器的 DDC 控制，都在一个菜单栏应用里。</p>

<p align="center">
  <a href="https://github.com/caigg188/batteryharbor"><img src="https://img.shields.io/badge/GitHub-batteryharbor-181717?logo=github" alt="GitHub"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white" alt="Swift 6">
  <img src="https://img.shields.io/badge/version-0.9.0--preview-yellow" alt="0.9.0 preview">
</p>

> **0.9.0 preview** · 菜单栏应用，不常驻 Dock。协议与界面仍在调整，欢迎带着实测数据来提 issue。

## 一眼看全

<p align="center">
  <img src="./docs/assets/main-window.png" width="820" alt="BatteryHarbor 主界面：接入情况概览、显示器 DDC 控制、2.4G 与蓝牙外设电量">
  <br>
  <sub>真实窗口渲染 · 演示数据</sub>
</p>

左边是工作台（概览、2.4G 设备、蓝牙设备、显示器），右边一页看完所有设备：顶部是接入台数与平均电量，下面按分组列出每台设备的电量、更新时间、系统映射开关，显示器直接带亮度和音量滑块。

## 能做什么

**电量**

- **2.4G 外设**：枚举 USB HID 接收器，按 VID/PID、接口号、Usage Page 和报告描述符精确匹配协议，只发只读查询。支持的协议族见下方[「兼容的接收器协议」](#兼容的接收器协议)。
- **系统电量映射**：每台设备一个开关，把有效读数发布到 macOS 配件电源列表；是否显示、何时刷新由系统决定。
- **蓝牙外设**：BLE Battery Service `0x180F / 0x2A19`，键盘、鼠标、耳机等只要广播标准电量就能读到；AirPods / Beats 的左 / 右 / 盒电量另从 `system_profiler` 补齐。只展示，不映射。
- **未识别也能报**：插上一只没有协议实现的接收器时，会显示一条「未识别该接收器的电量协议」的占位行（不可映射、不会去读），配合 `--hid` 直接把 `VID:PID` 和描述符发 issue 即可。
- **刷新策略**：30 分钟 / 1 小时 / 2 小时 / 3 小时，支持单设备刷新。每台接收器各自计时（成功读数后按周期，并在一轮内打散），没读到就 60 秒后重试一轮、最多退避到 120 秒；一轮查询有 2 秒预算，慢设备不会拖住其他设备。
- **设备管理**：右键重命名或删除，删除后点「重新扫描」找回；名称与隐藏状态存在本机，换 USB 口后会自动认回原设备。

**显示器**

- **DDC/CI 控制**：`IOAVService` 读写 VCP `0x10` 亮度与 `0x62` 音量，写入后回读确认，不一致就停用对应滑块。
- **媒体键转发**：每台显示器独立映射，亮度键、音量键、静音键转发给指定屏幕；同时支持内建屏幕亮度同步。

**界面**

- **菜单栏面板**：独立的无边框玻璃面板，在线/总数 + 需要充电数量，设备行显示更新时间，离线设备沉底。
- **侧栏分组**：按连接方式或按设备类型分组，只显示非空分组并按数量排序。
- **主题与布局**：四套主题色 + 系统取色器；一行一台或一台一张卡片；全部即时生效。
- **应用内壁纸**：JPG / PNG / HEIC，复制到 Application Support，可调模糊与暗度；卡片保持液态玻璃，页面文字自动转白。
- **本地优先**：无账号、无遥测、无后台服务，设备状态不出这台 Mac。

## 菜单栏面板

<p align="center">
  <img src="./docs/assets/status-panel.png" width="360" alt="BatteryHarbor 菜单栏面板：在线设备数、需要充电数量、每台设备的更新时间与显示器滑块">
  <br>
  <sub>演示数据 · 面板高度随设备数量收缩</sub>
</p>

点菜单栏图标展开：顶部是「在线 / 总数」和「需要充电」（阈值 10 / 15 / 20 / 25 / 30 可调），下面是按分组排好的设备行，显示器行直接内嵌亮度与音量滑块。面板只读电量，不重复放映射开关。

## 主题与外观

<p align="center">
  <img src="./docs/assets/themes.png" width="880" alt="BatteryHarbor 四套主题：港湾蓝、潟湖青、珊瑚粉、暮光紫">
  <br>
  <sub>同一组数据在四套主题下 · 港湾蓝 #437EF7、潟湖青 #1BB4CE、珊瑚粉 #E34798、暮光紫 #8554F6</sub>
</p>

主题会同时作用于设备图标、进度条、滑块、开关、选中态与主按钮。**电量颜色不跟主题走**：低于 20% 是红、20–60% 是琥珀 `#FF9801`、60% 以上是绿，主题永远不会盖住低电量警告。

<p align="center">
  <img src="./docs/assets/main-window-cards.png" width="400" alt="BatteryHarbor 卡片布局">
  <img src="./docs/assets/appearance.png" width="400" alt="BatteryHarbor 外观与主题设置页">
  <br>
  <sub>卡片布局 · 外观与主题（主题色、应用内壁纸、设备布局、面板说明、恢复默认）</sub>
</p>

## 安装

### 用 DMG

从 [Releases](https://github.com/caigg188/batteryharbor/releases) 下载 `BatteryHarbor-0.9.0-preview.dmg`，打开后把 BatteryHarbor 拖进 Applications。

预览版使用本机开发证书签名、未公证，首次打开需要在 **系统设置 → 隐私与安全性** 里点「仍要打开」。

### 从源码构建

需要 **macOS 14+**、**Xcode 16+ / Swift 6**。

```sh
git clone https://github.com/caigg188/batteryharbor.git
cd batteryharbor

swift test                 # 70 项协议 / 调度 / 蓝牙 / 接收器表 / 电源源 / 偏好测试
./build.sh                 # release 构建 + 组装 .app + 签名
open build.noindex/BatteryHarbor.app
```

装到 `/Applications`：

```sh
ditto --noextattr --norsrc build.noindex/BatteryHarbor.app /Applications/BatteryHarbor.app
xattr -cr /Applications/BatteryHarbor.app
```

### 自己打一个 DMG

```sh
RELEASE=1 ./package-swift.sh release
# → release/BatteryHarbor-0.9.0-preview.dmg
```

脚本先签名再打包，然后把镜像挂回来校验签名、二进制和 `--version`，通过后才把 DMG 放进 `release/`，中间产物留在 `release.noindex/`。

## 第一次启动

1. 应用只在菜单栏，首次启动会打开主窗口；关掉窗口后点菜单栏图标就能回到面板。
2. 读 2.4G 设备需要 **输入监控** 权限。设备行提示「访问被拒绝」时，到 **系统设置 → 隐私与安全性 → 输入监控** 勾选 BatteryHarbor，再重新打开应用。
3. 想让电量出现在系统电池菜单里，打开该设备行右侧的 **映射** 开关。
4. 显示器要在 OSD 菜单里启用 **DDC/CI**，并尽量直连 HDMI / DisplayPort / USB-C；点「刷新全部」拿到有效读数后滑块才可用。
5. 要用显示器媒体键，打开该显示器的 **媒体键与亮度同步**，再点「授权快捷键…」授予辅助功能权限。

一次性弹出全部授权：

```sh
open -a /Applications/BatteryHarbor.app --args --request-permissions
```

查看当前权限状态：

```sh
/Applications/BatteryHarbor.app/Contents/MacOS/BatteryHarbor --diagnose-permissions
# 0 = 已授予，1 = 拒绝，2 = 未确定
```

## 权限

| 权限 | 何时需要 | 用途 |
| --- | --- | --- |
| 输入监控 | 首次读取 2.4G 接收器 | 打开 HID 接口、接收厂商回复 |
| 辅助功能 / 设备控制 | 开启显示器媒体键映射 | 安装 `CGEvent` 监听并转发亮度 / 音量 / 静音 |
| 蓝牙 | 扫描 BLE 电量 | 读取 Battery Service |
| 登录项 | 打开「登录时启动」 | `SMAppService` 注册 |

> TCC 记录绑定签名身份。`build.sh` 优先用本机的 Apple Development 证书，没有证书会退化成 ad-hoc 签名，重新构建后可能要重新授权。

## 实机验证过的设备

| 设备 | 链路 | 状态 |
| --- | --- | --- |
| Logitech PRO X Wireless | HID++ 2.0 `0x1004`，LIGHTSPEED 接收器 | 电量可读，可映射到系统 |
| Logitech G304 | **2.4G（LIGHTSPEED）** · HID++ 2.0 `0x1000`（该型号没有 `0x1004`），nano 接收器 `046d:c53f` | 电量 90% 与 `0x0005` 设备名均可读 |
| ATK A9 Pro / 8K dongle | Compx report 8 | 电量可读，可映射到系统 |
| Keychron K3 Max | BLE `0x180F / 0x2A19` | 只读展示；2.4G 固件不回报电量 |
| 小米蓝牙语音遥控器 | BLE `0x180F / 0x2A19` | 只读展示，归类为「遥控器」 |
| VGN S99 | **2.4G** · Evision 平台 `0x320f:0x5088`，`0xFF1C/0x92` vendor collection，report 4（63 字节） | 电量可读（同 ATK V75X 帧，长度不同） |
| VX2457-2K-PRO | DDC/CI `0x10` / `0x62` | 亮度与音量可读写 |

上面七台是开发机上真正跑过的设备，其余品牌和型号**都没有实机验证**。

**同品牌、相近型号、共享 USB 标识都不等于兼容。** 引擎只认精确的接收器与协议组合，没列出来的型号不会被按品牌整体放开。手上是别的外设时，用 `--hid` 抓一份输出再提 issue，比任何猜测都有用。

## 兼容的接收器协议

下表是 `ReceiverTable` 目前实现的全部协议族。**「已实现」指代码与测试都在，不等于真机验证过**；只有标了 ✅ 的协议族在开发机上实测过。

| 协议族 | 覆盖品牌 / 机型 | 匹配依据 | 状态 |
| --- | --- | --- | --- |
| Logitech HID++ 2.0 | LIGHTSPEED / Unifying / Bolt 接收器全系（GPX、G502、MX Keys、MX Master 等） | `0x046d` + 厂商集合 + HID++ 短报文；知名 PID `c52b/c532/c539/c548`，`c547/c54d` 另按名称与描述符匹配 | ✅ 实机（PRO X Wireless） |
| Compx | ATK / VXE（R1 SE+、X1 Pro、A9 Pro、Fire X 8K）、Pulsar（X2 系列、Xlite V3、CrazyLight）、VGN Dragonfly、Teevolution Terra Pro、Corsair SABRE v2 PRO、Hitscan Hyperlight | report 8，16 字节特性报文 | ✅ 实机（ATK A9 Pro） |
| Razer HyperSpeed | 黑寡妇 V3/V4（含 Mini/TKL）、噬魂金蝎 V2 Pro、毒蝰 V2/V3/V4 Pro、蝰蛇 V3/V4、巴塞利斯 V3 Pro、眼镜蛇 Pro 等 14 款 | 精确 PID + 控制接口号 | ⚠️ 仅代码 + 测试 |
| SteelSeries | Aerox 3 / 5 / 9 Wireless（`0x92`/`0xD2` 双命令）、Prime 系列 | `0x1038` + `0xffc0` 集合；5% 步长 | ⚠️ 仅代码 + 测试 |
| Keychron | Link dongle（`0xd030/d031`，QMK raw HID）、Ultra-Link 8K（M5 / M6，`0xd028`） | raw HID 帧 `0xa7` / `0xb3` | ⚠️ 仅代码 + 测试 |
| AULA | F75 键盘、SC580 鼠标 | `0x3554` / `0x089d` + 报告长度 | ⚠️ 仅代码 + 测试 |
| MCHOSE | K87 V3（QHW 帧）、L7 / M7、A7 V2 Ultra、A5 Pro Max | `0x5253:0x1020` / `0x3837:0x100b` / `0x2023` + report 0x11 / 0x12 | ⚠️ 仅代码 + 测试 |
| ASUS ROG | Azoth / Azoth Extreme / Azoth 96 HE / Falcata / Strix Scope II 96 / Morph 96（OMNI 接收器，含配对键盘名解析）、ROG Harpe II Ace / Extreme | `0x0b05` + 双通道（配对查询 + 键盘通道） | ⚠️ 仅代码 + 测试 |
| Glorious 系 | Glorious Model O Wireless、LAMZU Maya X 8K、WLmouse Beast X 系列 | `0xffff` 集合 + 64 字节特性报文 | ⚠️ 仅代码 + 测试 |
| YJX / XUNSHE | 迅声系鼠标 | `0xa8a5:0x2255` + 描述符签名 | ⚠️ 仅代码 + 测试 |
| VGN S99（Evision 平台） | VGN S99 键盘，以及同平台共用 `0x320f:0x5088` 的机型 | `0xFF1C/0x92` 厂商集合 + report 4（63 字节）；帧 `[seq,seq,0x1a,…]`，电量@7、状态@8 | ✅ 实机（2.4G） |
| ATK V75X（键盘） | ATK V75X 2.4G dongle | 与上一行同帧，但 report 4 为 31 字节 | ⚠️ 仅代码 + 测试 |
| Endgame Gear | XM2w / OP1W 无线接收器 | `0x3367` + `0xFF01` + 64 字节 feature `0xA1`，含状态码与电压 | ⚠️ 仅代码 + 测试 |
| VAXEE / ZYGEN | VAXEE / ZYGEN 无线（含 4K 接收器） | `0x3057` + `0xFF05` + feature `0x0E`，5% 步长 | ⚠️ 仅代码 + 测试 |
| Nordic 方案 | VID `0x1915` 的通用 2.4G 接收器 | `0xFFA0` + 32 字节 feature 5 | ⚠️ 仅代码 + 测试 |
| 标准 HID 电量 | **任何**在描述符里声明 Battery Strength（`0x0006/0x0020` 等）的接收器 | 报告描述符解析，无需私有协议 | ⚠️ 仅代码 + 测试 |

**ATK / VGN 的实测边界**（同品牌不等于全系兼容）：

- ✅ **VGN S99 · 2.4G**：Evision 平台 63 字节帧，实机读到 99–100%
- ✅ **VGN S99 · 蓝牙**：BLE `0x180F / 0x2A19`，实机读到 98–100%
- ✅ **ATK A9 Pro · 2.4G**：Compx report 8，实机读到 85%
- ⚠️ **ATK V75X · 2.4G**：同一帧族的 31 字节版本，只有代码 + 测试，未实机
- ⚠️ **VGN 其他型号**（Dragonfly / VXE R1 / X1 / Fire X 等）：按 Compx 实现，均未实机
- ⚠️ **ATK / VGN 鼠标的蓝牙模式**：多数不暴露 `0x180F`，不在已支持范围

**还没覆盖的场景**（按 Mac 用户基数排）：QMK 系 2.4G 键盘（NuPhy / iQunix / Akko / Ducky / Varmilo / MelGeek）、Corsair Slipstream（K70 / K100 / M75）、HyperX，以及各大厂的 2.4G 手柄与飞行摇杆 dongle。

协议参数来源与致谢：SteelSeries 的 5% 步长与 `0x92`/`0xD2` 双命令、罗技 HID++ 状态位语义参考 [rivalcfg](https://github.com/flozz/rivalcfg) 与 [sanshoku](https://github.com/ushineko/sanshoku)；Endgame Gear / VAXEE / Nordic 的报文参数来自 [2.4G-battery-viewer](https://github.com/yszyszysz233/2.4G-battery-viewer) 的实测表；标准 HID 电量字段的 Usage 列表取自同一项目的 `BATTERY_USAGES`。这些参数都经过我们的解码器重写与测试，**仍全部未在本机实机验证**。

**蓝牙侧的三个盲区**（属能力边界，不是 bug）：BT Classic 键鼠（CoreBluetooth 看不见）、不暴露 `0x180F` 的游戏外设（罗技 G 系蓝牙模式、雷蛇、赛睿）、已配对但未连接的设备（目前不主动扫描广播）。


## 命令行

主窗口关着也能查状态，CLI 和主应用走同一套 Core 代码：

```sh
APP=/Applications/BatteryHarbor.app/Contents/MacOS/BatteryHarbor

$APP --version                  # 版本
$APP --dump 12                  # 等 12 秒，输出设备快照 JSON
$APP --hid                      # 枚举 HID 接口与协议识别结果
$APP --ddc                      # 显示器、DDC 通道与 IORegistry 细节
$APP --probe                    # 罗技接收器逐槽位打印特性表与原始回包
$APP --diagnose-permissions     # 输入监控 / 辅助功能 / 设备控制状态
```

| 参数 | 用途 |
| --- | --- |
| `--dump [秒数]` | 无界面运行一段时间后输出 JSON：无线、显示器、蓝牙、权限 |
| `--hid` | 每个 HID 接口一行：VID/PID、接口号、Usage、传输方式、识别到的协议 |
| `--probe` | 罗技接收器逐槽位诊断：`0x0005/0x1000/0x1001/0x1004` 特性索引、电量原始回包、HID++ 1.0 寄存器读取 |
| `--ddc` | 屏幕、DDC 通道、符号加载结果；不写显示器 |
| `--snapshot-demo <png>` | 用固定演示数据渲染主界面 |
| `--snapshot-panel-demo <png>` | 用固定演示数据渲染菜单栏面板 |

调试原始 HID 帧：

```sh
BB_DEBUG=1 $APP --dump 5 2>hid.log
```

## 已知限制

- **预览适配不等于兼容**：没在真机上跑过的协议，即使代码和测试都齐了也可能被固件差异打回。
- **外设会自动休眠**：休眠或关机时接收器只回错误帧，读不到电量不是 bug；引擎会在 60 秒后重试一轮，并区分「接收器没连」「设备没开机」「未识别协议」三种状态。
- **DDC 不一定透传**：部分 Mac HDMI 端口、扩展坞、KVM、DisplayLink 链路不传 DDC，HDR 也可能锁住亮度。写入或回读失败时控件会自动停用。
- **多显示器按身份匹配**：用 UUID、EDID 型号 / 序列号和 IORegistry 位置定位通道，无法唯一对应时宁可禁用，也不按枚举顺序猜。
- **蓝牙只读**：不参与系统电量映射，也不会伪造充电状态。
- **Keychron K3 Max 只能走 BLE**：2.4G 与有线固件都不回应电量查询。
- **测 2.4G 前先断开蓝牙**：同一台设备同时保持蓝牙链路时，2.4G dongle 的厂商通道可能只回错误帧（实测 VGN S99 对任何命令都回 `01 00 FF`，断开蓝牙后同一条命令立即返回电量）。2.4G 读不到时，先确认设备的蓝牙已断开。

## 开发

```sh
swift test
```

70 项测试，覆盖协议编解码、接收器路由、标准 HID 电量字段、每设备调度与退避、设备身份迁移、蓝牙行状态、电源源发布和外观偏好；用公开报文和构造帧，不碰真实硬件。沙箱或 CI 里如果 SwiftPM 的 manifest 编译被拦，用 `swift test --disable-sandbox`。

协议、开源实现与后续可扩展能力（DPI / 灯效 / 按键）的资料整理见
[docs/PROTOCOL-REFERENCE.md](docs/PROTOCOL-REFERENCE.md)。

```text
Package.swift                     SwiftPM 清单（macOS 14+，Swift 6）
Sources/
  BatteryHarborCore/              无 UI，可单独测试
    BatteryEngine.swift           2.4G 枚举、调度、缓存、系统发布
    ReceiverTable.swift           接收器 -> 协议族，未识别 dongle 的占位行
    Protocols.swift               HID++ / QHW / Compx / Razer / AULA / ASUS / MCHOSE 等编解码
    HID.swift                     IOHIDManager 封装与同步交换
    DDC.swift                     DDC/CI 报文与 EDID 解析
    DisplayController.swift       显示器发现、DDC 通道、媒体键
    BluetoothBattery.swift        BLE 电量读取与缓存
    Preferences.swift             UserDefaults 键与发布 SPI
    Policy.swift                  刷新周期、新鲜度、错误宽限
  BatteryHarbor/                  进程外壳与 SwiftUI
    main.swift                    菜单栏、主窗口、CLI、截图工具
    Theme.swift                   主题、布局、外观持久化
    HarborStyle.swift             设计 token、玻璃、滑块 / 开关 / 圆环
    MainWindow.swift              侧栏与概览 / 设备 / 显示器页面
    DeviceViews.swift             接入情况 hero、设备行与卡片
    SettingsViews.swift           外观与主题、通用设置
    StatusPanel.swift             菜单栏面板内容
    StatusPanelWindow.swift       无边框玻璃 NSPanel
    DeviceStore.swift             Core 快照 -> UIDevice
    DemoData.swift                截图用的固定演示数据
tests/BatteryHarborTests/         70 项 XCTest
Assets/                           应用图标、菜单栏图标、设备字形
docs/BRAND.md                     品牌规范与素材再生成方式
```

几条约定：

- Core 不依赖 SwiftUI / AppKit；协议和策略逻辑放 `BatteryHarborCore` 并补测试。
- 设备回复必须校验长度、ID、序号 / 校验和与取值范围；失败就保留缓存，不伪造读数。
- DDC 写入必须回读确认，失败就停用控件，不用界面遮罩假装已经生效。
- 不加网络请求、遥测、账号系统或后台服务。

README 里的截图都由应用自己渲染，数据来自 `DemoData.swift`：

```sh
$APP --snapshot-demo docs/assets/main-window.png
$APP --snapshot-panel-demo docs/assets/status-panel.png
$APP --theme lagoon --layout cards --snapshot-demo docs/assets/main-window-cards.png
$APP --theme harbor --section appearance --snapshot-demo docs/assets/appearance.png
```

## 许可证

仓库还没有 `LICENSE` 文件，正式公开前会确定许可证。在此之前，仓库内容保留所有权利。

---

<p align="center"><sub>Every battery, one harbor.</sub></p>
