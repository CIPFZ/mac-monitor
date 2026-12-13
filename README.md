# 监视器 · Monitor

macOS 菜单栏里的系统监视器。点开波形图标，就能查看最近一分钟的 CPU 趋势、内存压力、Swap 和本地磁盘余量。需要排查具体进程时，点「打开活动监视器」。

**v1.0.0** · macOS 14 或更高版本。收起面板后每 3 秒采样一次，最近 60 秒的 CPU 历史只保存在内存中。

![主面板浅色与深色设计示意，设备和读数均为示例](docs/images/panel.png)

## 下载安装

发布包适用于搭载 Apple Silicon 的 Mac。在 [GitHub Releases](https://github.com/CIPFZ/mac-monitor/releases) 下载同一版本的应用 ZIP 和 `.zip.sha256` 校验文件，将两者放在同一目录。若下载到默认的「下载」文件夹，在「终端」中运行以下命令。

```sh
cd ~/Downloads && shasum -a 256 -c Monitor-v1.0.0-macOS-arm64.zip.sha256
```

确认显示 `OK` 后，解压 ZIP，将 `Monitor.app` 移到「应用程序」并双击打开。若校验失败，请停止安装并重新下载。

### 首次打开

监视器使用临时签名，未经 Apple 公证。如果 macOS 提示 Apple 无法验证 Monitor 是否包含恶意软件，请先确认下载来源可信、校验通过，再按以下步骤操作。

1. 点「完成」，保留应用。
2. 打开「系统设置」→「隐私与安全性」，向下滚动找到 Monitor 被阻止的提示。
3. 点「仍要打开」，按系统提示验证身份并确认打开。

若系统明确提示应用已损坏或会损害电脑，请勿继续打开，参阅 [Apple 的安全提示说明](https://support.apple.com/zh-cn/102445)。

## 从源码运行

使用带 macOS SDK 的 Swift 6 工具链，在项目根目录执行以下命令。项目没有第三方依赖。

```sh
Scripts/swiftpm.sh test
Scripts/package.sh
```

脚本按本机架构生成 `dist/Monitor.app` 和 `dist/Monitor-macOS.zip`，仅供本地开发和验证。

## 开始使用

用访达打开 `Monitor.app`。波形图标只出现在菜单栏，Dock 中不显示图标。重复启动会沿用当前实例，保留已有采样和窗口状态。

- 点击波形图标展开，再点图标、点面板外部或按 Esc 收起。
- 点面板右下角的齿轮，选择刷新间隔、外观和要显示的磁盘。
- 点省略号查看关于信息或退出。退出后保留设置。

如需登录时自动启动，先退出正在运行的监视器，将应用放到固定位置并从那里启动。点齿轮，在「通用」第一行开启。若提示「系统未找到此登录项」，点右侧「尝试开启」。开关点亮表示系统已确认启用。若提示等待批准，请按指引前往系统设置。

## 预览和诊断

交互预览与正常启动共用单实例限制。先退出正在运行的监视器，再启动预览。预览使用模拟读数和模拟登录服务，设置仅在本次运行中生效。

```sh
dist/Monitor.app/Contents/MacOS/Monitor --preview --show-panel
```

只需查看一次真实读数时，可运行以下命令。程序输出快照后退出。受限环境可能无法读取内存压力或 Swap。

```sh
dist/Monitor.app/Contents/MacOS/Monitor --diagnose
```

## 项目文档

| 想了解什么 | 入口 |
|---|---|
| 设置默认值、键盘操作、错误处理 | [使用与交互](docs/UI.md) |
| 采集、窗口和单实例如何协作 | [技术架构](docs/ARCHITECTURE.md) |
| 指标算法、数据缺失与性能基线 | [指标与性能](docs/METRICS.md) |
| 测试工具和结果判读 | [回归与测量](Benchmarks/README.md) |
| 打包、签名、待验证场景 | [发布验收](docs/RELEASE.md) |
| 修改代码和维护文档 | [开发约定](AGENTS.md) |
