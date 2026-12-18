# 原生能力与检查入口

## 0.6.0 · 1.29.5.0

两间舱室都要加入 OutpostModule 文件登记，首次拼接成功后还要复查 PlacedModule 的再次载入。DLC 原生换装使用独立库存，费用与派工限制见[施工回归](STATION.md)。

## 0.5.0 · 1.29.5.0

新版插件初始化需要对应安装目录的签名公钥。按清单和平台匹配插件后再跑完整战役。已复验原生建造、角色指派、物资落柜、压缩存档、研究消息和 XML 事件，证据见[站点](STATION.md)、[存读与权限](PERSISTENCE.md)、[调拨](DISPATCH.md)。实测 lte 1 在库存 0、1、2 上依次为真、真、假。单批即满和空箱用 eq 0。可容纳多批的配方使用 lte，阈值取库存上限减去一批产量。详见[生产回归](PRODUCTION_TESTS.md)。

## 0.3.3 · 运行验证

- 整包启用先调 TryReOrderPackagesToMatchDependencies，再调 SetRegular。强行把附属包放在 DLC 下方可能导致加载目录时 OutpostCatalog 尚未注册。清单已声明 Above。
- 两端插件经 LoadFile 和 FinalizeLoad 初始化。ResearchManager 读回未完成的课题，补上最后一点，完成后再读回。ResourceGenerator.Tick 结算单个工位，可观察库存和配方开关。
- 在专服新战役里检查 HasAllPrerequisites、HasRequiredResearch 和 CanSwapSubmarineItem。脚本从工作台 XML 创建生成器并设置 IsActive。研究点由工作台产生。实际派工、换装操作和扣费另测。
- GameSession.Save 生成战役 XML，MultiPlayerCampaign.LoadNew 恢复地图、研究和两站账本。详见[本轮结果](TEST_REPORT.md)。

## 原生数据入口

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

## 0.3.0 · 房间与换装

- 用附属包的 ContentFile 和 ContentXElement 构造 PurchasableOutpostModulePrefab，走实际 modulefile 路径。预先加载 TextFile 以解析名称和说明。两端均能读取房间的 Bounds、HullBounds、Gaps、Workstations、SwappableItems 和 RequiredResearch。
- 安装件使用 OutpostSwappableInfoPrefab 读取科技关系，物品定义使用 SwappableItem 读取标价、锚点和卸载回退。目录与安装件使用同一产线表。双端解析没有执行站点管理中的实际购买、卸载和存档。
- 原生 Bounds 包括导线物件矩形。新增校验防止舱外坐标扩大外框。具体尺寸及仍需实测的电网问题见[制造间分析](MANUFACTURING_ROOM.md)。
