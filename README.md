# T.S.M. Home & Harbor

[![构建与检查](https://github.com/NewBlackovo/TSM-Home-Harbor-/actions/workflows/verify.yml/badge.svg)](https://github.com/NewBlackovo/TSM-Home-Harbor-/actions/workflows/verify.yml)

**0.6.0 · 前哨站分期扩建开发版**　原军事制造间保持 2,450 马克。经常返航补货的船队可另建加工仓储舱，3,650 马克含基础加工台、两个加工安装位和 60 格分类储物。精密加工、复合装配可同时驻留，制造间留给成品。**先检查外门空间，换装前解除派工。**

六个方向、36 项研究、164 种 TSM 成品。枪械、防具和背包缺一补一，仅 20 种高消耗补给允许批量。保留独立工位与一次性换防队调拨。

[建站与换装指南](docs/FACILITIES.md) · [科研路线和建造成本](docs/INDUSTRY.md) · [按工位查成品](docs/PRODUCTS.md) · [制造间布局](docs/MANUFACTURING_ROOM.md) · [换防队调拨](docs/DISPATCH.md)

[长期路线](docs/ROADMAP.md) · [从 0.4 或 0.5 升级前必读](docs/SAVE_COMPATIBILITY.md) · [生产复验](docs/PRODUCTION_TESTS.md)

本体 1.15.40.0、Home & Harbor 1.29.5.0 与 TSM 1.1.341 通过双端生产测试。单人新战役已验证研究和装配。隔离专服已核对购买、工期、派工、实际落柜、压缩存档和委托结算。完整航程、对话界面和真实联机仍需实玩。不要与旧 beta.1 混装。运行 `python tools/guide.py` 可生成离线查询页。

**仅用于隔离的新战役。** 需要 Barotrauma、Home & Harbor、[T.S.M MISSIONS](https://steamcommunity.com/sharedfiles/filedetails/?id=2852411866) 及其依赖。仓库只提供附属包，暂用游戏内置贴图。

## 从这里开始

- 查看[当前进度](PROJECT_STATUS.md)、[交接清单](HANDOFF.md)和[版本变更](CHANGELOG.md)。
- [开发手册](docs/README.md)按设计、实现、验证、维护组织。贡献前请读[工作约定](AGENTS.md)。
- [云端构建](https://github.com/NewBlackovo/TSM-Home-Harbor-/actions/workflows/verify.yml)保留 14 天。下载成功任务的 TSMHomeHarbor-dev，解开附件后校验内部 ZIP。开发包不会自动发布。

## 本地构建

使用 Python 3.8 或更高版本的标准库，在仓库根目录运行。修改[建造配置](data/facilities.json)、[产线](data/industry.json)、[加工](data/processes.json)、[装配](data/assemblies.json)、[基础模板](data/base.xml)或[订单](data/orders.json)后运行 `python tools/generate.py`，同步生成 XML、双语和表格。

```sh
python -m unittest discover -s tests -v
python tools/build.py
```

将 dist 中的版本 ZIP 解压到**测试副本**的 LocalMods，确认目录为 `LocalMods/TSMHomeHarbor/filelist.xml`。启用游戏自动排序。测试组合从上到下依次为 LuaCsForBarotrauma → T.S.M MISSIONS → T.S.M. Home & Harbor → Home & Harbor Expansion。**附属包应排在 DLC 上方**，顺序反了会出现 `OutpostCatalog` 未注册。先按[测试计划](docs/TEST_PLAN.md)核对版本和加载日志，异常时停止并保留原存档。

[包清单](package/filelist.xml)是版本来源。[构建脚本](tools/build.py)只打包登记的 13 份 XML 和两份舱室 .sub。[工作流](.github/workflows/verify.yml)在推送、拉取请求和手动触发时执行，不需要私有库权限。
