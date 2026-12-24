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
