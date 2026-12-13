# Monitor 本地性能测量

在项目根目录运行 `Benchmarks/build.sh`。脚本将源码复制到一个新的临时目录，只在副本中加入进程计数探针，使用 Swift 6、`-O` 和全模块优化编译。脚本会打印独立的 `MonitorBaseline.app` 路径。正式应用、偏好与登录项保持不变。

## 运行流程

在有桌面会话的 Mac 上，从访达打开这个测试包一次。它使用独立标识和默认设置，读取真实设备的 CPU、内存和卷信息，测量数据只含测试进程自身的资源计数。整个过程约 31 分钟。

1. 预热至少 60 秒，面板收起。
2. 保持收起至少 600 秒，默认每 3 秒采样一次。
3. 自动展开面板，等待至少 3 秒后记录至少 600 秒，默认每秒采样一次。测试版在此阶段固定弹层，其他窗口获得焦点时也不会自动收起。
4. 收起面板，等待至少 3 秒后确认原控制器弱引用已清空，继续记录至少 600 秒，再自动退出。

测试期间不要点击测试图标、关闭面板或打开设置。保持屏幕唤醒，避免切换桌面或遮住整个面板。程序不改变系统休眠设置。结果保存在测试包同级的 `run-<UUID>.csv`，大约 30 秒写入一批。只有包含 `# complete` 结束标记且通过校验的记录才能作为基线。若测试被中断，保留现场原因，重新启动测试包产生新的文件。

## 汇总

在项目根目录运行以下命令，将最后一个参数换为本轮生成的具体 CSV 路径。

```sh
xcrun swiftc -module-cache-path "$PWD/.build/ModuleCache" Benchmarks/Summarize.swift -o .build/Summarize
.build/Summarize "本次记录的路径"
```

只有复核旧版 0.6.3 主测量时才在文件名后追加 `--legacy-0.6.3`，允许收起后只记录 60 秒。汇总器检查阶段顺序、时长、面板显示状态、可见性和进程计数单调性。异常记录不用于达标判定。另需查看最大采样间距，排查长时间停顿。

- CPU 使用 `getrusage(RUSAGE_SELF)` 的用户态与内核态 CPU 时间之和，除以单调时钟经过时间，单个核心满载为 100%。峰值取相邻两次采样之间的最高平均值。
- 内存以 `ri_phys_footprint` 为主要指标，另报 `ri_resident_size`。均值按相邻采样间隔做梯形积分，峰值为采样最大值，单位为十进制 MB。
- 唤醒采用 `proc_pid_rusage` 的中断唤醒与处理器封装空闲唤醒两项累计值的阶段差值，分别报告，不相加。它们描述处理器唤醒，与 Mac 整机从睡眠恢复的次数无关。
- `proc_pidinfo` 返回线程数。Swift 并发任务可以共用线程，线程数不能验证采样任务是否重复。

探针复用每次采样完成的时机。自测包含读计数、少量字符串格式化和批量写入的开销。不会另开高频定时器。此方法衡量应用自身进程，不包含 WindowServer 和其他进程。原始记录留在本地构建目录，正式应用的资源历史仍仅存在内存中。

## 对照和重放

- `Benchmarks/build.sh --retention` 构建独立的短对照版。预热、收起和展开各至少 15 秒，随后收起并保留原视图至少 60 秒，再解除弹层对视图控制器的引用，继续至少 60 秒。结束时用弱引用检查控制器是否释放。同一个汇总器可解析完整记录。这个实验有先后顺序，仅用于筛选优化方向。
- `Benchmarks/replay.sh` 在临时副本中加入任务计数，用真实采集器和模拟登录服务做 50 次无窗口重放。每次新建面板控制器、测量布局，展开状态保持 0.5 秒，收起状态保持 0.5 秒。每次收起后检查控制器弱引用、最近 60 秒内所有未过期样本的连续性、常驻采样循环、磁盘计时循环和当时正在运行的磁盘读取任务。第 0 行是初始状态，第 51 行是停止后。若碰到慢盘，读取任务可能尚未结束，应结合耗时复核。此项不含真实窗口绘制、动画和焦点转移。

## 重开速度

运行 `Benchmarks/build.sh --latency` 后，从访达启动打印路径中的测试包一次。预热 7.5 秒，自动首次打开并重开 5 次，每次在显示调用返回后等待 1.2 秒再关闭，关闭调用返回后等待 1.5 秒。最后再等 8 秒，测试进程自动退出。结果写入同级的 `timing-<UUID>.csv`。须有第 0 至 5 轮记录和末行 `# settled_bytes`。测试进程与主测量分开运行。

- `sync_ms` 从进入打开流程计到调用返回。`did_show_ms` 从相同起点计到 AppKit 显示完成回调，含系统动画。两者均不表示用户点按至第一帧的耗时。区分首次值与后五次中位数。
- `history_preserved` 要求打开前的所有点按原顺序保留在更新后的开头。短测总时长不到 60 秒。旧版和中间对照的初版探针只检查打开前最后一个点，预热时间为 6 秒。
- `host_released` 检查关闭后原控制器的弱引用。0.8.0 还用 `popover_released` 检查旧弹层自身是否已经释放。`open_bytes` 和 `closed_bytes` 是单次物理内存采样，`closed_heap_bytes` 是 malloc 当前在用字节。两种口径有重叠，不能相加或相减推算具体框架占用。

`results` 中原始的 baseline、retention 和 replay 三份汇总来自 0.6.3。带版本号的文件记录后续实测。带 canvas 后缀的是仅释放视图、沿用原图表的中间对照。正式应用不含探针。

## 视图更新与分区对照

`Benchmarks/updates.sh` 用双卷模拟数据预热 90 次，再做五批各 200 次更新。临时副本统计指标和布局的观察回调。每次一起写入 CPU 与内存后等主线程更新一次。要求每批 200 次指标更新，卷和错误状态没有变化时布局回调为零。计时包含模拟写入、任务切换、视图更新、布局检查与计数，不包含窗口合成或屏幕绘制。旧版使用 SwiftUI body 计数和同步测量，耗时不可直接比较。

`Benchmarks/build.sh --profile` 构建独立的 MonitorProfile.app，供开发时做短时桌面对照。预热和初次收起各至少 9 秒，展开至少 120 秒，再次收起至少 60 秒。结束标记为 `# profile`，汇总器会提示短测。与 31 分钟的完整测量分开记录。两者均使用真实采样，默认展开 1 秒、收起 3 秒。每次只运行一个同标识的测试包。

## 0.8.0 内存分段与交互检查

每个命令启动三个独立无窗口进程，每个进程使用相同的模拟数据和模拟登录服务。A 的第二个参数指向解压的 0.7.1 源码。B 的设置页副本在 Alternatives 目录中，仅用于对照，不进入产品。

```sh
Benchmarks/memory.sh A /path/to/0.7.1/Monitor/Sources/Monitor
Benchmarks/memory.sh B
Benchmarks/memory.sh C
```

依次读取进程启动、准备快照、创建并布局主面板、释放主面板、创建并布局设置页、释放设置页六个阶段。释放时检查弱引用。结果包含进程物理内存、malloc 在用字节与 RSS，不能相加。

- `Benchmarks/build.sh --stages` 通过模拟登录服务和真实资源采样，测量同一进程的空弹层、完整弹层和设置窗口。为分开测量释放内容与释放弹层的差异，临时副本推迟替换弹层。过程中有约 6 秒空白窗口，设置会短暂打开并自动关闭。必须看到最后一行 `# complete`。单点值会受到框架预热和系统回收的影响。
- `Benchmarks/build.sh --preview-many` 创建 16 个含长卷名的模拟卷，设置只保存在当前进程，使用模拟登录服务。启动时直接展开，检查滚动、固定操作栏、外观、快捷键和卷选择。测试后从更多菜单退出。

## 峰值和唤醒复查

在项目根目录分别构建测试包。通过访达依次启动，等前一个测试包退出后再运行下一个。每次生成的 CSV 位于相应测试包旁。保持默认 1 秒刷新、同一屏幕和窗口可见。不要同时运行两个实验。首次启动有可能延迟，等待目录中出现新文件，避免因重复启动产生重叠数据。

```sh
Benchmarks/build.sh --profile-vm
Benchmarks/build.sh --profile-vm /path/to/0.7.1/Monitor/Sources
Benchmarks/build.sh --presentation
Benchmarks/build.sh --redraw
xcrun swiftc -module-cache-path "$PWD/.build/ModuleCache" Benchmarks/Inspect.swift -o .build/Inspect
Benchmarks/check-summary.sh
```

- `--profile-vm` 沿用短测时序，采集额外的任务内存与堆统计。仍用 Summarize 分析。可指定旧项目的 Sources 目录，需兼容相同探针注入点。进程在两个版本中使用同一套测量代码。额外计数有成本，跨版本对照要用同一种模式。默认长测和 `--profile` 保持原来较轻的计数方式。
- `p95_footprint_MB` 取排序后第 ⌈0.95 × 样本数⌉ 个样本。每阶段的 `peak_footprint_MB` 为采样最大值。`lifetime_peak_at_start_MB` 和 `lifetime_peak_at_end_MB` 为该阶段首尾记录时内核报告的整个进程历史峰值，包含前面各阶段和过渡期。旧格式留空。历史峰值不变只能排除更高的峰值。任务内存各分项、RSS 和堆统计相互重叠，禁止相加。
- `--presentation` 使用真实资源和模拟登录服务，对照相同预期尺寸的空弹层与完整面板，交替测试系统动画开关。仅测试副本改变动画。每轮打开后和收起后以约 16 毫秒的等待间隔取样，8 轮逆序重复。主线程忙时可能错过瞬时分配。此实验不评估功耗或唤醒。使用 `.build/Inspect 具体的presentation文件.csv` 分析。
- `--redraw` 保留真实采样，测试副本依次更新全部指标、只更新读数和内存条、暂停指标显示，再逆序重复。每段统计 20 个完整间隔，切换后跳过过渡点。使用 `.build/Inspect 具体的redraw文件.csv` 分析。图表绘制、指标观察和布局观察计数来自测试副本。滚动、卷刷新等也可能触发重绘。
- `results/audit` 中 prior 和 repeat 分别为原始短测和增加分项后的复测。两列时间数值已转换成相对秒数，保留时间差与计数。汇总器兼容 12 列和 22 列，检查计数回退、遮挡和未完成的测量。回归脚本复算四份汇总，并检查四类无效输入。另用 Inspect 复算两项专项实验，拒绝重绘分段之间的异常长间隔。

## 0.8.1 后台与单实例

```sh
Benchmarks/check-instance.sh
Benchmarks/build.sh --idle /path/to/0.7.1/Monitor/Sources
Benchmarks/build.sh --idle
xcrun swiftc -module-cache-path "$PWD/.build/ModuleCache" Benchmarks/Inspect.swift -o .build/Inspect
```

单实例验证使用临时目录和正式锁实现。16 个独立测试进程竞争一把锁，仅允许一个成功，跳过正常清理退出后再验证可重新取得锁。这里不启动实际菜单栏应用。

两个后台对照包依次从访达各启动一次，完成后自动退出。默认 1 秒面板刷新、3 秒后台采样，使用真实系统读数和模拟登录服务。只记录应用自身计数、历史长度、覆盖时间和对象释放状态。预热至少 9 秒，记录首次展开前、单次开合后、再开合 5 次后及随后继续收起四个阶段，每段至少 60 秒。记录复用已有采样循环，过渡阶段不纳入均值。每次采样核对未过期点是否连续，收起后检查旧控制器是否已释放。最后一列为旧弹层对象仍存活的标志，旧版会复用这个对象。分析时运行 `.build/Inspect 路径/idle-编号.csv`。必须看到文件末尾的 `# complete`，另检查输出中每段时长、采样间隔和历史范围。包标识与正式应用隔离。

## 日常交互回归

运行 `Benchmarks/build.sh --interaction`，从访达打开输出的 MonitorInteraction.app。可以给脚本追加旧版 Sources 目录作对照。测试用独立标识、模拟快照和模拟登录服务。仅在源码副本中让活动监视器查找立即失败，不启动外部应用。测试包会短暂激活、弹出面板、打开和最小化设置，随后自行退出。

在同目录检查 `interaction-<UUID>.csv`，末行应为 `# complete`。0.9.5 共 26 项，全部应为 true。测试期间保持测试包在前台。若 active 或 key_window 失败，先排除切换应用的干扰。通过菜单栏按钮的 performClick 和应用动作切换面板，向测试包自己的 AppKit 事件分发入口发送 Tab、Shift+Tab、空格和 ⌘W，Esc 直接交给键盘处理函数。弹层固定为 applicationDefined。按键失败后，脚本仍直接打开或关闭设置以继续其他检查。各项结果单独判定。实测范围见 [键盘与辅助功能](../docs/KEYBOARD-0.9.5.md)。

## 0.9.1 指标对照

`Benchmarks/accuracy.sh` 使用正式采集代码与逐核计数、卷块统计做约一分钟对照。加 `--desktop` 构建独立桌面程序，打开后自动采集并退出。每份 VM 快照同时计算 0.9.0 和新版估值。结果、局限及复测方法见 [指标验证](../docs/ACCURACY-0.9.1.md)。

## 0.9.2 长测与每分钟趋势

执行 `Benchmarks/build.sh --full-vm`，从访达启动输出的 MonitorStability.app。使用内存中的默认偏好、模拟登录服务和真实设备指标。测试副本的菜单栏图标不响应点按，避免与正式应用的图标混淆。预热 60 秒，首次展开前、展开和再次收起各测 600 秒，另留开合过渡时间。测量期间不改变系统休眠设置。请保持屏幕唤醒和面板可见。

在原采样循环中同时采集进程物理占用历史峰值、堆和图形内存分项。与轻量探针的 CPU 和唤醒读数只能作参考对比。面板改变状态前，检查最近一分钟有效历史的时间跨度至少为 55 秒，允许后台约 3 秒的采样间隔。改变状态后逐一核对仍在 60 秒内的旧点时间及顺序。收起后检查旧控制器释放。出错时保留诊断信息，中断记录不能当完整结果。

用上面的方式编译 Summarize。对同一份记录分别运行以下两条命令。

```sh
.build/Summarize "本次记录的路径"
.build/Summarize "本次记录的路径" --minutes
```

第二条命令仅接受包含完整 VM 分项和结束标记的长测。按阶段首点计时，以达到每个整分钟的首个样本为边界。相邻窗口共用端点，内存按实际时间加权，CPU 和唤醒用计数差除以实际时长。每分钟与整段的结果略有差异属于正常情况。分析时还会拒绝间隔短于目标周期 90%、达到两个周期、过渡超过 10 秒的记录。以上是测量质量检查，不改变应用的刷新策略。堆、图形内存与物理占用统计范围重叠，不能相加。

先让测试完整结束，再分别运行 `--idle` 和 `--presentation` 对照。后者的高频采样只用于检查过渡峰值及分项。归档时将时间戳与系统运行时间分别减去首行对应值，核对转换前后两份汇总一致。不归档用户的系统用量历史。

## 0.9.3 直接显示正文与常驻滚动容器的对照

在同一工作区使用同一个探针和两套源码。以下命令把旧源码解到独立的临时目录。无窗口实验使用模拟双卷，桌面实验使用系统采样、独立默认偏好和模拟登录服务。

```sh
mkdir -p .build
old=$(mktemp -d "$PWD/.build/reference.XXXXXX")
git archive 9f60133 Sources | tar -x -C "$old"
Benchmarks/memory.sh C "$old/Sources"
Benchmarks/memory.sh C
Benchmarks/build.sh --residency "$old/Sources"
Benchmarks/build.sh --residency
xcrun swiftc -module-cache-path "$PWD/.build/ModuleCache" Benchmarks/Inspect.swift -o .build/Inspect
for trace in Benchmarks/results/memory-0.9.3/{before,after}-{1,2}.csv; do
    .build/Inspect "$trace"
done
```

用访达按旧、新、新、旧的顺序逐个启动两个 MonitorResidency.app。每次等进程自动退出，使用同级新生成的 residency-编号.csv。保持双卷面板 320 × 419 pt、屏幕唤醒，避免遮挡。探针保留系统动画，固定弹层避免失焦收起。启动 10 秒后记录起点，四轮开合各等待展开 3 秒和收起 7 秒。第一轮额外展开 20 秒测 CPU 与中断唤醒，最后一轮额外收起 12 秒观察回落。显示延迟取调用展开至收到 popoverDidShow 的时间。检查旧控制器和弹层的弱引用、未过期历史时间戳和末次历史跨度。scrollers 指根视图中 NSScrollView 的数量，与滑块是否可见无关。

对每个文件执行 `.build/Inspect 路径/文件.csv`。仅采用完整、阶段顺序正确、每段等待超时不足 2 秒、计数器单调且历史通过检查的记录。CPU 与唤醒只计算第一轮展开的两个采样点之间的差值。各内存项有重叠，不可相加。更长的收起窗口继续用 --idle 核对。探针代码只编进临时包。

## 0.9.4 首次展开内存分项

同一份应用源码分别构建完整面板、同尺寸空弹层、只构建正文的独立进程。保持默认双卷环境、屏幕唤醒。三个包使用真实采样、模拟登录服务和隔离偏好。通过访达逐个启动，等待每个包写出完整记录并自动退出。没有窗口的 detached 包也会在内存中创建控制器和视图，并按相同节奏切换采样频率。

```sh
Benchmarks/build.sh --attribution panel
Benchmarks/build.sh --attribution empty
Benchmarks/build.sh --attribution detached
xcrun swiftc -module-cache-path "$PWD/.build/ModuleCache" Benchmarks/Inspect.swift -o .build/Inspect
for trace in Benchmarks/results/attribution-0.9.4/{panel,empty,detached}.csv; do
    .build/Inspect "$trace"
done
Benchmarks/check-summary.sh
```

对新记录执行 `.build/Inspect 测试包同目录的具体CSV路径`。比较起点之后的两次开合。探针在展开调用返回后立即读一次，随后计划每隔 16 ms 读取 75 次。openingPeak 取物理内存最高的那个样本，后 11 列留空。peak 列是进程历史峰值。shown 是 75 次轮询结束后再等待 2 秒的样本，closed 与 settled 在关闭约 7 秒与 20 秒采集，末尾再等约 15 秒。未把预热阶段或高频轮询用于计算唤醒。输出时间从探针开始计时，不含应用启动前的等待。对照组使用相同采样、关闭和历史检查。

malloc_dirty 将当前进程 VM 区域按系统 malloc 标签归类，累计 pages_dirtied × 系统页大小。它与在用堆、物理占用、图形分项有重叠。allocated 为分配器报告的总分配空间，不代表实际物理用量。探针不保存内存地址、内容、磁盘名或监控历史数值。窗口及内容控制器用弱引用，视图树用弱引用表。汇总器要求收起时已全部释放。

### 本地分配调用栈

在没有其他测试包运行时，从 macOS 终端执行 `Benchmarks/stacks.sh`。脚本使用 MallocStackLogging=lite，只为本次新建的测试子进程采集两次 malloc_history 调用树。启动约 9 秒、面板关闭约 20 秒后分别等待采集完成。只有日志目录中存在 complete 标记时，才比较 before.txt 与 settled.txt。采集开销会改变内存和耗时，不能直接与普通包比较。原始调用树仅留在被 Git 忽略的本地构建目录，切勿提交。若系统不允许检查测试进程，保留错误提示并停止，无需提升权限或关闭系统保护。

分析完成的调用树时，用以下命令替换最后一行的目录参数。

```sh
xcrun swiftc -O -module-cache-path "$PWD/.build/ModuleCache" Benchmarks/CurveStacks.swift -o .build/CurveStacks
.build/CurveStacks .build/baseline.XXXXXX
```

CurveStacks 仅统计本机 malloc_history 2.0 调用树中 ColorSync 的特定特征。每个 MakeTRC 或 MakeInvertedTRC 节点必须匹配 3 个分配合计 816 KiB。按最近的已知上层函数归组，不重复计入子调用。若系统版本、显示配置或符号发生变化，未匹配到该特征不代表没有颜色转换开销。只归档汇总计数。

### 渐变实验

从本轮基线提取两份临时源码，分别使用直接绘制的 CGGradient 和缓存的灰度遮罩。以下操作只修改临时副本。对照包仍按上述方式逐个启动，脚本不会自动启动面板。

```sh
mkdir -p .build
xcrun swiftc -O -parse-as-library -swift-version 6 -module-cache-path "$PWD/.build/ModuleCache" Benchmarks/Gradient.swift -o .build/Gradient
for variant in cg masked; do
    copy=$(mktemp -d "$PWD/.build/gradient.XXXXXX")
    git archive a5e048c Sources | tar -x -C "$copy"
    patch -d "$copy" -p1 < "Benchmarks/Alternatives/$variant.patch"
    Benchmarks/build.sh --attribution panel "$copy/Sources"
    .build/Gradient "$variant"
done
```

Gradient.swift 单独在透明位图测试渐变填充，记录相对于原版的 8 位预乘 RGBA 差值，不包含图表线条、窗口材质或桌面合成。测试两种外观、两种系统色、两个色彩空间和两种缩放，结果依赖当前系统。

## 慢读与睡眠唤醒

运行 `Benchmarks/devices.sh`，可追加另一份 Sources 目录作为对照。脚本在临时副本中替换磁盘读取和 30 秒等待，偏好仅保存在内存中。使用模拟登录服务，按指定次序推进定时循环、释放磁盘读取，直接调用 MonitorStore 的停止与启动。保留真实 CPU 和内存采集，不更改系统电源或磁盘状态。应有 7 条 true 和末行 # complete。任何检查失败返回非零退出码。见[设备验证](../docs/DEVICES-0.9.6.md)。

## 发布前复测

- `Benchmarks/check-package.sh` 在临时工程中测试真实打包脚本。用本地编译的小型二进制替代应用，不启动它。仅在测试目录中模拟移动失败，对比失败前后的应用、签名与 ZIP，另测首次构建、正常升级、错误标识和异常输出路径。
- `Benchmarks/build.sh --transient` 构建模拟双卷预览，使用原生瞬态弹层和模拟登录服务。通过访达启动后，等同目录的 transient CSV 写出 ready,true，再在 45 秒内单击访达窗口。面板应收起、自动重开、再次收起，进程自行退出。检查七项均为 true 及完成标记。测试程序通过 performClick 调用菜单栏按钮，外部点按需另行观察，记录本身只能证明弹层已关闭。不要同时操作其他测试包。
- 同名的 `.focus.csv` 用于排查超时。记录启动、就绪、等待期间及检查收起时观察到的状态变化，包括相对时间、应用是否活跃、面板是否为键盘焦点窗口、访达是否处于前台及面板是否展开。等待时每 200 毫秒检查一次，可能错过短暂切换。未记录鼠标事件。访达在前台的标志可以和面板持有键盘焦点同时出现，不能单凭它判断用户点过桌面。人工验证另记。
- 资源测试依次运行 `--idle` 和 `--residency`，再单独运行 `--interaction`。用 Inspect 分别核对两份资源 CSV。保持桌面可用，避免整机睡眠。短测和窗口回归不会代替真实登录或长期运行验收。
- 从 0.9.8 复测起，`--idle` 使用内存中的默认偏好，临时菜单栏图标不接受手动开合，避免测试阶段被打断。Inspect 核对完整表头、历史点数和跨度是否相符，并从启动 64 秒起逐行检查跨度至少 56 秒。探针运行时还会按时间戳检查未过期采样点。末尾缺少 `# complete` 的记录不用于比较。
