# T.S.M. Home & Harbor

[![构建与检查](https://github.com/NewBlackovo/TSM-Home-Harbor-/actions/workflows/verify.yml/badge.svg)](https://github.com/NewBlackovo/TSM-Home-Harbor-/actions/workflows/verify.yml)

**0.3.0 军事制造间开发版**　完成工程研究后，可扩建一间带基础研究席、备料收货柜和可换工位的军事制造间。被装、防具、配件和武器共 11 个 TSM 原包项目，四种专业工位按课题解锁。独立目录仍可使用。

[制造间布局、版本分析与操作步骤](docs/MANUFACTURING_ROOM.md) · [查看科研路线、建设成本与首次生产示例](docs/INDUSTRY.md)

客户端与专服程序集已识别房间、左右接口、固定席位和四种换装映射。新战役中的拼接、通行、派工、取货与联机同步仍待实测。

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

将 dist 中的版本 ZIP 解压到**测试副本**的 LocalMods，确认目录为 `LocalMods/TSMHomeHarbor/filelist.xml`。按游戏依赖提示启用完整依赖和附属包。先按[测试计划](docs/TEST_PLAN.md)核对版本和加载日志，异常时停止并保留原存档。

[包清单](package/filelist.xml)是版本来源。[构建脚本](tools/build.py)只打包登记的 XML 和适配后的制造间 .sub。[工作流](.github/workflows/verify.yml)在推送、拉取请求和手动触发时执行，不需要私有库权限。
