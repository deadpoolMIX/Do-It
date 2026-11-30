# 开发与贡献

## 本地构建

项目使用 Flutter 3.50.1（Dart 3.14）和 PowerShell 7。先在仓库根目录执行以下命令。

```powershell
flutter pub get
flutter analyze
flutter test
```

### Windows

安装 Visual Studio 的「使用 C++ 的桌面开发」工作负载。运行 `flutter run -d windows` 调试，或运行 `flutter build windows --release` 构建 x64 Release。运行独立发布版时保留可执行文件旁的 DLL 和 `data/` 目录。

打包安装程序还需要 Inno Setup 6。在 PATH 中提供 `ISCC.exe`，或将 Inno Setup 放在 `.toolchain/inno/` 下，再运行以下命令。

```powershell
pwsh -File tools/package.ps1 -Target windows
```

安装程序输出到 `output/DoIt-windows-x64-setup.exe`。

### Android

配置 JDK 21、Android SDK 36 和 NDK 28.2.13676358，并用 `flutter devices` 确认可用的测试设备。运行 `flutter run -d <设备 ID>` 调试。

如需构建可分发 APK，创建自己的 Android 签名密钥，再在本机创建 `android/key.properties`。按下列格式填写配置，Windows 文件路径可使用正斜杠。

```properties
storeFile=C:/path/to/release.jks
storePassword=你的密钥库密码
keyAlias=你的密钥别名
keyPassword=你的密钥密码
```

```powershell
pwsh -File tools/package.ps1 -Target android -SkipAndroidInstall
```

APK 输出到 `output/DoIt-android.apk`。正式发布者用同一密钥签署更新，并在 `pubspec.yaml` 中递增版本代码。本地签名配置与密钥应存放在仓库外或被 Git 忽略的位置。

## 报告问题与提交改动

- 源码托管在 [deadpoolMIX/Do-It](https://github.com/deadpoolMIX/Do-It)，默认分支为 `main`。安装包可从 [GitHub Releases](https://github.com/deadpoolMIX/Do-It/releases) 下载。
- 请在 Issue 中注明 Do It 版本、系统版本、复现步骤、实际表现和预期表现。附图时请使用示例数据。
- 涉及同步时，请同时注明两台设备的版本及配对方式。省略局域网地址、配对码、待办数据和签名信息。
- 提交 Pull Request 时请说明改动目的、涉及的平台，以及实际验证过的操作。

## 维护者发布

版本标签、出包、校验值以及 GitHub Release 的发布步骤见 [GitHub 发布流程](docs/releases.md)。
