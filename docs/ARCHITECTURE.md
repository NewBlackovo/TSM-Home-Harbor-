# 架构与数据归属

## 当前结构

产线表按拓扑顺序定义 33 项课题，前置必须位于更早的层或行。六列使用同一套原生层级。单一根节点可达全部工位。一个课题生成一对独立工位和舱内安装件。目录按安保、设备维护、储存、医疗分组。生成器还维护[成品清单](PRODUCTS.md)。[查询器](../tools/guide.py)默认只显示 ID，可在本地读取中文名。构建与 CI 不需要原包。

## 内容流水线

| 来源 | 负责内容 |
|---|---|
| [包清单](../package/filelist.xml) · [目录](../package/Catalog.xml) | 两项必需依赖，AND 条件加载。原生工程与站点管理控制目录入口 |
| [基础模板](../data/base.xml) | 手持目录、备料台、军需料包、原箱体转换 |
| [产线表](../data/industry.json) | 前置、成本、布局、工位和每个项目的军需料包用量 |
| [审核清单](../data/approved.json) | 允许的原包 ID、类别、准入来源与 XML 结构签名 |
| [生成器](../tools/industry.py) | 输出 [物品](../package/Items.xml)、[科技](../package/Technologies.xml)、[布局](../package/TechnologyTree.xml)、[简中](../package/Texts/SimplifiedChinese.xml)和[英语](../package/Texts/English.xml) |
| [舱内设备生成器](../tools/room.py) | 从独立工位复制转换定义，生成[室内设备](../package/Map/RoomItems.xml)、[换装映射](../package/Map/SwappableInfos.xml)和[扩建项](../package/Map/Modules.xml) |
| [适配舱室](../package/Map/TSMHH_ManufacturingRoom.sub) | 仅由扩建项按路径引用。入口、结构、供电连接及物品由[舱室检查](../tools/check_room.py)复验 |
| [构建脚本](../tools/build.py) | 复算并逐字节核对生成结果，检查依赖、引用、文档和成本表，只将十份 XML 与一份原字节 .sub 写入 ZIP |

变更顺序为先审查物品、更新源表，再运行 `python tools/industry.py`。同步终端输出的表格到[军工指南](INDUSTRY.md)。按[测试计划](TEST_PLAN.md)复验。生成器不会从私有仓库下载源码，云端 CI 使用已审核的有限引用。

## 运行时

原生工程 → 军工目录 → 各购买项 RequiredResearch → 工作站。独立科技树沿用 basic 和 advanced 两层。每个研究节点列明可解锁的目录工位。附属包不注册 TechnologyRecipeUnlock。

备料台从 goods_mining 支取，军需料包和专业工位成品都写入 workstation_goods。专业工位的输入与输出为同一资源，因此 Requirement 能检查产物余量。默认停产。每个工位每次原生结算最多完成一项，多个启用项目之间未承诺轮转顺序。

游戏运行时没有新增脚本、独立账本、定时器或网络协议。原生系统负责研究、人员、世界步、存档和网络同步。已放置工位的使用权仍依赖游戏上下文，科技门槛明确作用于购买。

工程同时解锁扩建项。每种专业工位的目录购买和舱内换装使用同一课题，空位与换装件共用 tsmhh_room_swap。固定收货柜和基础席不参与换装。舱室没有独立的随机生成注册。详见[版本对照](MANUFACTURING_ROOM.md)。
