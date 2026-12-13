# 技术架构

[Swift 包](../Package.swift)只有一个可执行目标和一个测试目标。应用是单进程菜单栏工具。后台采样和面板展示有各自的生命周期，关闭面板不会停止监控。

## 代码导航

| 文件 | 职责 |
|---|---|
| [App.swift](../Sources/Monitor/App.swift)、[InstanceLock.swift](../Sources/Monitor/InstanceLock.swift) | 入口、进程锁、系统通知、状态栏、窗口及外部应用请求 |
| [SystemMetrics.swift](../Sources/Monitor/Metrics/SystemMetrics.swift)、[Readings.swift](../Sources/Monitor/Metrics/Readings.swift) | 读取系统计数，计算 CPU、内存和容量，维护滚动历史 |
| [MonitorStore.swift](../Sources/Monitor/Services/MonitorStore.swift) | 主线程发布快照，管理采样任务、卷刷新、预览和睡眠恢复 |
| [Preferences.swift](../Sources/Monitor/Services/Preferences.swift) | 本地偏好、卷选择、可替换的登录服务 |
| [Panel.swift](../Sources/Monitor/Views/Panel.swift)、[Chart.swift](../Sources/Monitor/Views/Chart.swift) | 主面板、读数格式、布局与按时间绘制的 CPU 曲线 |
| [Settings.swift](../Sources/Monitor/Views/Settings.swift)、[SlimScroller.swift](../Sources/Monitor/Views/SlimScroller.swift) | 设置控件与滚动条 |

## 从启动到退出

1. 正常启动先对当前用户应用支持目录中的 `instance.lock` 获取非阻塞独占锁。文件描述符随进程保留。其他副本直接返回，访达的重开事件也不改变窗口状态。不要删除运行中的锁文件。`--diagnose` 只输出快照，跳过常驻入口。
2. 应用代理持有唯一的 `MonitorStore`。CPU 和内存由 `Reader` actor 串行读取。切换采样间隔时取消旧任务，提交结果前再次检查取消状态。预览使用固定快照、内存偏好和模拟登录服务，不启动真实采集。
3. 展开时按菜单栏按钮所在屏幕的可用高度重新布局。显示完成后切换为展开采样间隔。关闭完成后恢复后台间隔，移除内容控制器，用空弹层替换用过的弹层。窗口、视图和控制器可以释放，历史仍由应用持有。
4. 睡眠时取消采样、磁盘任务和压力事件源，清空 CPU 历史及内存读数。唤醒后重新建立计数基线并刷新卷。首份有效快照返回前隐藏旧容量，仍在挂载的卷保留会话选择。退出时移除事件监听和观察者，系统释放进程锁。

## 异步结果与界面更新

- **卷读取**使用独立串行队列。定时刷新遇到慢读会跳过本轮。挂载、卸载、改名或手动重试递增请求版本，旧结果返回时丢弃并合并重读。睡眠前未完成的请求不能覆盖唤醒后的状态。收到确认卸载的文件 URL 时先按挂载路径移除该卷并清理临时选择，再异步重查。仅收到即将卸载事件时不移除。枚举失败单独标记，恢复时即使数值相同也清除错误。
- **面板更新**通过 Observation 分开跟踪读数和布局。磁盘容量变化复用原控件，身份、名称、路径或读取状态变化才重建列表。显示完成和屏幕参数变化时按弹层所在屏幕复核高度，复用当前正文与操作栏，不重复注册观察。仅在内容超高时创建滚动容器。绘图只发生在视图中。
- **弹层切换**使用原生瞬态 NSPopover。关闭中记录最后一次重开意图，回调先核对弹层身份。通过 NSWorkspace 打开活动监视器，异步失败只恢复仍然有效的请求。后续图标点击或进入设置会使旧请求失效。
- **设置窗口**使用可独立接收键盘焦点的 NSPanel，窗口存活期间复用。登录状态来自 SMAppService.mainApp，注册或注销后重读。UserDefaults 仅存刷新间隔、外观和稳定的卷选择。

界面约定见[使用与交互](UI.md)，指标算法见[指标与性能](METRICS.md)，探针的隔离与复测方法见[回归与测量](../Benchmarks/README.md)。
