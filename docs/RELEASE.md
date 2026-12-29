# BatteryHarbor 发布流程

正式包使用固定的 `BatteryHarbor Self-Signed` 证书签名，首次打开经 macOS 安全设置确认。输入监控授权可以随同一签名身份保留。[签名与授权](SIGNING.md)

## 1. 确认版本和范围

- `CFBundleShortVersionString` 用三段数字。`CFBundleVersion` 用递增的正整数，并高于已交付的测试包。应用内更新用构建号比较版本。
- 稳定版标签用 `v<version>`，清单用 `updates/stable.json`。预览版标签用 `v<version>-preview`，清单用 `updates/preview.json`。对应的 DMG、ZIP 和 cask 版本使用同一后缀。
- 检查 `git status`、待发布提交、远端 `main`、目标标签、相关 PR 和工作流触发条件。核对可快进后执行 `git pull --ff-only`，确认构建输入已审阅。
- 正式发布在隔离环境通过 `swift test` 和 `PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests/release`。退出硬件集成测试模式，令 `BATTERYHARBOR_RUN_MACOS_INTEGRATION_TESTS=0`。运行 `./scripts/device_registry.py --check` 和 `./scripts/compat_doc.py --check`。

更新 `package-swift.sh`、`main.swift`、`MainWindow.swift`、`UpdateStore.swift` 的版本或构建号默认值，并同步中英文 README。兼容性文档记录实测条件和来源。

## 2. 构建和校验发行资产

下面以稳定版为例。`ARTIFACT_DIR` 指向已核对的外置盘上的独立目录。为 Swift 构建、临时挂载和输出保留各自路径。

```sh
VERSION=0.9.7
BUILD=37
TAG="v$VERSION"
IDENTITY="BatteryHarbor Self-Signed"
APP="$ARTIFACT_DIR/build.noindex/BatteryHarbor.app"
OUT="$ARTIFACT_DIR/assets"

mkdir -p "$OUT" "$ARTIFACT_DIR/tmp"
BATTERYHARBOR_VERSION="$VERSION" BATTERYHARBOR_BUILD="$BUILD" \
  ARCHS="arm64 x86_64" CODE_SIGN_IDENTITY="$IDENTITY" \
  ./build.sh "$ARTIFACT_DIR/build.noindex"

python3 scripts/release_candidate.py verify-app "$APP" --signing-identity "$IDENTITY"
scripts/make_update_zip.sh "$APP" "$OUT/BatteryHarbor-$VERSION.zip"
python3 scripts/release_candidate.py package "$APP" \
  --output-dir "$ARTIFACT_DIR/candidates" \
  --staging-dir "$ARTIFACT_DIR/staging" \
  --image-temp-dir "$ARTIFACT_DIR/tmp" \
  --signing-identity "$IDENTITY"
```

`verify-app` 会检查主程序和 `Contents/PlugIns/BatteryHarborWidgets.appex` 的版本、签名、架构、最低系统版本，以及扩展的沙盒授权、图标和 App Intents 元数据。涉及小组件改动时，在已安装应用的系统小组件库搜索 BatteryHarbor，确认四款均有小号和中号，分别核对 WidgetKit 时间线、浅色与深色外观。公开截图使用示例读数。

用同一个已签名 App 生成 ZIP 和 DMG。候选工具验证 DMG 完整性，从只读挂载中复核 App 和签名。将验证后的 DMG 复制到 `assets/BatteryHarbor-<version>.dmg`。解压 ZIP 后再核对签名、版本和两个架构的 macOS 14.0 部署目标。

若 macOS 拒绝候选脚本指定的挂载路径，可从同一个 App 和指向 `/Applications` 的软链接用 `hdiutil create -fs HFS+ -format UDZO` 生成 DMG。先执行 `hdiutil verify`，再用 `diskutil image attach --readOnly --nobrowse <DMG>` 在系统默认位置挂载。核对挂载 App 的签名、版本和可执行文件哈希，以及 Applications 软链接，再卸载本次镜像。

```sh
(
  cd "$OUT"
  shasum -a 256 "BatteryHarbor-$VERSION.dmg" "BatteryHarbor-$VERSION.zip" > SHA256SUMS
  shasum -a 256 -c SHA256SUMS
)
```

## 3. 签署更新清单并准备发行说明

`UPDATE_SIGNING_KEY` 指向仓库外的固定 Ed25519 私钥文件。稳定版清单引用待发布的 ZIP，以其最终字节计算大小和哈希。预览版采用同一流程，将 `--channel`、标签和资产名设为预览版。

```sh
python3 scripts/update_update_manifest.py \
  --channel stable --version "$VERSION" --build "$BUILD" --tag "$TAG" \
  --zip "$OUT/BatteryHarbor-$VERSION.zip" \
  --notes-title "BatteryHarbor $VERSION" \
  --note "本次更新要点" --private-key "$UPDATE_SIGNING_KEY"

swift test --filter UpdateManifestTests
```

更新 `Casks/batteryharbor.rb` 的版本和 DMG SHA-256。检查更新说明与下载链接对应同一个标签，清单和 `.sig` 成对提交。发行说明写入 `$OUT/RELEASE-NOTES.md`，包含版本与构建号、变更、真机证据、安装方式和校验命令。

## 4. 推送和发布

获准公开发布后，在发布分支上提交版本、文档、cask 和签名清单。检查远端分支、目标标签、相关 PR 和工作流触发条件。确认版本标签和发布分支均未占用后，将两者一起推送，提交 PR 到受保护的 `main`。由 PR 运行 macOS 矩阵检查，避免再为同一提交手动触发相同检查。

```sh
BRANCH="release/$TAG"
git tag -a "$TAG" -m "BatteryHarbor $VERSION"
git push --atomic origin "HEAD:refs/heads/$BRANCH" "refs/tags/${TAG}:refs/tags/${TAG}"
gh pr create --base main --head "$BRANCH" --title "BatteryHarbor $VERSION" --body-file "$ARTIFACT_DIR/PR.md"

gh release create "$TAG" --repo caigg188/batteryharbor \
  "$OUT/BatteryHarbor-$VERSION.dmg" \
  "$OUT/BatteryHarbor-$VERSION.zip" "$OUT/SHA256SUMS" \
  --verify-tag --draft --title "BatteryHarbor $VERSION" \
  --notes-file "$OUT/RELEASE-NOTES.md"
```

记录草稿的 Release ID。GitHub 可在草稿阶段显示临时标签名，用该 ID 核对资产名、大小和 SHA-256。矩阵检查通过后按 ID 发布稳定版并标记为最新。

```sh
gh api --method PATCH "repos/caigg188/batteryharbor/releases/$RELEASE_ID" \
  -f tag_name="$TAG" -F draft=false -F prerelease=false -f make_latest=true
```

验证公开下载的 DMG、ZIP 和校验清单。ZIP 可下载且与清单一致后，再核对 PR 头提交、标签和远端 `main`。确认合入的代码与构建输入相同后合并发布 PR，让用户收到新的签名更新清单。如果使用变基或压缩合并，核对合并结果和标签的 Git 树一致。预览版发布到预览通道，也可保留现有稳定版的 Latest 标记。

## 5. 发布后核对

- 核对 GitHub Release 的标签与提交、三个资产、Latest 状态和 `main`。从公开地址读回更新清单及签名，校验 Ed25519、构建号、下载地址、大小和 SHA-256。
- 核对 cask 的 DMG URL 和哈希。旧标签和资产保留为回退点。
- 从旧版本检查更新，核对可更新、安装重启与权限状态。用本机维护者安装验证时先退出应用并在已核对的外置盘保留当前包备份。启动后读回版本、构建号和签名。
- 官网的定时同步读取已公开的 GitHub Release。需要立即同步时核对官网仓库的发布授权和当前部署。
