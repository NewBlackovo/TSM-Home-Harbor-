# 架构与数据归属

## 内容流水线

| 来源 | 负责内容 |
|---|---|
| [包清单](../package/filelist.xml) · [目录](../package/Catalog.xml) | 两项必需依赖，AND 条件加载。原生工程与站点管理控制目录入口 |
| [基础模板](../data/base.xml) | 手持目录、备料台、军需料包、原箱体转换 |
| [产线表](../data/industry.json) | 前置、成本、布局、工位和每个项目的军需料包用量 |
| [审核清单](../data/approved.json) | 允许的原包 ID、类别、准入来源与 XML 结构签名 |
| [生成器](../tools/industry.py) | 输出 [物品](../package/Items.xml)、[科技](../package/Technologies.xml)、[布局](../package/TechnologyTree.xml)、[简中](../package/Texts/SimplifiedChinese.xml)和[英语](../package/Texts/English.xml) |
| [构建脚本](../tools/build.py) | 复算并逐字节核对生成结果，检查依赖、引用、文档和成本表，只将七份 XML 写入 ZIP |

变更顺序为先审查物品、更新源表，再运行 `python tools/industry.py`。同步终端输出的表格到[军工指南](INDUSTRY.md)。按[测试计划](TEST_PLAN.md)复验。生成器不会从私有仓库下载源码，云端 CI 使用已审核的有限引用。

## 运行时

原生工程 → 军工目录 → 各购买项 RequiredResearch → 工作站。独立科技树沿用 basic 和 advanced 两层。每个研究节点列明可解锁的目录工位。附属包不注册 TechnologyRecipeUnlock。

备料台从 goods_mining 支取，军需料包和专业工位成品都写入 workstation_goods。专业工位的输入与输出为同一资源，因此 Requirement 能检查产物余量。默认停产。每个工位每次原生结算最多完成一项，多个启用项目之间未承诺轮转顺序。

没有新增脚本、独立账本、定时器或网络协议。原生系统负责研究、人员、世界步、存档和网络同步。已放置工位的使用权仍依赖游戏上下文，科技门槛明确作用于购买。
