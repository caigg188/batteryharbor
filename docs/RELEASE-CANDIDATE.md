# macOS 发布候选

发布候选用于核对构建和打包，不是正式分发包，也不替代已在 [GitHub Releases](https://github.com/caigg188/batteryharbor/releases) 发布的旧预览版。

## GitHub Actions

[macOS Release Candidate](<../.github/workflows/release-candidate.yml>) 由维护者手动触发，在 `main` 分支的 `macos-26`（Apple Silicon）runner 构建 universal DMG。常规 [macOS CI](<../.github/workflows/macos-ci.yml>) 分别检查 macOS 26 arm64、macOS 15 arm64 和 macOS 26 Intel。构建需要 Xcode 26+，两个切片的部署目标均为 macOS 14.0。macOS 14 的验证范围是部署目标和弱链接检查。

工作流在 Swift 和 Python 测试通过后打包，在 `$RUNNER_TEMP/batteryharbor-candidates` 核对校验和，再保存 DMG 和 `SHA256SUMS`。在成功运行的 **Artifacts** 下可找到 `BatteryHarbor-macos-universal-candidate-<commit SHA>-attempt<次序>`，保留 14 天。该工作流仅有 `contents: read` 权限。

## 本地打包

从仓库根目录运行，把 `/absolute/output` 换成你的绝对输出路径：

```sh
CODE_SIGN_IDENTITY=- RELEASE=1 RELEASE_OUTPUT_DIR=/absolute/output ./package-swift.sh release
```

- 不设置 `RELEASE_OUTPUT_DIR` 时，最终输出默认为仓库下的 `release`。
- 临时 staging 默认使用 `release.noindex`，每次使用独立的构建及挂载目录。临时磁盘镜像放在 `$TMPDIR`，也可用 `RELEASE_IMAGE_TMPDIR` 显式指定；两者都不改变最终输出位置。受限沙箱若无法创建或挂载镜像，可改用 Actions 运行候选流程。
- `RELEASE=1` 默认用 ad hoc 签名，指定 `RELEASE_SIGN_IDENTITY="BatteryHarbor Self-Signed"` 可用本机固定自签名证书。此模式只在本地构建、打包和验证。

校验前不会出现最终候选目录。验证成功后在输出目录原子新增：

```text
BatteryHarbor-<version>-build<bundle build>-macos-<arch>-candidate/
├── BatteryHarbor-<version>-build<bundle build>-macos-<arch>-candidate.dmg
└── SHA256SUMS
```

`<bundle build>` 对应 `CFBundleVersion`。同名目录不会被覆盖，已有 `release` 下的旧 DMG 保持不变。若卸载失败或打包进程被强制终止，可能留下本次临时挂载；不要按卷名猜设备。只在能用 `hdiutil info` 将镜像路径与本次挂载确认对应时手动卸载，不要删除仍挂载的目录。

## 验证

进入本地候选目录，或进入解压后的 Actions artifact 目录，确认 DMG 与校验清单放在一起，再运行：

```sh
shasum -a 256 -c SHA256SUMS
```

校验的是候选 DMG 的字节是否与清单一致，不代表 Developer ID 签名、公证或运行兼容性。普通 CI 使用与候选打包相同的 App 验证器，核对主程序与 WidgetKit 扩展的版本、资源、临时签名、架构和 macOS 14 部署目标，并检查扩展的沙盒权限与编辑组件所需的 App Intents 元数据。在仓库根目录可复验已构建并临时签名的 App，也可单独演练失败路径而不挂载磁盘镜像：

```sh
python3 scripts/release_candidate.py verify-app build.noindex/BatteryHarbor.app --require-ad-hoc
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests/release -v
```

## 正式分发另行审批

正式分发按 [RELEASE.md](RELEASE.md) 单独授权并发布。当前 GitHub 稳定版使用固定自签名证书，首次打开经 macOS 安全设置确认。Developer ID 和 Apple 公证属于单独的签名迁移流程。
