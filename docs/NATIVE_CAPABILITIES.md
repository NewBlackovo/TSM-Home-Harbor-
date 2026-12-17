# 原生能力与检查入口

本表来自本机安装的 XML 以及客户端、专服程序集。版本见[测试记录](TEST_REPORT.md)。路径以 DLC 的 Content 目录为起点。

| 功能 | 检查位置 | 观察与边界 |
|---|---|---|
| 科研来源 | Items/Workstations.xml 的 Override 下 outpostmanagerworkstation | ResourceGenerator 开放 basic 层，researchpoints 数量 1、间隔 1。只读本体工作台会漏掉 DLC 覆盖 |
| 研究终端 | Items/Extensions/ItemExtensions.xml 的 op_researchterminal | 开放 basic、advanced，配置数量 3、间隔 1。未测派工、在站与离站实际收益 |
| 科技路径 | Research/Technologies.xml 与 TechnologyTree.xml | 哨站必需品默认开启，电网 2 点，工程 4 点，三项均位于 basic |
| 目录与购买 | OutpostCatalog.xml、Items/Tools/catalogs.xml | OutpostBuilderUI.CreateUI 引用目录集合。新增目录使用原生按钮样式，仍需验证第三个按钮的布局与权限 |
| 转换 | Items/Workstations.xml、Economy/Resources.xml | goods_mining 接受 alloymaterial，钢与塑料均有该标签。workstation_goods 可记录工作站产物。大件箱体的实体生成待验证 |
| 原包输出 | TSM 的 items/containers/containers.xml | tsm_metalcrate 已存在且有常规商店定义，只引用 ID |

## 诊断科研点

本机客户端程序集显示 ResourceGenerator.Tick 检查激活状态，科研分支涉及站点所有权；ResearchPointResource.AddResearchPoints 将点数传入 ResearchManager，后者读取活动课题并推进进度。工作台激活逻辑涉及派工与所需物品。字段 interval 不直接换算为现实秒数。

按顺序记录自有站点、已选课题、研究层级、派工状态、世界步与存读档。原生对照也失败时先定位环境，只有附属包开启后才出现的差异再检查目录和组件。

## 0.2.0 增量验证

| 入口 | 已验证范围 | 未验证范围 |
|---|---|---|
| RegularPackage、ItemPrefab、ItemCatalog.CatalogCategory | 使用真实附属清单和物品定义在独立进程创建对象。五个条目的目标物品、建造费、材料数量、上限及课题匹配 | 整包加载、蓝图摆放及服务端权限 |
| TechnologyTreePrefab.Belongs、TechnologyUIPrefabLayout | 两端的树归属和客户端布局对象通过。四个新节点分居两行基础研究与一行进阶研究 | 图形渲染、缩放、页面标题和点击 |
| Research.AddProgress、Save | 逐项推进至差 1 点，内存 XML 恢复保留课题和进度 | 站点供点、完成回调、完整存档 |
| ItemResource、ConvertedItem | 原生消耗、库存条件、库存 XML 读回、取走后恢复条件 | 世界步、派工、进出站、实物和多人 |

MeetsRequirement 读取输入资源。ResolveItemPrefab 可能同时匹配标识和标签。原生方法测试还需要为变体加载父定义。上述三点分别决定了同账本设计、候选过滤和测试加载顺序。

客户端研究页签的创建逻辑把树标识传入 RichString。若界面显示 tsmhh_industry，记录实际截图，再决定展示改进。
