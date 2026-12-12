# 监视器 · Monitor

一个点开就能看 CPU 趋势、内存压力和磁盘余量的 macOS 菜单栏工具。

**0.9.3 本地测试版 · 2026-12-12**　主面板采用 B 方案，支持 CPU、内存、Swap、卷余量、偏好设置与活动监视器跳转。应用内的登录项开关取决于系统能否读取服务状态。0.6.1 的本地签名包实测无法读取，开关禁用，可直接前往系统设置。未注册或注销真实登录项。

## 运行

从源码首次运行时，先按下方构建步骤生成应用包。在访达中打开 `dist/Monitor.app`。首次启动后点菜单栏波形图标查看面板。同一用户只运行一个实例。重复打开应用时保持当前状态，仍由菜单栏图标控制面板。点齿轮更改设置，点更多菜单退出。

以下为设计参考，实测值随当前设备和负载变化。

![主面板 B 方案](docs/images/panel.png)

| 文档 | 解决的问题 |
|---|---|
| [产品范围](docs/PRODUCT.md) | 第一次启动会发生什么，各选项默认值是什么 |
| [界面与交互](docs/UI.md) | 点击三个入口后如何显示、返回和处理错误 |
| [技术架构](docs/ARCHITECTURE.md) | 窗口、设置、系统服务和采样如何分工 |
| [指标定义](docs/METRICS.md) | 数值怎样计算、验证和降级 |
| [0.9.4 内存来源复核](docs/ALLOCATION-0.9.4.md) | 空弹层和正文对照、颜色转换分配与后台唤醒 |
| [0.9.3 内存专项](docs/MEMORY-0.9.3.md) | 按需滚动、四轮开合对照和后台内存回落 |
| [0.9.2 长期稳定性验证](docs/STABILITY-0.9.2.md) | 31 分钟桌面实测、收起后资源回落和重复开合 |
| [0.9.1 指标验证](docs/ACCURACY-0.9.1.md) | 已用内存估值的实测差异及 CPU、Swap 和磁盘对照 |
| [0.9.0 日常交互验证](docs/INTERACTION-0.9.0.md) | 快速重开、失败反馈、设置窗口和同名卷如何验证 |
| [0.8.1 后台与单实例验证](docs/BACKGROUND-0.8.1.md) | 关闭后还剩多少开销、怎样保证历史连续及避免重复启动 |
| [0.8.0 内存和唤醒复查](docs/PERFORMANCE-0.8.0-AUDIT.md) | 复核 66.45 MB 异常点、进程历史峰值及重绘时的中断唤醒 |
| [0.8.0 原生界面对照](docs/PERFORMANCE-0.8.0.md) | 三种实现的内存对照、收起释放、重开耗时和待复测项 |
| [0.7.1 布局重构](docs/PERFORMANCE-0.7.1.md) | 分区刷新、单份滚动内容、桌面短测和模拟数据对照 |
| [0.7.0 性能复测](docs/PERFORMANCE-0.7.0.md) | 收起后的开销、重开延迟、历史连续性和曲线绘制对照 |
| [性能基线](docs/PERFORMANCE-0.6.3.md) | 查看首次打开前、展开和再次收起后的开销及短对照 |
| [开发及验收](docs/ROADMAP.md) | 每个版本交付和检查什么 |
| [开发约定](AGENTS.md) | 后续实现时遵循哪些项目约定 |

## 构建与测试

部署目标为 macOS 14 及以上。本机测试包为 Apple Silicon 版本。本机使用 macOS 27.2.1、Swift 6.4.2、macOS SDK 27.2 和 Command Line Tools 构建，无第三方依赖。在项目根目录运行以下命令。

```sh
Scripts/swiftpm.sh test
Scripts/package.sh
```

脚本生成 `dist/Monitor.app` 和 `dist/Monitor-macOS.zip`，校验包标识、签名和解压后的可执行文件。默认临时签名，未公证。若已有稳定签名身份，可通过环境变量 `SIGN_IDENTITY` 指定。真实登录项验收还需固定安装路径和可恢复的测试账号。

```sh
# 读取本机快照后退出。受限终端可能无法读取压力和 Swap。
dist/Monitor.app/Contents/MacOS/Monitor --diagnose
# 展开带“模拟数据”标记的面板。设置仅在内存中生效，登录项使用模拟服务。
dist/Monitor.app/Contents/MacOS/Monitor --preview --show-panel
```

先退出正在运行的实例再运行交互预览。实测结果与待验收项见 [开发及验收](docs/ROADMAP.md)。
