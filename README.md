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
- **设备管理**：右键重命名或删除。在线设备删除后可点「重新扫描」找回；离线设备删除后重新扫描不会复活，要等它再次真正连接时自动出现。名称与删除状态存在本机，换 USB 口后会自动认回原设备。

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

swift test                 # 78 项协议 / 调度 / 删除策略 / 蓝牙 / 接收器表 / 电源源 / 偏好测试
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

## 真机测试

下表是开发机上真正接过的设备。**没列出的型号都没有实机验证。**

| 设备 | 2.4G | 蓝牙 | 电量读取 | 实测记录 |
| --- | :---: | :---: | :---: | --- |
| Logitech PRO X Wireless（GPX） | ✅ | — | ✅ | LIGHTSPEED 接收器，HID++ `0x1004` |
| Logitech G304 | ✅ | — | ✅ | nano 接收器，HID++ `0x1000`（该型号无 `0x1004`） |
| ATK A9 Pro | ✅ | — | ✅ | Compx report 8 |
| VGN S99 | ✅ | ✅ | ✅ | 2.4G：Evision 平台 63 字节帧；蓝牙：BLE `0x180F / 0x2A19` |
| Keychron K3 Max | ✅ | ✅ | ✅ | BLE `0x180F / 0x2A19` 60–63%；2.4G Link 接收器 `3434:d031` 连接正常，但无电量、无 Raw HID 应答 |
| 小米蓝牙语音遥控器 | — | ✅ | ✅ | 归类为「遥控器」，不误判为键盘 |

说明：

- 「2.4G」「蓝牙」打勾表示该连接方式做过真机测试；「电量读取」表示至少一条已测链路能读到电量，具体哪条见实测记录。
- 同一台设备两种连接都测过就同时打勾。
- 显示器单独测试：VX2457-2K-PRO（HDMI / DisplayPort，DDC），亮度与音量可读写。

### Keychron K3 Max（蓝牙 / 2.4G，2026-11-20 实测）

- **蓝牙**：设备 `3434:0A38`，固件 `0.2.2`。`--ble` 读到型号 `Keychron K3 Max`、序列号、制造商 `Keychron`；电量走标准 Battery Service `0x180F / 0x2A19`（read + notify），多次采样稳定在 60–63%；系统蓝牙菜单本身不显示这行电量，应用是直接读 GATT。
- **2.4G**：Keychron Link 接收器 `3434:d031`，接收器固件 `c.3.0`。接收器协议 `0xB1/0xB2/0xB3` 可读，`0xB2` 返回 `3434:0000 status=1`（在线）；但状态里只有 VID/PID/在线位，没有电量字段。
- **2.4G 电量/控制**：`0xFF60/0x61` Raw HID 接口存在，但 `0xA0 / 0xA1 / 0xA2 / 0xA3 / 0xA4 / 0xA7.01 / 0xA7.31 / 0xAB.05 / 0xAB.08 / 0xC0.01` 全部超时；`--dump` 读不到电量。**原厂固件下 2.4G 不支持电量上报，也没有可用的改键/灯效通道**；电量只能走 BLE，改键/宏/背光只能走有线 USB。
- 根因、协议证据和社区自定义固件方案见 [PROTOCOL-REFERENCE 3.9](docs/PROTOCOL-REFERENCE.md#39-keychron-k3-max-的-24g实机-2026-11-20)；本项目不采用刷机方案。

## 兼容的接收器协议

按协议组列出已实现的接收器类型。**「支持」指代码里有对应解码器，不等于真机验证过**；真机结果见上一节。

| 协议组 | 支持的设备 |
| --- | --- |
| Logitech HID++ 2.0 | LIGHTSPEED / Unifying / Bolt 接收器；PRO X Wireless、G304、G502、MX Keys、MX Master 等 |
| Compx | ATK / VXE（R1 SE+、X1 Pro、A9 Pro、Fire X 8K）、Pulsar（X2 系列、Xlite V3、CrazyLight）、VGN Dragonfly、Teevolution Terra Pro、Corsair SABRE v2 PRO、Hitscan Hyperlight |
| Evision 平台 | VGN S99、ATK V75X，以及同平台共用 `0x320F` 的 CIDOO / IQUNIX / Ajazz / EPOMAKER 机型 |
| Razer HyperSpeed | 黑寡妇 V3/V4（含 Mini / TKL）、噬魂金蝎 V2 Pro、毒蝰 V2/V3/V4 Pro、蝰蛇 V3/V4、巴塞利斯 V3 Pro、眼镜蛇 Pro 等 14 款 |
| SteelSeries | Aerox 3 / 5 / 9 Wireless、Prime 系列 |
| Keychron | Link dongle（K3 Max 实测仅接收器状态，无电量）、Ultra-Link 8K（M5 / M6） |
| AULA | F75 键盘、SC580 鼠标 |
| MCHOSE | K87 V3、L7 / M7、A7 V2 Ultra、A5 Pro Max |
| ASUS ROG | Azoth / Azoth Extreme / Azoth 96 HE / Falcata / Strix Scope II 96 / Morph 96、Harpe II Ace / Extreme |
| Glorious 系 | Glorious Model O Wireless、LAMZU Maya X 8K、WLmouse Beast X 系列 |
| YJX / XUNSHE | 迅声系鼠标 |
| Endgame Gear | XM2w / OP1W 无线接收器 |
| VAXEE / ZYGEN | VAXEE / ZYGEN 无线（含 4K 接收器） |
| Nordic | VID `0x1915` 的通用 2.4G 接收器 |
| 标准 HID 电量 | 任何在报告描述符里声明 Battery Strength（`0x0006/0x0020` 等）的接收器 |

匹配依据（VID/PID、Usage Page、报告描述符、报文长度）和逐型号协议细节见 [docs/PROTOCOL-REFERENCE.md](docs/PROTOCOL-REFERENCE.md)。

**同品牌不等于全系兼容**：ATK V75X 的 31 字节帧、VGN Dragonfly / VXE R1 等走 Compx 的鼠标，目前都只有代码 + 测试，没有实机。

**还没覆盖的场景**（按 Mac 用户基数排）：QMK 系 2.4G 键盘（NuPhy / iQunix / Akko / Ducky / Varmilo / MelGeek）、Corsair Slipstream（K70 / K100 / M75）、HyperX，以及各大厂的 2.4G 手柄与飞行摇杆 dongle。

协议参数来源与致谢：SteelSeries 的 5% 步长与 `0x92`/`0xD2` 双命令、罗技 HID++ 状态位语义参考 [rivalcfg](https://github.com/flozz/rivalcfg) 与 [sanshoku](https://github.com/ushineko/sanshoku)；Endgame Gear / VAXEE / Nordic 的报文参数来自 [2.4G-battery-viewer](https://github.com/yszyszysz233/2.4G-battery-viewer) 的实测表；标准 HID 电量字段的 Usage 列表取自同一项目的 `BATTERY_USAGES`。上述 SteelSeries / Endgame Gear / VAXEE / Nordic 的参数都经过解码器重写与测试，但**仍未在本机实机验证**。

**蓝牙侧的三个盲区**（属能力边界，不是 bug）：BT Classic 键鼠（CoreBluetooth 看不见）、不暴露 `0x180F` 的游戏外设（罗技 G 系蓝牙模式、雷蛇、赛睿）、已配对但未连接的设备（目前不主动扫描广播）。


## 命令行

主窗口关着也能查状态，CLI 和主应用走同一套 Core 代码：

```sh
APP=/Applications/BatteryHarbor.app/Contents/MacOS/BatteryHarbor

$APP --version                  # 版本
$APP --dump 12                  # 等 12 秒，输出设备快照 JSON
$APP --hid                      # 枚举 HID 接口与协议识别结果
$APP --ble 8                    # 列出已连接 BLE 设备的 GATT 服务与可读特征
$APP --keychron                 # Keychron Link 接收器：Raw HID 命令与接收器状态
$APP --ddc                      # 显示器、DDC 通道与 IORegistry 细节
$APP --probe                    # 罗技接收器逐槽位打印特性表与原始回包
$APP --diagnose-permissions     # 输入监控 / 辅助功能 / 设备控制状态
```

| 参数 | 用途 |
| --- | --- |
| `--dump [秒数]` | 无界面运行一段时间后输出 JSON：无线、显示器、蓝牙、权限 |
| `--hid` | 每个 HID 接口一行：VID/PID、接口号、Usage、传输方式、识别到的协议 |
| `--ble [秒数]` | 列出已连接 BLE 设备的 GATT 服务 / 特征 / 可读值（只读，不发写；新设备接入时用） |
| `--keychron` | Keychron Link 接收器只读诊断：`0xFF60` Raw HID 命令（`0xA0–0xC0`，含电池/状态探测）与 `0xB1/0xB2/0xB3` 接收器状态 |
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
- **Keychron K3 Max 只能通过 BLE 读电量**：2.4G 接收器能确认键盘在线（`0xB2` 槽位 status=1），但原厂固件没有电量上报；BLE 不提供充电状态、改键或灯效控制，QMK/VIA 配置仅限有线 USB。详见 [PROTOCOL-REFERENCE 3.9](docs/PROTOCOL-REFERENCE.md#39-keychron-k3-max-的-24g实机-2026-11-20)。
- **测 2.4G 前先断开蓝牙**：同一台设备同时保持蓝牙链路时，2.4G dongle 的厂商通道可能只回错误帧（实测 VGN S99 对任何命令都回 `01 00 FF`，断开蓝牙后同一条命令立即返回电量）。2.4G 读不到时，先确认设备的蓝牙已断开。

## 开发

```sh
swift test
```

78 项测试，覆盖协议编解码、接收器路由、标准 HID 电量字段、每设备调度与退避、删除与重扫策略、设备身份迁移、蓝牙行状态、电源源发布和外观偏好；用公开报文和构造帧，不碰真实硬件。沙箱或 CI 里如果 SwiftPM 的 manifest 编译被拦，用 `swift test --disable-sandbox`。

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
    DeviceDeletion.swift          删除 / 重扫 / 重连恢复策略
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
tests/BatteryHarborTests/         78 项 XCTest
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
