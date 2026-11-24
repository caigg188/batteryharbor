# 贡献指南

感谢愿意花时间改进 BatteryHarbor。真机测试数据和代码同样重要，**一台没测过的设备就是一份有价值的报告**。

## 最有用的贡献：真机测试

不需要写代码。用 [真机测试报告模板](https://github.com/caigg188/batteryharbor/issues/new?template=device-test.yml) 提交实测结果，或用 [Bug 报告模板](https://github.com/caigg188/batteryharbor/issues/new?template=bug_report.yml) 说明异常。**每份只报一种连接或功能**；维护者会把实测结果补进 [真机测试](<README.md#真机测试>)表。

- **USB 接收器（2.4G）**：先断开该设备的蓝牙，说明是接收器未连接、外设离线／休眠，还是已连接却读不到电量。可按 [USB 接收器支持报告](<README.md#usb-接收器支持报告>) 使用 `list` → `preview` → `export`，只选目标 VID:PID。没有报告时，写明已知 VID:PID、输入监控状态和实测现象即可。

  省略槽号时只收集元数据，不打开接口；只有指定有效槽号且协议已识别，才会尝试现有的只读电量查询。核对终端显示的 JSON 后，只有明确键入 `yes` 才写入新文件，不覆盖、不上传。
- **蓝牙电量**：填厂商型号、测试时是否已连接、macOS 是否显示电量、BatteryHarbor 的蓝牙授权状态。不用运行 `--receiver-support`，不要附 GATT 内容或设备 UUID。
- **DDC**：亮度、音量分别报告。写明 HDMI / DisplayPort / USB-C 等接线方式（直连或经扩展坞、KVM 等），以及能否读取当前值、调节是否成功。不用运行 `--receiver-support`，不需要 EDID 或序列号。

`--receiver-support` 仅限 USB，不扫描 BLE 或 DDC。`--dump`、`--hid`（包括 `--hid --descriptors`）、`--ble`、`--probe`、`--ddc` 和 `BB_DEBUG` 仅供本地调试，输出不能直接分享。请勿附未经审查的全设备日志、任何原始帧或旧版生成的 `diagnostics.json`。

## 补兼容协议

1. 先在 [docs/PROTOCOL-REFERENCE.md](docs/PROTOCOL-REFERENCE.md) 看该协议族是否已有记录，再决定是补参数还是新增解码器。
2. 解码器在 [Protocols.swift](<Sources/BatteryHarborCore/Protocols.swift>)，接收器识别在 [ReceiverTable.swift](<Sources/BatteryHarborCore/ReceiverTable.swift>)。
3. **必须补测试**：根据报告里的协议、报告 ID／长度和类型化现象，在 [ReceiverReplayFixtures.swift](<tests/BatteryHarborTests/ReceiverReplayFixtures.swift>) 构造定向合成帧或模拟响应。例如把无应答模拟为超时，把长度异常模拟为指定报告 ID 的短帧。涉及查询、重试或缓存时，用模拟接收器和时钟跑实际引擎，不访问宿主设备。导出的 JSON 只用于分析，不会发到硬件，也不能自动回放。
4. 在 [兼容的接收器协议](<README.md#兼容的接收器协议>)表里登记；**没有实机验证的要注明**，别把「代码支持」写成「已验证」。

### 加一款设备现在要改哪几处

「设备协议注册表化」还没有做，所以新增支持仍然要同步改这几处，漏改不会报错、只会静默查不到电量：

| 位置 | 改什么 |
|---|---|
| [ReceiverTable.swift](<Sources/BatteryHarborCore/ReceiverTable.swift>) `ReceiverKind` | 新枚举 case |
| 同文件 `profile` / `modernProfile` | VID/PID、usagePage、接口号、描述符形状的匹配分支 |
| [BatteryEngine.swift](<Sources/BatteryHarborCore/BatteryEngine.swift>) `inputReports(for:)` | 该协议会回的报告 ID |
| 同文件 `run()` / `query(profile:)` | 查询帧的构造与响应解码分发 |
| [Protocols.swift](<Sources/BatteryHarborCore/Protocols.swift>) | 新增或复用的编解码 |
| `BatteryEngine` 的名字覆盖 / PID→型号表 | 设备显示名 |

`inputReports(for:)` 和 `query(profile:)` 都带 `default` 兜底，所以第 3、4 步漏改**只会静默失败**——务必跑一遍真机或回放测试确认读数真的出来了。想省掉这套摩擦的话，注册表化的调研与迁移路径已经定稿在 [docs/DEVICE-REGISTRY.md](docs/DEVICE-REGISTRY.md)，欢迎从 M0 脚手架开工。

## 开发环境

需要 **Xcode 26+（macOS 26 SDK 或更新）**及其支持的 macOS。应用部署目标仍是 macOS 14。

```sh
git clone https://github.com/caigg188/batteryharbor.git
cd batteryharbor
swift test                      # 默认不操作真实外设或系统电源源
./build.sh                      # release 构建 + 组装 .app + 签名；无证书时用临时签名
open build.noindex/BatteryHarbor.app
```

macOS CI 在三个 runner 上跑同一套步骤：`macos-26`（arm64）、`macos-15`（最老的托管系统，顺带覆盖材质回退的快照）和 `macos-26-intel`（x86_64）。Xcode 由 [scripts/select-xcode.sh](scripts/select-xcode.sh) 按大版本挑选，**不要在 workflow 里写死 `.app` 路径**——镜像换补丁版就会失效。每个 runner 都跑默认测试、用 `CODE_SIGN_IDENTITY=- ./build.sh` 构建临时签名应用、校验包内版本与资源，并通过静态门禁确认架构切片和 macOS 26 符号仍是弱链接（硬链接会让旧系统启动即崩）。

发布候选（`RELEASE=1 ./package-swift.sh`）构建 **universal**（`arm64` + `x86_64`）并在打包前校验切片的 lipo 结果；日常 `./build.sh` 仍只出本机架构，构建更快。用 `ARCHS="arm64 x86_64"` 可以强制任一模式。

只在了解影响、允许访问外设和系统电池菜单的测试机上，显式运行宿主集成测试：

```sh
BATTERYHARBOR_RUN_MACOS_INTEGRATION_TESTS=1 swift test
```

受限开发环境不能嵌套 SwiftPM 沙箱时，才使用 `swift test --disable-sandbox` 和 `SWIFTPM_DISABLE_SANDBOX=1 ./build.sh`；普通终端与 CI 不需要这两个选项。

改界面后，用打包的应用渲染模拟场景，不连接 HID、蓝牙或 DDC，也不改应用偏好：

```sh
APP=build.noindex/BatteryHarbor.app/Contents/MacOS/BatteryHarbor
"$APP" --snapshot-demo first-use.png --scene first-use
"$APP" --snapshot-demo permissions.png --scene permissions --section general
"$APP" --snapshot-panel-demo offline.png --scene offline-panel
"$APP" --snapshot-panel-demo records.png --scene offline-panel --show-offline-records
"$APP" --snapshot-panel-demo ddc.png --scene ddc-panel
```

改主题色后跑一次对比度审计（白字压在选中填充上必须 ≥4.5:1，开启「增强对比度」时按 7:1 出数）：

```sh
"$APP" --contrast-audit
```

可加 `--dark` 复核深色；`no-devices` 用于真正空态，`partial` 用于部分读数（缓存不会被当作当前值）。没有图形会话时加 `--offscreen`：复用同一 SwiftUI 页面，静态绘制玻璃和滑块，不验证原生窗口、键盘或真机。实机复核时，分别检查按需权限、Tab / Esc 和 DDC 写入回读。

## 代码约定

- `BatteryHarborCore` 不包含界面；协议与策略逻辑放这里，并保证可脱离硬件测试。
- 设备回复必须校验长度、ID、序号 / 校验和与取值范围；失败就保留缓存，**不伪造读数**。
- DDC 写入必须回读确认；失败就停用控件，不用界面遮罩假装已经生效。
- 只发只读查询，不写设备；不加网络请求、遥测、账号系统或后台服务。
- 提交前跑 `swift test`。宿主集成测试应明确标注执行或跳过，不把跳过写成真机通过。

## 提交与 PR

- 提交信息用 Conventional Commits，和现有历史保持一致：
  `feat(protocols):`、`fix(logitech):`、`docs(readme):`、`chore:`、`test:`。
- 一个 PR 做一件事；纯格式化或重排请单独提。
- PR 描述里写清楚：**改了什么、为什么改、怎么验证的**（跑了哪些命令、测了哪台设备）。
- 涉及协议解码的 PR，请链接公开资料或说明合成测试帧的依据；需要补充实测证据时，附经审阅的单接收器报告或文字描述，不附原始帧或全设备日志。

## 行为准则

参与本项目即表示同意 [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)。

## 许可

提交的代码以 [MIT](LICENSE) 授权。
