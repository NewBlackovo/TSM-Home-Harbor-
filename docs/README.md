# 长期研发手册

1.0 工程候选请先看[调度、岗位与驻防](OPERATIONS.md)、[素材表](ASSET_REQUIREMENTS.md)和[实测范围](TEST_REPORT.md)。

先看[项目状态](../PROJECT_STATUS.md)，接着按[当前交接](../HANDOFF.md)选择一项可复验的工作。所有变更保留在 Git 历史中，日常开发直接维护对应页面。

| 想解决的问题 | 维护位置 | 何时更新 |
|---|---|---|
| 为什么做、玩家如何使用 | [产品设计](PROJECT_DESIGN.md) · [路线图](ROADMAP.md) | 改动玩法目标、验收范围或阶段门槛 |
| 科研顺序、工位与第一批货 | [军工指南](INDUSTRY.md) · [成品成本](PRODUCTS.md) · [产线表](../data/industry.json) · [加工](../data/processes.json) · [装配](../data/assemblies.json) · [离线查询工具](../tools/guide.py) | 配方数量、研究门槛和建设投入变动时同步表格 |
| 委托、站点和联机证据 | [换防队调拨](DISPATCH.md) · [施工和交付](STATION.md) · [存档和权限](PERSISTENCE.md) | 增加订单或变更原生战役接口时 |
| 舱室布局、旧版差异与工位换装 | [两阶段建站](FACILITIES.md) · [建造表](../data/facilities.json) · [军事制造间](MANUFACTURING_ROOM.md) · [布局图](manufacturing-room.svg) | 接入或更换舱室、修改槽位、接线与科研条件 |
| 哪些设定和产物能进入游戏 | [世界观与准入](LORE_REFERENCE.md) · [平衡](BALANCE.md) | 新增物资、任务或修改成本 |
| 游戏提供哪些能力 | [原生能力](NATIVE_CAPABILITIES.md) · [架构](ARCHITECTURE.md) | 引入接口、游戏升级或依赖变更 |
| 为什么选这条实现路径 | [技术决策](DECISIONS.md) | 新增长期约束、替换方案或废弃接口 |
| 需要制作哪些美术 | [素材需求](ASSET_REQUIREMENTS.md) | 立项、收到源文件、接入及验收 |
| 怎样避免坏档、如何重测 | [存档兼容](SAVE_COMPATIBILITY.md) · [测试计划](TEST_PLAN.md) · [生产复验](PRODUCTION_TESTS.md) | 新增持久状态或风险 |
| 通过了什么、还缺什么 | [测试记录](TEST_REPORT.md) · [变更记录](../CHANGELOG.md) | 每次验证与候选构建 |

## 维护方法

- 需求沿用 HH 编号，从目标追到测试计划和证据。决策使用递增 ADR 编号，后续推翻时引用原编号并保留原因。素材使用 ART 编号，记录来源和接入状态。
- 同一份提交中更新实现、用例和受影响页面。测试记录按版本追加，项目状态与交接只保留当前可执行结论。版本变更时一起更新清单、状态、交接、变更记录和测试记录。
- 每次提交检查必需页面、相对文件链接、从首页的可达性以及四个记录页中的包版本。内容准确性由维护者对照证据复核。
