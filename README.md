# 监视器 · Monitor

macOS 菜单栏里的系统监视器。点开波形图标，就能查看最近一分钟的 CPU 趋势、内存压力、Swap 和本地磁盘余量。需要排查具体进程时，点「打开活动监视器」。

**当前版本为 0.9.9 本地测试版**，需要 macOS 14 或更高版本。应用只在本机采集，监控历史仅保存在内存中。

![主面板浅色与深色设计示意，设备和读数均为示例](docs/images/panel.png)

## 从源码运行

使用带 macOS SDK 的 Swift 6 工具链，在项目根目录执行以下命令。项目没有第三方依赖。

```sh
Scripts/swiftpm.sh test
Scripts/package.sh
```

在访达中打开蓝底白色波形的 `dist/Monitor.app`。启动后，菜单栏会显示单色波形，Dock 中不显示图标。重复启动会沿用当前实例，保留已有采样和窗口状态。

- 点击波形图标展开，再点图标、点面板外部或按 Esc 收起。
- 点齿轮选择刷新间隔、外观和要显示的磁盘。登录时自动启动由你开启。
- 点省略号查看关于信息或退出。退出后保留设置。

打包还会生成 `dist/Monitor-macOS.zip`。默认使用临时签名，未经公证。登录项服务不可用时，可从设置页前往系统设置。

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
