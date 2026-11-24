# 设备协议注册表化（设计定稿，尚未实施）

> 状态：**方案已确认，实施排期未开始**。本文保留调研结论与迁移路径，供后续接手。
> 目标：把「新增一款 2.4G 设备支持」从改 6 处硬编码，收敛成加 1 条表项。

## 一、现在的问题

新增一款设备要同步改六处，其中两处带 `default` 兜底，漏改**不报错、只静默查不到电量**：

| # | 位置 | 内容 |
|---|---|---|
| 1 | `ReceiverKind`（[ReceiverTable.swift](../Sources/BatteryHarborCore/ReceiverTable.swift)） | 新 case |
| 2 | `ReceiverTable.profile` / `modernProfile` | VID/PID、usagePage、接口号、描述符形状的内联 if 链 |
| 3 | `BatteryEngine.inputReports(for:)` | 报告 ID 表（`:570` 有 `default: return []`） |
| 4 | `BatteryEngine.run()` / `query(profile:)` | 查询构造与解码分发（`:764` 有 `default: break`） |
| 5 | [Protocols.swift](../Sources/BatteryHarborCore/Protocols.swift) | 18 个厂商编解码枚举平铺 |
| 6 | 名字覆盖 / PID→型号表 | `BatteryEngine:413-416`、ASUS `pairedModels`、Razer/SteelSeries/Compx 散表 |

**要保留的好设计**：`HIDReportMatcher` 的报告描述符算术、`StandardBattery.field` 兜底、VID/PID + 描述符双重校验、厂商协议优先于 `standardHID` 的排序。

## 二、调研结论（四家同类项目）

| 项目 | 做法 | 借鉴点 |
|---|---|---|
| [Solaar](https://github.com/pwr-Solaar/Solaar/blob/master/lib/logitech_receiver/descriptors.py) | 每个型号一行 `_D(...)`，注册期断言重复 ID；「表只描述例外，协议行为通用化」 | **注册期断言**：重复匹配直接失败，不静默覆盖 |
| [OpenRGB](https://github.com/CalcProgrammer1/OpenRGB/blob/master/Documentation/RGBControllerAPI.md) | Controller（收发）/ Detector（识别）/ 统一能力面三件套，`REGISTER_HID_DETECTOR_IPU` 宏注册 | 匹配条件声明式，协议实现自带匹配信息 |
| [libratbag](https://github.com/libratbag/libratbag/wiki/Adding-a-new-device) | `.device` 数据文件选 `Driver=`，两层贡献模型 | **已有协议填数据 / 新协议写 driver** 应原样进 CONTRIBUTING |
| [OpenTabletDriver](https://opentabletdriver.net/Wiki/Development/Configurations) | JSON 配置按命名空间字符串引用代码解析器 | 「纯数据外置、解码留代码」的折中；但不做运行时热加载 |

**形态取舍**：选**代码内表驱动（typed registry）**，不承诺外部 JSON 热加载。理由是解码含校验和/异或/序号回显，纯数据化不可维护；且本项目贡献者本来就要写 Swift 测试。entry 保持「纯数据、可 Codable」形态，留作将来构建期合并的扩展点。

## 三、目标形态

```
MatchSpec       声明式匹配（VID/PID 集合、usagePage/usage、接口号、报告形状 AND/OR、描述符片段）
                + 逃生舱闭包（每个都必须写明为何不能声明化）
DeviceEntry     一条表项 = 一个型号：id / 名字规则 / match / capabilities / notes(来源)
BatteryProtocol 一个协议 = 一个策略实现：query(QueryContext) -> QueryResult
ProtocolID      单一绑定点 makeDriver(_:)，switch 故意不写 default
```

**消灭静默兜底的机制**：`makeDriver` 的 switch 无 `default` → 新增协议 case 时编译器强制报错，「漏注册」从静默失败变成编译失败；再加 `ProtocolRegistry.validate()` 做注册期断言（重复匹配、缺 `nameRule`、`inputReports` 空洞、`notes` 为空）。

**匹配顺序**用显式 `priority: Int`，不用特异度推断——推断规则本身会变成新的隐式知识。

## 四、迁移路径（每步测试全绿、独立可回滚）

| 步 | 内容 | 风险 |
|---|---|---|
| M0 | 脚手架 + `makeDriver` 宏 + `validate()` + **新旧双跑等价夹具** | 低 |
| M1 | 11 个无会话协议搬进 driver，每搬一个删掉旧 case | 低 |
| M2 | Compx / Razer / PMO / ASUS Omni（跨接口） | 中 |
| M3 | Logitech 多槽 sweep、YJX、KeychronLink（自管通道） | **最高**，独立 PR |
| M4 | 匹配 if 链转 `DeviceEntry`，名字规则收敛 | 中 |
| M5 | 删遗留、改 CLI 门面、更新文档 | 低 |

**等价性怎么证明**（关键）：`ReplayReceiverChannel.Operation` 是 `Equatable` 的，所以对每个协议录制迁移前的「操作序列 + 读数/撤回」快照，迁移后断言**逐操作相等**（帧字节、顺序、超时、`allowedInputReports` 也比对）。这是「行为不回归」的可执行定义，比「测试还绿」强得多。

## 五、工作量

约 **13–18 人日**（M0 2–3 / M1 3–4 / M2 2–3 / M3 3–4 / M4 2 / M5 1–2）。

## 六、在它完成之前

新增设备请按下表逐处修改，并**务必跑真机或回放测试确认读数真的出来**——`default` 兜底会让漏改静默通过。见 [CONTRIBUTING「加一款设备现在要改哪几处」](../CONTRIBUTING.md)。