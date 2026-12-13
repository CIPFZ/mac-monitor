# 回归与测量

在项目根目录运行。常规测试用 `Scripts/swiftpm.sh test`。本目录提供需要独立进程、真实系统读数或桌面窗口的补充检查。脚本将探针编入临时副本，不修改正式应用或真实登录项。

## 按改动选择检查

| 命令 | 检查内容 | 通过条件 |
|---|---|---|
| `Benchmarks/check-instance.sh` | 多进程争用同一把锁 | 16 个进程仅 1 个持有，退出后可重新获取 |
| `Benchmarks/check-package.sh` | 临时工程注入打包失败 | 首次发布、升级和回退通过。路径无效、图标缺失、截断或配置错误时保留原产物 |
| `Benchmarks/check-summary.sh` | 复算固定样本并构造异常输入 | 汇总与预期一致，拒绝计数回退、历史缺失、遮挡、超时和不完整记录 |
| `Benchmarks/devices.sh` | 受控慢读、密集刷新、读取中断开、失败恢复和连续模拟睡眠唤醒 | 20 项为 true，末行有 `# complete` |
| `Benchmarks/updates.sh` | 1,000 次模拟读数更新 | 每批 200 次指标回调，布局回调为 0 |
| `Benchmarks/replay.sh` | 真实采集、无窗口重建 50 次，约 1 分钟 | 控制器释放，未过期历史保留，稳定时各有一个采样和磁盘循环，停止后均为零 |
| `Benchmarks/memory.sh` | 三个独立进程依次创建面板和设置控制器 | 每轮都到达 settings_released，弱引用已释放。无窗口数据不代表桌面峰值 |
| `Benchmarks/accuracy.sh` | 约 1 分钟，比较全机与逐核计数、内存估算、卷块统计 | 核对 12 个区间和可用性。加 `--desktop` 构建独立桌面包，与活动监视器按时间配对 |

## 桌面测试

执行 `Benchmarks/build.sh` 加下表选项，从访达打开输出的应用。一次只运行一个测试包，保持屏幕唤醒，避免遮挡和额外操作。测试包使用独立标识、内存偏好和模拟登录服务。交互测试用模拟双卷，资源测量读取真实设备。CSV 生成在测试包旁边。

| 选项 | 用途与判定 |
|---|---|
| `--interaction` | 固定弹层，模拟活动监视器启动失败。用 `diff -u Benchmarks/Fixtures/interaction.csv 本次记录.csv` 逐项核对 38 个结果和完成标记。覆盖键盘、深浅色、窗口复用、240 pt 矮屏与恢复、重开请求及登录状态回读 |
| `--transient` | 保留原生收起行为。看到 ready,true 后 45 秒内单击面板外部一次，等自动重开并退出。七项均应通过。另记真实鼠标操作，焦点记录只包含状态变化，无法证明发生过点击 |
| `--preview-many` | 手动检查 16 个模拟卷的截断、滚动、开关及底部操作。结束后从更多菜单退出 |
| `--idle` | 后台四个一分钟窗口，依次为首次打开前、开合一次后、累计六次后、继续收起。检查采样间距、历史时间戳和旧弹层释放 |
| `--residency` | 双卷面板 320 × 419 pt，四次开合，约 85 秒。展开 3 秒、收起 7 秒，首轮额外展开 20 秒，末轮额外收起 12 秒。结束时一次写入 CSV，核对峰值、显示耗时和历史 |
| `--full-vm` | 预热 1 分钟，收起、展开、再收起各 10 分钟。记录进程与 VM 分项。无选项时使用相同时序，只记录基础计数 |
| `--profile`、`--profile-vm` | 短测，分别记录基础计数或附加分项。仅作快速排查 |
| `--latency` | 六次开合，区分同步调用耗时与含动画的显示耗时。核对三项布尔标志和末尾 settled_bytes |
| `--retention` | 测试副本延迟解除控制器引用，比较保留与释放后的占用 |
| `--attribution panel`、`--attribution empty`、`--attribution detached` | 分别测完整面板、空弹层和独立正文。保持双卷配置，比较内存分项和关闭后的存活对象 |
| `--presentation` | 对照空弹层、完整面板和动画开关。高频采样仅用于定位峰值 |
| `--redraw [Sources]` | 真实采样持续运行，依次测完整刷新、只更新读数、暂停指标显示，再逆序测一次。可传入另一版本的 Sources 目录，用同一探针复测 |

交互测试对收起、展开和设置窗口三种状态直接调用应用的重开回调。模拟登录服务初始为已启用，在设置打开后模拟系统关闭登录项，触发应用激活回调，再次进入设置时核对状态及写入次数。该检查不触发真实的访达重开事件或登录授权。

## 复算与比较

以下命令用固定样本演示。实测时把最后的 CSV 路径换成同一模式的新记录。

```sh
mkdir -p .build/ModuleCache
xcrun swiftc -module-cache-path "$PWD/.build/ModuleCache" Benchmarks/Inspect.swift -o .build/Inspect
xcrun swiftc -module-cache-path "$PWD/.build/ModuleCache" Benchmarks/Summarize.swift -o .build/Summarize
.build/Inspect Benchmarks/Fixtures/idle.csv
.build/Summarize Benchmarks/Fixtures/stability.csv
.build/Summarize Benchmarks/Fixtures/stability.csv --minutes
```

- Inspect 读取 idle、residency、attribution、presentation 和 redraw。Summarize 读取完整长测、短测与 retention。长测和 Inspect 输入需要 `# complete`，短测以 `# profile` 结束。仅完整 VM 长测支持 `--minutes`。
- 四次开合检查遇到 `# incomplete` 时，先看失败轮次、检查阶段与总用时。历史校验失败时，`prior`、`unexpired`、`current` 分别为切换前、仍在 60 秒窗口内和当前的点数，`last_age_s` 是切换前最后一点距当前采样的秒数。没有可比的旧点或未过期点顺序不符都算未通过。
- 重绘对照中，每组 21 个样本对应 20 个区间。每个区间须有一次指标观察回调，完整刷新组绘制一次曲线，其他组不绘制曲线。如果窗口遮挡、额外重绘或回调缺失干扰对照，检查环境并重测。合并同模式两组时，用唤醒总次数除以两组总时长。
- 比较相同构建模式、采样间隔、卷数和显示配置。CPU 按单核计算，唤醒取累计计数差除以实际时长，物理占用按时间加权。区分采样最大值、P95 和进程累计峰值。口径与示例见[指标与性能](../docs/METRICS.md)。
- 本地分配分析用 `Benchmarks/stacks.sh`，只检查脚本启动的子进程。等待 complete 标记后编译 `Benchmarks/CurveStacks.swift`，将输出目录传给它分析 ColorSync 特征。采集会改变开销。系统拒绝读取时停止，不改变系统保护设置。

## 固定样本

[Fixtures](Fixtures/) 只保留校验所需的输入和预期输出。profile 和 profile-vm 分别覆盖 12 列与 22 列格式。stability 覆盖完整长测与逐分钟分析。其余文件覆盖各类专项测量和交互检查。测量样本来自整理前的 Git 提交 `e08dafe`，其中 idle 和 residency 来自 0.9.8 复测。interaction 是 0.9.9 的窗口检查预期。样本用于校验分析工具，当前版本的性能需另行实测。

新测量默认留在 `.build/`。仅在增加回归场景或调整格式时更新必要样本，使用相对时间，移除可识别信息并核对转换前后的汇总。不要提交原始日志、分配调用树或用户的资源历史。
