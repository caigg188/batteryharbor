# BatteryHarbor 项目约定

- DMG 安装包统一生成在项目根目录的 `release/` 文件夹下，文件名为 `BatteryHarbor-<版本>-preview.dmg`。
- 生成命令：`RELEASE=1 ./package-swift.sh release`（签名 → 打包 → 挂载校验 → 清理中间 App）。
- `release/` 为本地发布产物目录，必须被 Git 忽略，不提交其中的文件。
- 打包临时文件继续使用 `release.noindex/`，不要混入最终发布目录。
- 发布时仅在 `release/` 输出 DMG，不额外生成独立 `.app`；构建中间 App 在打包校验后清理。

## 磁盘布局：中间产物在外置盘

内置盘空间紧张，所有可重新生成的中间产物都放在外置盘 `/Volumes/MacData`，项目里只留同名符号链接（全局约定见 `~/.dsh/AGENTS.md`）。构建、测试、打包命令保持原样，不需要传路径参数。

| 项目内路径 | 实际位置（`…` = `/Volumes/MacData/Development/AgentArtifacts/batteryharbor/work`） | 说明 |
| --- | --- | --- |
| `.build` | `…/.build` | SwiftPM 构建缓存（`swift build` 默认路径） |
| `build.noindex/` | `…/build.noindex` | `./package-swift.sh` 产出的 `.app`、测试二进制、图标中间文件 |
| `release.noindex/` | `…/release.noindex` | DMG 打包暂存区 |
| `design/brand/icons` | `…/design/brand/icons` | 品牌探索渲染图（可用 `design/brand/tools` 重新生成） |
| `design/brand/preview` | `…/design/brand/preview` | 同上 |
| `design/brand/hero` | `…/design/brand/hero` | 同上 |

- 迁移/新建链接：`/Volumes/MacData/Development/AgentArtifacts/bin/dsh-ext-link . <相对路径>…`（加 `-n` 先试运行，`status .` 查看现状）。
- 外置盘没挂载时不要在内置盘重建这些目录；直接停下并说明。
- `release/` 保留在项目内：DMG 是最终交付物、体积小，需要能随手打开。
- `.gitignore` 里这些条目不带尾斜杠，因为对应路径是符号链接而不是目录。
- profile 已把 `/Volumes` 设为额外可写根目录，`swift build`、`./package-swift.sh` 直接在默认沙箱里跑，不需要额外授权；也不要为此提高沙箱级别。

## 构建与打包的沙箱注意

- 脚本统一给 `swift build` 加 `--disable-sandbox`：SwiftPM 自带的 seatbelt 沙箱嵌在外层文件沙箱里会失败（`sandbox_apply: Operation not permitted`），外层沙箱已经限定了可写范围。
- `RELEASE=1 ./package-swift.sh release` 里的 `hdiutil` 在默认沙箱下会被拒绝（“操作不被允许”），要在有完整磁盘访问的会话里执行，或让用户在终端自己跑。
- DMG 先写到 `release.noindex/` 的同名文件，`hdiutil verify` 与挂载校验都通过后才 `mv` 进 `release/`，打包失败不会删掉上一版产物。