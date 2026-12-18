# 架构与数据归属

## 当前结构

33 条成品线与 3 条加工线共用一套科研图。加工台的必要前置由工艺和产线共同决定。六列使用同一套原生层级。单一根节点可达全部工位。一个课题生成一对独立工位和舱内安装件。目录按安保、设备维护、储存、医疗分组。生成器还维护[成品清单](PRODUCTS.md)。[查询器](../tools/guide.py)默认只显示 ID，可在本地读取中文名。构建与 CI 不需要原包。

## 内容流水线

| 来源 | 负责内容 |
|---|---|
| [包清单](../package/filelist.xml) · [目录](../package/Catalog.xml) | 两项必需依赖，AND 条件加载。原生工程与站点管理控制目录入口 |
| [基础模板](../data/base.xml) | 手持目录、备料台、军需料包、原箱体转换 |
| [产线表](../data/industry.json) | 成品方向、显式前置、成本、初始布局、工位和单件等价料包 |
| [审核清单](../data/approved.json) | 允许的原包 ID、类别、准入来源、批量授权与 XML 结构签名 |
| [加工](../data/processes.json) · [装配](../data/assemblies.json) | 加工台、中间件、每批直接投入、产量与库存目标 |
| [生产编译器](../tools/production.py) · [生产索引](../data/production_index.json) | 从上游供应关系推导研究依赖，消除重复前置，检查环、可达性、库存和成本。索引供原生测试核对 |
| [升级审计](../tools/check_upgrade.py) · [退役清单](../data/retired.json) | 旧包、已存开关与版本差异，见[存档兼容](SAVE_COMPATIBILITY.md) |
| [生成器](../tools/industry.py) | 输出 [物品](../package/Items.xml)、[科技](../package/Technologies.xml)、[布局](../package/TechnologyTree.xml)、[简中](../package/Texts/SimplifiedChinese.xml)和[英语](../package/Texts/English.xml) |
| [舱内设备生成器](../tools/room.py) | 从独立工位复制转换定义，生成[室内设备](../package/Map/RoomItems.xml)、[换装映射](../package/Map/SwappableInfos.xml)和[扩建项](../package/Map/Modules.xml) |
| [适配舱室](../package/Map/TSMHH_ManufacturingRoom.sub) | 原制造间是固定输入，入口、结构、供电及设备由[舱室检查](../tools/check_room.py)复验 |
| [建造表](../data/facilities.json) · [校验](../tools/facilities.py) | 单一来源维护价格、建材、工期、限购、科技与舱室路径，供原生 XML 与离线查询读取 |
| [仓储舱生成](../tools/depot.py) · [成品舱室](../package/Map/TSMHH_ProcessingDepot.sub) | 复用制造间的舱壳和公共设施，移除手动设备及其供电分支，装配固定台、双加工位与三柜 |
| [订单](../data/orders.json) · [事件生成器](../tools/dispatch.py) | 一套原生事件动作和两种语言的提示，库存核对与扣物共用数量和标识 |
| [生成入口](../tools/generate.py) | 汇总各模块的输出，拒绝文件名冲突，同时更新工位表与成品指南 |
| [构建脚本](../tools/build.py) | 复算并逐字节核对生成结果，检查依赖、引用、文档和成本表，写入十四份 XML、两份原字节 .sub 与五份 C# 源码 |

变更顺序为先审查物品、更新源表，再运行 `python tools/generate.py`，检查[军工指南](INDUSTRY.md)中生成标记之间的表格。按[测试计划](TEST_PLAN.md)复验。生成器不会从私有仓库下载源码，云端 CI 使用已审核的有限引用。

## 生产约束

外部 ID 先在审核表按获取渠道核对。只有 `batchable` 明确为真才允许成品批量补货或保留多件。装配表改变配比时，每批所有输入的料包等价之和须等于单价乘产量。中间件可以供多条线使用，禁止工位自供、死循环和无用途的部件。

对下游单次需 n 件、上游每批产 b 件的零件，上限至少为 n + b − 1，保证只剩 n − 1 件时能再开一批。生成器按研究层级和依赖排位，合并同一上游的需求后按整批向上取整，手册会显示余件。实际游戏按原生资源账逐批结算。

## 运行时

原生工程 → 军工目录 → 各购买项 RequiredResearch → 工作站。独立科技树沿用 basic 和 advanced 两层。每个研究节点列明可解锁的目录工位。附属包不注册 TechnologyRecipeUnlock。

备料台从 goods_mining 支取，军需料包和专业工位成品都写入 workstation_goods。专业工位的输入与输出为同一资源，因此 Requirement 能检查产物余量。默认停产。每个工位每次原生结算最多完成一项，多个启用项目之间未承诺轮转顺序。

运行时复用原生 XML 事件、战役元数据和物资账本，[跨站扩展](OPERATIONS.md)使用 LuaCs 的请求和响应通道。插件隔离 DLC 接口、纯账本、用户界面及授权处理。包内无预编译 DLL。原生系统负责研究、人员、世界步、存档和网络同步。已放置工位的使用权仍依赖游戏上下文，科技门槛明确作用于购买。

制造间由工程解锁，通用安装位使用 tsmhh_room_swap。加工仓储舱由通用备件加工解锁，两槽使用 tsmhh_depot_swap。两种专用件和通用件复用同一工作组件、材料与课题，各自只能退回本族空位。固定库存和加工位分离。

每间舱同时登记 PurchasableOutpostModule 和清单的 OutpostModule。前者负责建设，后者使再次加载时能从 SavedSubmarines 找回已建模块。登记文件名与舱内名称需一致，标识和局部设备编号纳入[版本审计](SAVE_COMPATIBILITY.md)。舱室保留专属 flags，测试普通站开局无附属设施，避免建站前免费生成。详见[建站指南](FACILITIES.md)。

## 扩展时的约定

- **生产**用产线键关联研究、目录、安装件、两种语言和查询页。新成品先审查获取限制及成本，再加入白名单与产线。物品能生产不代表可以安全用于调拨，容器交付需单独解决内部物资问题。
- **委托**分成订单参数与可执行流程。订单只声明键、物资、数量、奖励和双语背景。生成器负责地点、目标、交互、复查、结算、状态与转移。一个事件入口按顺序处理，每次访问最多发一单。详见[扩展规则](DISPATCH.md)。
- **存档**区分研究标识、配方哈希、安装位编号和订单状态键。未经迁移验证，不复用旧键或直接覆盖玩家档案。
- **验证**独立检查生成输出、清单注册、运行时依赖、站点交付和事件。构建和本地更新调用同一生成入口。单人和专服共用[战役检查](../tools/campaign_production.ps1)。专服再按存档、站点、委托的顺序执行，委托复用真实工位交付后留下的角色与柜子。
