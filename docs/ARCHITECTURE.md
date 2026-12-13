# 技术架构 · 0.9.1

以 macOS 14 为初始部署目标，优先在 Apple Silicon 验证。先用一个 Swift 应用目标和一个测试目标，按职责分目录，不引入第三方运行时依赖。

## 组件与数据方向

| 组件 | 职责 | 验证方式 |
|---|---|---|
| App | AppKit NSStatusItem 与瞬态 NSPopover，LSUIElement 隐藏 Dock。AppDelegate 持有唯一的 MonitorStore 与设置窗口 | 同一时刻最多一个设置窗口。收起面板不会销毁采样历史 |
| Views | AppKit 展示快照，Core Graphics 按时间与采样段绘制折线、渐变和孤立点。设置使用 NSSwitch 和 NSPopUpButton，更多使用 NSMenu | 模拟时钟和快照覆盖双外观、空值、长卷名 |
| MonitorStore | 主线程通过 Observation 发布 CPU 历史、内存读数、卷列表和错误状态 | 单个采集器失败时其他分区照常刷新 |
| 采样调度 | MonitorStore 管理周期、睡眠与恢复。Reader actor 串行读取 CPU 和内存，主线程用系统运行时间记录历史 | 切换间隔时取消旧任务，丢弃过期结果，不并发重入同一采集器 |
| Collectors | CPU、内存与卷信息分别实现，阻塞式卷查询放在独立后台队列 | 以固定原始计数测试公式和失败分支 |
| Preferences | UserDefaults 保存刷新间隔、外观及卷选择。卷优先用 UUID，缺失时仅本次挂载有效 | 重启、改名、同名外置卷和拔插 |
| SystemServices | 登录项、外部应用启动、设备信息和系统事件。登录服务可注入模拟实现 | 可模拟登录项批准、禁用、读取或写入失败，无需改变测试机登录项 |

## 单实例

正常启动时在创建应用代理和采样器之前，尝试为当前用户的应用支持目录下的 instance.lock 加非阻塞独占锁。该文件为空，不保存监控数据或进程号。应用保留文件描述符直至进程退出。系统释放锁后下次启动即可复用同一文件，运行期间不要删除它。并发启动的其他副本直接返回，无需轮询或跨进程消息。无法创建或打开锁文件时记录错误并退出，避免多个采样器并行运行。

访达向已有实例发送重新打开事件时，应用返回 false，保持当前状态。命令行诊断只打印快照后退出，不创建图标或常驻采样器。独立测试包使用不同标识，运行基准测试时仍需避免与其他测试包重叠。

## 面板更新范围

主面板和设置页用 AppKit 实现。应用级 MonitorStore 负责历史与偏好，PanelController 使用 Observation 分开监听指标和布局。CPU 与内存一次采样对应一次指标更新。磁盘定时刷新遇到在途读取时跳过，卷变化或手动重试才要求丢弃旧结果并重新读取。磁盘快照完全相同时跳过写入。单独处理读取失败与恢复，允许恢复时沿用上次成功的数值。主面板和设置页按卷标识、名字、路径、显示标题和读取状态判断是否重建列表。仅余量改变时复用控件，更新容量文字和进度条，保持滚动位置和设置开关焦点。

用 NSPopover 的关闭通知区分正常、关闭中和等待重开三种状态。在旧弹层释放后处理最后一次展开请求。活动监视器的异步请求只在仍有效时恢复面板，随后点图标或进入设置会使旧请求失效。没有新增轮询任务。

## 关键交互

1. 启动时读取偏好，建立 CPU 基线，监听内存压力、卷挂载和睡眠通知。入口常驻，采样独立于视图。确认功能和体验后再评估性能收益。保持现有刷新间隔、60 秒历史、低频后台更新和错误处理。
2. 每次展开根据按钮所在屏幕的可用高度、卷数和错误提示，按整点计算内容高度与操作栏高度。正文能完整显示时直接放在根视图中。仅在高度不足时创建 NSScrollView 包裹原正文，操作栏保持可见。恢复足够高度后移除滚动容器，正文回到原点。AppKit 按窗口实际缩放比例绘制。打开时显示已有历史，显示完成后切换采样间隔。关闭回调核对弹层身份并恢复后台节奏，断开内容控制器，换成未创建窗口的空弹层，继承外观与行为。
3. 进入设置或活动监视器时关闭弹层。设置使用带 nonactivatingPanel 样式的 NSPanel，在应用未激活时也能接收键盘输入。切到其他应用时保留设置窗口，窗口重新获得键盘焦点时若应用尚未激活则补读登录项。窗口打开期间复用，关闭后只记住本次会话的位置和滚动偏移，放开窗口与控制器。旧位置超出当前屏幕则居中。主面板和设置页沿用 3 pt 的 NSScroller 滑块及系统命中区域。

4. 登录项只通过 SMAppService.mainApp 管理。注册或注销后读回 status。requiresApproval 或无法读取状态时提供 openSystemSettingsLoginItems()。偏好中不另存一个可能失真的启用标志。
5. 通过 NSWorkspace 按 com.apple.ActivityMonitor 查找系统应用并请求打开，复用已运行实例。这个标识已从本机应用包核对。无需辅助功能权限或脚本控制其窗口。
6. 睡眠时暂停采样，唤醒时清除失效基线并重查卷。退出时取消任务、移除观察者，不触碰登录项。

## 开发参考

- [菜单栏图标](https://developer.apple.com/documentation/appkit/nsstatusitem) · [弹出面板](https://developer.apple.com/documentation/appkit/nspopover)
- [主应用登录项](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp) · [等待批准](https://developer.apple.com/documentation/servicemanagement/smappservice/status-swift.enum/requiresapproval)
- [NSWorkspace](https://developer.apple.com/documentation/appkit/nsworkspace)
