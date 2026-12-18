# 开发约定

接手时先检查分支、工作区与最近提交，再读[当前进度](PROJECT_STATUS.md)、[交接](HANDOFF.md)与[决策](docs/DECISIONS.md)。按[文档索引](docs/README.md)找到任务所属页面，复用已有编号。

1. 游戏、本体模组、DLC 与工坊目录只读。仓库公开，提交前逐项核对暂存文件。禁止上传私有原文、资源副本、凭据、机器路径、原始日志和玩家存档。
2. 新标识使用 tsmhh_ 前缀。沿用原生科研、物资和结算。保留 TSM 的商店、配方、原任务及获得限制。变更旧 ID、存档结构或公开接口前记录迁移路径。
3. 大型剧情、重要人物、阵营关系、关外、正式美术和发布交由项目所有者决定。测试仅用隔离新档。不得自动发布工坊。
4. 每项改动关联一个验收编号。先改实现与回归测试，再按索引同步维护文档。执行 README 的两条命令和 git diff --check。具备依赖时另做安装核对与双端解析。
5. 交接写明实际结果、复现步骤、未知风险、下一次的首个动作。分开记录静态分析、原生解析、单人战役与双客户端证据。

## 1.0 系列的修改入口

岗位与驻防维护 [duties.json](data/duties.json)，生成 XML 与 DutyKeys.cs。调度与账本见[运行手册](docs/OPERATIONS.md)。C# 改动执行 pwsh -NoProfile -File tools/test_operations.ps1，有依赖时按测试计划验证两端。图集规格使用 [art.py](tools/art.py) 核对。

先核对 [产线表](data/industry.json)、[审核清单](data/approved.json)、[加工](data/processes.json)、[装配](data/assemblies.json)和[技术决策](docs/DECISIONS.md)。修改基础目录、备料或料包时改 [base.xml](data/base.xml)。委托配置见[订单表](data/orders.json)。执行 `python tools/generate.py` 重新生成十一份 XML，表格同步进[军工指南](docs/INDUSTRY.md)。原包定义签名变化时先重审获取渠道，禁止批量放行。成品按单件补货，只有经单独审核的高消耗弹药可声明 batchable。生产索引由生成器维护。真实战役之外的库存方法测试只能计入隔离测试。

前哨站的建设方案先征求项目所有者意见。维护[建造表](data/facilities.json)与[两舱指南](docs/FACILITIES.md)，结构来源见[版本分析](docs/MANUFACTURING_ROOM.md)。原制造间作为结构输入，仓储舱由生成脚本派生。检查清单中两条 OutpostModule 注册和存档重入。仅提交经授权的适配版 .sub。常规构建无需任何源包，二进制舱室按原字节写入。
