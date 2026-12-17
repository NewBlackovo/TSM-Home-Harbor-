# T.S.M. Home & Harbor

[![构建与检查](https://github.com/NewBlackovo/TSM-Home-Harbor-/actions/workflows/verify.yml/badge.svg)](https://github.com/NewBlackovo/TSM-Home-Harbor-/actions/workflows/verify.yml)

让基地为下一次出航做准备。首个开发原型沿用原生「工程」研究，增加后勤建设目录和装箱台。居民可以把站内原料制成 TSM 空货运箱，供船员打包装船。实际战役结算与收货仍待验证。

**仅用于隔离的新战役。** 需要 Barotrauma、Home & Harbor、[T.S.M MISSIONS](https://steamcommunity.com/sharedfiles/filedetails/?id=2852411866) 及其依赖。仓库只提供附属包，暂用游戏内置贴图。

## 从这里开始

- 查看[当前进度](PROJECT_STATUS.md)、[交接清单](HANDOFF.md)和[版本变更](CHANGELOG.md)。
- [开发手册](docs/README.md)按设计、实现、验证、维护组织。贡献前请读[工作约定](AGENTS.md)。
- [云端构建](https://github.com/NewBlackovo/TSM-Home-Harbor-/actions/workflows/verify.yml)保留 14 天。下载成功任务的 TSMHomeHarbor-dev，解开附件后校验内部 ZIP。开发包不会自动发布。

## 本地构建

使用 Python 3.8 或更高版本的标准库，在仓库根目录运行。

```sh
python -m unittest discover -s tests -v
python tools/build.py
```

将 dist 中的版本 ZIP 解压到**测试副本**的 LocalMods，确认目录为 `LocalMods/TSMHomeHarbor/filelist.xml`。按游戏依赖提示启用完整依赖和附属包。先按[测试计划](docs/TEST_PLAN.md)核对版本和加载日志，异常时停止并保留原存档。

[包清单](package/filelist.xml)是版本来源。[构建脚本](tools/build.py)只打包登记的 XML。[工作流](.github/workflows/verify.yml)在推送、拉取请求和手动触发时执行，不需要私有库权限。
