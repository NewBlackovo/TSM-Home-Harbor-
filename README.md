# T.S.M. Home & Harbor

[![构建与检查](https://github.com/NewBlackovo/TSM-Home-Harbor-/actions/workflows/verify.yml/badge.svg)](https://github.com/NewBlackovo/TSM-Home-Harbor-/actions/workflows/verify.yml)

**0.3.3 军工扩展开发版**　六个科研方向、33 项课题、178 种 TSM 成品。可建独立工位，也可扩建军事制造间，通过一个安装位按需换装。第一批补给从单兵装备保障和备料台开始。

[科研路线和建造成本](docs/INDUSTRY.md) · [按工位查成品](docs/PRODUCTS.md) · [制造间布局](docs/MANUFACTURING_ROOM.md)

Home & Harbor 客户端和专服均通过 178 项生产结算测试。专服隔离新战役已核对逐点解锁和两站库存读回。游戏内购买、实际交货和双客户端联机仍待实测。不要与旧 beta.1 混装。运行 `python tools/guide.py` 可生成离线查询页。

**仅用于隔离的新战役。** 需要 Barotrauma、Home & Harbor、[T.S.M MISSIONS](https://steamcommunity.com/sharedfiles/filedetails/?id=2852411866) 及其依赖。仓库只提供附属包，暂用游戏内置贴图。

## 从这里开始

- 查看[当前进度](PROJECT_STATUS.md)、[交接清单](HANDOFF.md)和[版本变更](CHANGELOG.md)。
- [开发手册](docs/README.md)按设计、实现、验证、维护组织。贡献前请读[工作约定](AGENTS.md)。
- [云端构建](https://github.com/NewBlackovo/TSM-Home-Harbor-/actions/workflows/verify.yml)保留 14 天。下载成功任务的 TSMHomeHarbor-dev，解开附件后校验内部 ZIP。开发包不会自动发布。

## 本地构建

使用 Python 3.8 或更高版本的标准库，在仓库根目录运行。若修改[产线表](data/industry.json)或[基础模板](data/base.xml)，先运行 `python tools/industry.py` 并把输出表格同步到[军工指南](docs/INDUSTRY.md)。

```sh
python -m unittest discover -s tests -v
python tools/build.py
```

将 dist 中的版本 ZIP 解压到**测试副本**的 LocalMods，确认目录为 `LocalMods/TSMHomeHarbor/filelist.xml`。启用游戏自动排序。测试组合从上到下依次为 LuaCsForBarotrauma → T.S.M MISSIONS → T.S.M. Home & Harbor → Home & Harbor Expansion。**附属包应排在 DLC 上方**，顺序反了会出现 `OutpostCatalog` 未注册。先按[测试计划](docs/TEST_PLAN.md)核对版本和加载日志，异常时停止并保留原存档。

[包清单](package/filelist.xml)是版本来源。[构建脚本](tools/build.py)只打包登记的 XML 和适配后的制造间 .sub。[工作流](.github/workflows/verify.yml)在推送、拉取请求和手动触发时执行，不需要私有库权限。
