# 贡献指南

感谢愿意花时间改进 BatteryHarbor。真机测试数据和代码同样重要，**一台没测过的设备就是一份有价值的报告**。

## 最有用的贡献：真机测试

不需要写代码。接上设备实测后，用 [真机测试报告模板](https://github.com/caigg188/batteryharbor/issues/new?template=device-test.yml) 提交，维护者会把结果补进 README 的[真机测试](README.md#真机测试)表。

提交前先跑这几条，把输出一起贴上来：

```sh
APP=/Applications/BatteryHarbor.app/Contents/MacOS/BatteryHarbor

$APP --hid                      # 接收器 VID/PID、接口号、Usage、识别到的协议
$APP --probe                    # 罗技接收器：逐槽位特性表与原始回包
$APP --ble 8                    # 蓝牙：GATT 服务与可读特征
$APP --dump 12                  # 无界面运行 12 秒，输出设备快照 JSON
```

几个能显著提高定位效率的细节：

- **先断开蓝牙再测 2.4G**。同一台设备同时保持蓝牙链路时，2.4G 厂商通道常只回错误帧。
- 说明是**接收器**还是**设备本身**没连上：接收器在线但设备休眠时，只会有错误帧。
- 附上**原始帧**：`BB_DEBUG=1 $APP --dump 5 2>hid.log`，把 `hid.log` 里的相关行贴出来。

## 补兼容协议

1. 先在 [docs/PROTOCOL-REFERENCE.md](docs/PROTOCOL-REFERENCE.md) 看该协议族是否已有记录，再决定是补参数还是新增解码器。
2. 解码器在 `Sources/BatteryHarborCore/Protocols.swift`，接收器识别在 `Sources/BatteryHarborCore/ReceiverTable.swift`。
3. **必须补测试**：`tests/BatteryHarborTests/` 用公开报文或构造帧，不碰真实硬件。涉及查询、重试或缓存行为时，用 `ReceiverReplayFixtures.swift` 的模拟接收器和时钟跑实际引擎，不只测解码器。
4. 在 README 的协议表里登记；**没有实机验证的要注明**，别把「代码支持」写成「已验证」。

## 开发环境

需要 **Xcode 26+（macOS 26 SDK 或更新）**及其支持的 macOS。应用部署目标仍是 macOS 14。

```sh
git clone https://github.com/caigg188/batteryharbor.git
cd batteryharbor
swift test                      # 默认不操作真实外设或系统电源源
./build.sh                      # release 构建 + 组装 .app + 签名；无证书时用临时签名
open build.noindex/BatteryHarbor.app
```

macOS CI 在干净检出中固定 Xcode 26.0.1，运行默认测试，用 `CODE_SIGN_IDENTITY=- ./build.sh` 构建临时签名的应用，再检查包内版本、最低系统版本和资源。

只在了解影响、允许访问外设和系统电池菜单的测试机上，显式运行宿主集成测试：

```sh
BATTERYHARBOR_RUN_MACOS_INTEGRATION_TESTS=1 swift test
```

受限开发环境不能嵌套 SwiftPM 沙箱时，才使用 `swift test --disable-sandbox` 和 `SWIFTPM_DISABLE_SANDBOX=1 ./build.sh`；普通终端与 CI 不需要这两个选项。

改界面后想复核截图：

```sh
$APP --snapshot-demo out.png                    # 主界面，演示数据
$APP --snapshot-panel-demo panel.png            # 菜单栏面板
```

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
- 涉及协议解码的 PR，请附上报文来源或实测日志。

## 行为准则

参与本项目即表示同意 [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)。

## 许可

提交的代码以 [MIT](LICENSE) 授权。
