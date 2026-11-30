<div align="center">
  <img src="android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="80" alt="Do It 应用图标">
  <h1>Do It</h1>
  <p>为 Windows 和 Android 做的本地优先待办应用。</p>
  <p><a href="https://github.com/deadpoolMIX/Do-It/releases/latest">下载最新版</a> · <a href="#功能">功能</a> · <a href="CONTRIBUTING.md">从源码构建</a> · <a href="https://github.com/deadpoolMIX/Do-It/issues">反馈问题</a></p>
</div>

Do It 的清单和步骤交互受 Microsoft To Do 启发。我在自己常用的待办流程上加了几个想要的功能，比如 Windows 置顶浮窗和贴顶抽屉、Android 主屏幕小组件，以及无需账号的局域网同步。Do It 是独立项目，与 Microsoft 无隶属关系。

## 下载与安装

| 平台 | 安装包 | 安装方式 |
| --- | --- | --- |
| Windows x64 | [下载安装程序](https://github.com/deadpoolMIX/Do-It/releases/latest/download/DoIt-windows-x64-setup.exe) | 运行 `.exe` 并按向导安装。安装程序当前未做代码签名，Windows 可能提示发布者未知。 |
| Android 7.0 及以上 | [下载 APK](https://github.com/deadpoolMIX/Do-It/releases/latest/download/DoIt-android.apk) | 打开 `.apk` 后按系统提示安装。支持 arm64-v8a、armeabi-v7a 和 x86_64。 |

每个版本的改动和 SHA-256 校验文件见 [GitHub Releases](https://github.com/deadpoolMIX/Do-It/releases)。

## 截图

| Windows 清单与步骤 | Android 清单 |
| :---: | :---: |
| <a href="docs/screenshots/windows-tasks.png"><img src="docs/screenshots/windows-tasks.png" width="600" alt="Windows 分类侧栏、待办步骤和已完成清单"></a> | <img src="docs/screenshots/android-tasks.png" width="250" alt="Android 待办清单和步骤"> |

<a href="docs/screenshots/windows-pinned.png"><img src="docs/screenshots/windows-pinned.png" width="280" alt="Windows 置顶待办浮窗"></a>

Windows 置顶浮窗可以展开步骤并直接勾选。

## 功能

| 功能 | 能做什么 |
| --- | --- |
| 分类与清单 | 新建、重命名和删除分类。待办可原地改名、拖动排序、滑动删除，也能多选后跨分类移动。 |
| 步骤与备注 | 把一条待办拆成可逐项勾选的步骤，在详情里写备注。列表可展开步骤，并标记有备注的待办。 |
| 完成与撤销 | 已完成的待办折叠收纳，可随时恢复。误完成或误删后，可在五秒内撤销。 |
| Windows 置顶与贴顶 | 将常看的待办单独放进可缩放的置顶浮窗。主窗口和浮窗都可贴屏幕上沿收起，悬停时展开。也可通过系统托盘唤回主窗口或浮窗。 |
| Android 主屏幕小组件 | 显示当前分类的未完成待办，可滚动查看，支持从桌面打开新增待办或发起同步。 |
| 局域网双向同步 | Windows 和 Android 在同一局域网内扫码或手动配对，可双向同步分类、待办、步骤和备注。断网时仍可使用，重连后可合并改动。Android 可选在前台每五分钟刷新。 |
| JSON 备份与恢复 | 手动导出，或在选定文件夹后每七天自动导出。导入时可合并到现有清单，也可覆盖恢复。 |
| 外观与音效 | 亮色、暗色或跟随系统，提供五种强调色。完成和删除提示音可开关、调音量、试听或导入自定义音频。 |

## 常用操作

- **打开 Windows 置顶浮窗**。点待办右侧的图钉。也可以从系统托盘显示浮窗。
- **添加 Android 小组件**。长按主屏幕空白处，在系统的小组件列表里添加「Do It 待办」。
- **同步两台设备**。让 Windows 和 Android 接入同一局域网，在电脑端打开「局域网同步 → 开启配对」，在手机端扫码或手动输入地址和配对码，然后点「立即刷新」。
- **保存备份**。进入「设置 → 数据备份」，先选择文件夹，再手动导出或开启自动导出。覆盖导入会删除备份中缺少的本地条目，删除会随局域网同步。

## 数据存储

任务默认保存在设备本地的 SQLite 数据库中。局域网同步由配对设备直接交换数据，无需注册账号。JSON 备份包含分类、待办、步骤、排序、完成状态和备注。备份以明文保存，适合放在自己管理的文件夹中。

## 开发与许可

使用 Flutter 和 Dart 开发。欢迎通过 Issues 报告问题或提出功能建议，也欢迎提交 Pull Request。维护文档包括[构建与贡献](CONTRIBUTING.md)、[GitHub 发布流程](docs/releases.md)和[版本记录](CHANGELOG.md)。

Do It 原创代码采用 [MIT 许可证](LICENSE)。Flutter 项目模板及第三方依赖沿用各自的许可证，详见 [第三方声明](THIRD_PARTY_NOTICES.md)。
