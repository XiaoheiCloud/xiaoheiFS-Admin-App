# xiaoheiFS Admin App

小黑云财务独立 Flutter 客户端，使用 Flutter 3.38.9、JDK 17 和 Android SDK 36。
从 [主仓库](https://github.com/danvei233/xiaoheiFS) 的对应 App 目录迁入，保留原提交作者、时间和说明。
迁移时移除了本地工具配置、Google 服务配置和构建报告。历史许可与第三方声明继续有效，详见 [LICENSE](LICENSE)。

## 本地开发

```sh
flutter pub get
flutter analyze
flutter test
flutter run
```

安装前检查包名与证书。开发环境默认使用测试签名，不能作为线上更新包。

## 应用内更新

Android 在“关于与更新”中检查版本。正式版默认 Release，首次安装 Beta 默认跟随 Beta 通道，每 6 小时在启动或恢复前台时检查一次。自动模式读取两个源的签名清单并选较新的版本。指定源失败时会切换，Wi-Fi 自动下载默认关闭。进程退出后可续传，下载不会直接覆盖应用。安装前由 Android 再次确认。

两个客户端各自携带同版本的 `packages/app_updater`，无需构建时访问另一个仓库。修改协议时同步两份代码和测试。每个客户端使用独立包名、APK 证书、Ed25519 公钥及分发地址。通道清单位于两个源的 `releases/download/{release|beta}/latest.json` 及 `latest.json.sig`。CNB 路径在 releases 前多一层 `-/`。签名文件是对清单原始 UTF-8 字节所作 Ed25519 签名的标准 Base64。安装包只放在版本标签下，校验完整 SHA-256。

## 发版

1. 先在仓库的 Actions secrets 配置下列值，用组织密码保管库单独备份签名材料。不得把私钥、口令或发布令牌写入仓库或客户端。
   - `APP_SIGNING_KEY` 为 32 字节 Ed25519 种子的 Base64，公钥须匹配 release/config.json 和 lib/main.dart。
   - `ANDROID_KEYSTORE_BASE64` 为独立 PKCS12 的 Base64，别名为 release，证书摘要须与 release/config.json 一致。
   - `ANDROID_KEYSTORE_PASSWORD` 为 PKCS12 口令。
   - `CNB_TOKEN` 仅需当前分发仓库的发布权限。缺省时只发布 GitHub，不使用个人全权限令牌。
2. 在 pubspec.yaml 单调递增 Android versionCode。版本号用 1.3.0 或 1.3.1-beta.1，更新 release/notes.md。最低可用版本由 release/config.json 的 minimum 控制，0 表示不强制。仅当旧版确实不可用时才提高。
3. 先运行 flutter test，再在 packages/app_updater 下运行 flutter test。合并后给通过验证的提交推送与版本一致的标签，例如 v1.3.0 或 v1.3.1-beta.1。发布流程先签名并核对证书、包名和版本，再发布版本附件，最后切换通道清单。不得复用已经公开的版本号。CNB 同步失败时可重跑 publish 任务复用已签名产物。
4. 用匿名网络分别下载两个源的安装包，确认摘要，检查安装器可从上一正式签名版本升级。旧调试签名与正式证书不同，首次切换需先备份数据和账号恢复方式。

### 离线签名发布

若两项签名密钥均未配置，标签工作流仅接受已经发布到对应 CNB 版本的签名文件。由保管私钥的构建机设置上述环境变量与 RELEASE_TAG，执行 python3 release/package_release.py，再设置 GITHUB_REPOSITORY 并执行 python3 release/publish.py --mirror。需事先构建对应版本的 ARM64 APK，并安装 Android Build Tools 36.0.0、Python 3.11+、cryptography 43+ 和 requests。上传完成后再推送相同版本的 Git 标签。

GitHub Actions 会比对仓库、标签、应用、通道、版本、最低兼容版本，校验固定的清单公钥、APK 大小、摘要及签名证书，再分发同一份文件。校验失败则停止。私钥丢失将影响后续更新，请妥善离线保管。

如标签对应的工作流需要修复，保留 Git 标签，修复后在 main 更新 release/promote.json 的 tag 以恢复离线签名包同步，也可以在 main 手动运行 Signed Android release。同步前会对照标签检查应用源码和配置，不能用此操作更换已经公开的版本。
