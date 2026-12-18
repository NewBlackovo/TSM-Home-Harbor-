# 验证计划

## HH-20 至 HH-24 · 1.0.0

在仓库根目录用 PowerShell 7、.NET SDK 和隔离副本运行。$game 为游戏目录，$tsm、$luaMod 为参与内容加载的模组目录，$lua 为带 Windows 编译组件的 LuaCs 安装目录。

```powershell
pwsh -NoProfile -File tools/test_operations.ps1
pwsh -NoProfile -File tools/compile_operations.ps1 -Game $game -LuaCs $lua
pwsh -NoProfile -File tools/campaign_native.ps1 -Game $game -Tsm $tsm -LuaCs $luaMod -OperationsLuaCs $lua -Matrix
pwsh -NoProfile -File tools/campaign_native.ps1 -Game $game -Tsm $tsm -LuaCs $luaMod -OperationsLuaCs $lua -SinglePlayer
python tools/art.py
```

| 编号 | 实玩仍需记录 |
|---|---|
| HH-20 | 按[调度手册](OPERATIONS.md)比较四种路线，满仓、离站、失站、超期、撤销与存档重入均核对两站库存 |
| HH-21 | 指派、训练至 60、安保缺勤与补员、占岗尝试换装。记录技能、费用与钱包 |
| HH-22 | 比较跨区、危险海域、解锁新捷径、缺少科研时的报价和到货，跟踪两条长期战役 |
| HH-23 | 两名真人客户端分别使用访客和管理权限。报价后改航、同单重发、交付前后掉线，核对账本与回执 |
| HH-24 | 复验分辨率、两端 C# 日志、工位图标、压缩包校验及旧环境回退，所有者确认后发布 |

## 分开记录依赖证据

无完整 DLC 时，在下方两条原生命令末尾分别添加 `-BaseOnly`，检查本体和 TSM 物件。持有合法参考数据时，可在安装核对命令末尾追加 `--reference-content <DLC的Content目录>`，只核对 XML。两种结果均不得计入完整 DLC、战役和联机。

## 可重复的本地检查

先运行[首页](../README.md)的单元测试与构建命令。云端工作流也会解析 PowerShell 脚本语法，原生测试仍在本地运行。将以下 PowerShell 变量换成合法安装路径。第二个参数为 TSM 中含 filelist.xml 的目录。原生测试使用 Windows 与 PowerShell 7，客户端与专服分别起一个进程。

```powershell
$game = 'D:\Games\Barotrauma'
$tsm = Join-Path $game 'LocalMods/T.S.M MISSIONS-问君此去几时还'
python tools/check_install.py $game $tsm
python tools/check_balance.py $game $tsm
pwsh -NoProfile -File tools/native.ps1 -Game $game -Target Client -Tsm $tsm
pwsh -NoProfile -File tools/native.ps1 -Game $game -Target Server -Tsm $tsm
```

[安装核对](../tools/check_install.py)读取清单、科技、物资、原包产物和贴图边界。[原生解析](../tools/native.ps1)还会注册本地预制体，检查研究、目录与隔离资源账。新增项目还检查舱室引用、两侧接口、施工门槛、原生换装价格与回退空位。两者均不启动战役。源文件对照步骤见[制造间复验](MANUFACTURING_ROOM.md)。

## 完整 DLC 生产和战役脚本

完整插件需有清单、PluginInfo、对应平台程序集与 Content，单独的 Content 目录只能用于参考核对。以下命令要在上面两个路径检查无误后运行。LuaCs 参数也指向含 filelist.xml 的目录。

```powershell
$lua = Join-Path $game 'LocalMods/LuaCsForBarotrauma'
pwsh -NoProfile -File tools/world_step.ps1 -Game $game -Target Client -Tsm $tsm
pwsh -NoProfile -File tools/world_step.ps1 -Game $game -Target Server -Tsm $tsm
pwsh -NoProfile -File tools/campaign_native.ps1 -Game $game -Tsm $tsm -LuaCs $lua -SinglePlayer
pwsh -NoProfile -File tools/campaign_native.ps1 -Game $game -Tsm $tsm -LuaCs $lua -Matrix
```

- [生产循环](../tools/world_step.ps1)会先运行同一端的 native.ps1。对每种成品分别核对备料、开关、缺料、两种工位、库存暂停、读回和取走后再产。只执行单台生成器的 Tick。
- [战役脚本](../tools/campaign_native.ps1)需要临时目录有足够空间复制游戏内容、DLC、TSM 和 LuaCs。它跳过已有存档和设置，复制仓库 package，用[独立进程](../tools/campaign_case.ps1)执行各组合，退出后移除本次副本。默认只跑完整组合，`-Matrix` 另跑停用附属包、缺 DLC、缺 TSM 和两者都缺。缺依赖通过不启用相应包来模拟。
- `-SinglePlayer` 单独运行客户端原生单人战役，需 Windows、PowerShell 7.2 以上和支持 Direct3D 的显示适配器。单人和专服使用同一个[生产和科研检查](../tools/campaign_production.ps1)，设置首站归属、工位激活与初始原料。单人测试不进入游戏主循环。
- 专服按清单自动排序。全量时附属包须在 DLC 上方。脚本新建战役，设置首站归属和工位激活，逐项检查工程、课题、换装、两站库存与战役 XML 读回。无网络监听和用户操作。请继续按下方清单实测游戏界面、购买、居民、交货、完整航程与联机。

完整组合还会按顺序运行[压缩档、科研编解码和权限](PERSISTENCE.md)、[派工、购买、施工和实物](STATION.md)、[委托分支与重入](DISPATCH.md)。这些脚本依赖同一个战役进程的上下文。测试角色和权限在内存中构造，未覆盖真实联网。当前验证组合为 1.15.40.0 与 DLC 1.29.5.0。测试副本路径需有足够空间，使用匹配的官方文件和签名。

## 专服本体舱室复验

四种组合分别在独立进程中执行。单舱覆盖装卸、库存、XML 读回。双侧模式用制造间做邻舱，中心可选制造间或加工仓储舱，主动绕开建设数量限制，只检查物理连接。

```powershell
pwsh -NoProfile -File tools/room_native.ps1 -Game $game -Tsm $tsm
pwsh -NoProfile -File tools/room_native.ps1 -Game $game -Tsm $tsm -JoinNeighbors
pwsh -NoProfile -File tools/room_native.ps1 -Game $game -Tsm $tsm -Depot
pwsh -NoProfile -File tools/room_native.ps1 -Game $game -Tsm $tsm -Depot -JoinNeighbors
```

## HH-06 联机前核对

用[三份安装包比较工具](../tools/check_peers.py)核对专服和两名客户端。参数可以是各自解压出的 TSMHomeHarbor 目录，也可以是内部版本 ZIP。工具与当前检出的仓库逐文件比较，XML 归一换行，舱室保留原字节。另核对游戏、DLC、TSM、LuaCs 和加载顺序。文件相同不能证明权限与同步正常。

```powershell
python tools/check_peers.py $serverPackage $clientAPackage $clientBPackage
```

## 隔离新战役

| 编号 | 步骤 | 通过条件 |
|---|---|---|
| HH-01 | 保留未启用附属包的对照，检查缺依赖提示，再启用完整组合 | 无缺项时整包加载无新增错误；缺任一依赖不注册附属内容 |
| HH-02 | 取得站点，派驻管理人员，依次选电网和工程，按世界步记录点数。工程前后各检查一次目录并尝试建造 | 未解锁不能买，完成后有目录且能落地，费用扣一次，第三台不可买 |
| HH-03 | 只启用单份料包，先给 1 钢 1 塑料，后补至 2 钢。累计 2 份后单开空箱，分别试关机、空岗、缺料、满柜与取走 | 无效状态不消耗。每份扣 2 钢和 1 塑料，空箱扣 2 份，有同款暂停，取走后能补货 |
| HH-04 | 双机同开只留一批原料，比较留站、离站、重进、保存重载；另查第二站和艇上同类物资 | 总量不超一批，不串账、不负数、取走后不重生 |
| HH-05 | 同版本、同种子分别启用与停用附属包，检查原商店货运箱、已有制造、任务和奖励条件 | 原渠道无需新科技，原价格、资格和流程不因附属包改变 |
| HH-06 | 专服连接两个真实客户端，分别以有权及无权角色操作，争抢末批，重连后核对存档 | 拒绝越权，服务端只结算一次，两端库存和实体一致 |
| HH-07 | 先试未完成工程的目录，再试完成工程但未完成专业课题的购买项。被装后分别走两条支线，单缺一个前置和缺进阶研究设施时各试一次 | 36 项课题均正确显示。完成复合与精密装配且进阶层可用才可研究制式武器供应。逐个检查剩余课题前置。完成后购买，存读不回退 |
| HH-08 | 先关闭货运箱项目，生产料包并留站。被装工位选最低成本项目，观察生产与实物。再覆盖其余 163 种成品和 8 种中间件，保留同款库存跨世界步 | 144 种成品缺一补一。其余检查整批产量与上限，差一格容不下时暂停。实际取走后能补货，原渠道不受影响 |
| HH-09 | 两个不同工位只留够其中一批的料包。测试多选、关机、缺勤、柜满、取走、离站、重进、另一站及完整存读档 | 扣料总数与可用料包守恒，成品不重复。第二站和艇上不被扣料 |
| HH-10 | 工程前后尝试购买制造间，左右各拼一次，施工中和完工后读档，再试同站购买第二间 | 未研究时拦截。只扣一次费，工期两步。同站限一间。门可通行，气密、供电、供氧和排水正常，居民能双向到岗 |
| HH-11 | 分别在 36 项课题各自完成前后尝试换装。拆回空位，跨世界步、重进和读档。保留 35 号柜中的物资 | 门槛与同档目录一致。仅占一个槽，拆装费用可追溯，柜存不变。核对派工和旧项目是否残留 |
| HH-12 | 单测基础席供点。收货柜先做单份，再用 8 钢 4 塑料做四份，检查少 1 钢时不扣料。再让舱内与独立工位共用末批料包，满柜及手动设备同时工作时取货 | 研究席不直接开放进阶层。每批只扣一次，核对产物落点和库存。手动设备不会从固定柜直接取料 |
| HH-13 | 自有站点让两名玩家分别持有一份和两份。选中者拒绝、移走一份、中断、接受后离站和读档。单独复验两人同时持货、交付时断线 | 只选一个持货角色。成功扣 2 份、公账加 320，其余分支不扣不付。不会再次收到同一订单 |
| HH-14 | 用 0.4.0 测试包、压缩档及同名配套角色文件运行[升级审计](SAVE_COMPATIBILITY.md)，再测不匹配旧包和目标目录已存在 | 识别已开项目和退役项，备份可核对，拒绝覆盖旧文件 |
| HH-15 | 按[生产复验](PRODUCTION_TESTS.md)从钢塑起步，逐项测试独立和舱内工位，任一输入少一件，满额读回与取走 | 无缺料误扣，无跨站扣料，余件可追溯，工位与安装件同成本 |
| HH-16 | 同机双开、先产项目满额后再试。单工位预热后连续做 2,000 份，另测大站及多人负载 | 每步最多生产一批，满额时可转其他项目，分环境记录耗时 |
| HH-17 | 先检查开局无附属舱，按不同分类和门槛分别购买，测试工程、通用备件加工、在建存读、完工进站及再次载入 | 扣款和扣料各一次。两舱均在清单中独立登记，双门通行，新舱不占用其他舱室空间 |
| HH-18 | 加工甲乙分别试两种安装顺序与同型设备，检查锁定、收费、存回、跨族安装、解除派工和重载 | 只开放已研究的同族设备，另一槽和固定库存保持，已存同款不重复收费。显式核对居民岗位 |
| HH-19 | 173 个 ID 逐柜验证，填满三柜后拆换、存读、取回。两台生成器争用末批和同时补货 | 每件只允许进入一个分类柜，60 格物资可还原，无库存超限、串站或少扣。另查实际自动分配落点 |

证据记录版本、平台、种子、启用顺序、角色权限、站点、世界步、课题点数、库存前后值、实际落点和复现频率。公开记录先做脱敏。
