# GitHub 发布

Do It 的公开仓库是 [deadpoolMIX/Do-It](https://github.com/deadpoolMIX/Do-It)，默认分支为 `main`。首个公开版本为 [v0.1.12](https://github.com/deadpoolMIX/Do-It/releases/tag/v0.1.12)。用户从 [最新版下载页](https://github.com/deadpoolMIX/Do-It/releases/latest) 获取安装包，问题和功能建议可提交到 [Issues](https://github.com/deadpoolMIX/Do-It/issues)。

## 发布新版本

1. 在 `pubspec.yaml` 更新版本和构建号，在 [更新记录](../CHANGELOG.md) 写明用户可感知的变化。发布标签采用 `v<版本>`，对应实际出包的源码提交。
2. 按 [构建说明](../CONTRIBUTING.md) 检查代码并运行测试。从待发布提交执行 `pwsh -File tools/package.ps1 -SkipAndroidInstall`，构建 Windows 安装程序和已签名的 Android APK。确认两端版本号一致，并检查安装和主要操作。
3. 为两个最终安装包生成 `output/SHA256SUMS.txt`。如重新出包，请重新计算校验值。

   ```powershell
   $files = 'DoIt-windows-x64-setup.exe', 'DoIt-android.apk'
   $checksums = foreach ($file in $files) {
       $digest = (Get-FileHash -LiteralPath "output/$file" -Algorithm SHA256).Hash.ToLowerInvariant()
       "$digest  $file"
   }
   $checksums | Set-Content -LiteralPath 'output/SHA256SUMS.txt' -Encoding ascii
   ```

4. 推送发布提交和带注释的版本标签。在 GitHub 新建 Release 草稿，选择刚推送的标签，填写版本说明，上传 `DoIt-windows-x64-setup.exe`、`DoIt-android.apk` 和 `SHA256SUMS.txt`。保留这些附件名，README 的最新版直链依赖它们。
5. 核对草稿附件和版本说明，发布为最新版。退出登录后，打开 Release 页面和 README 的下载链接，确认可下载，并核对两个下载文件的 SHA-256。

功能截图与文档可随维护提交更新到 `main`。版本标签用于定位已发安装包对应的源码。签名密钥、`android/key.properties`、本机配置和个人备份应保存在本地。

[GitHub 官方 Release 管理说明](https://docs.github.com/en/repositories/releasing-projects-on-github/managing-releases-in-a-repository)
