# 验证计划

## 可重复的本地检查

先运行[首页](../README.md)的单元测试与构建命令。将以下 PowerShell 变量换成合法安装路径。第二个参数为 TSM 中含 filelist.xml 的目录。原生测试使用 Windows 与 PowerShell 7，客户端与专服分别起一个进程。

```powershell
$game = 'D:\Games\Barotrauma'
$tsm = Join-Path $game 'LocalMods/T.S.M MISSIONS-问君此去几时还'
python tools/check_install.py $game $tsm
pwsh -NoProfile -File tools/native.ps1 -Game $game -Target Client
pwsh -NoProfile -File tools/native.ps1 -Game $game -Target Server
```

[安装核对](../tools/check_install.py)读取清单、科技、物资、原包产物和贴图边界。[原生解析](../tools/native.ps1)调用 FileConditional.Match 与 ConvertedItem.FromXml。两者均不启动战役。

## 隔离新战役

| 编号 | 步骤 | 通过条件 |
|---|---|---|
| HH-01 | 保留未启用附属包的对照，检查缺依赖提示，再启用完整组合 | 无缺项时整包加载无新增错误；缺任一依赖不注册附属内容 |
| HH-02 | 取得站点，派驻管理人员，依次选电网和工程，按世界步记录点数。工程前后各检查一次目录并尝试建造 | 未解锁不能买，完成后有目录且能落地，费用扣一次，第三台不可买 |
| HH-03 | 先只给钢 1、塑料 1，后补到钢 2。分别测试关机、空岗、缺料、开机派工和柜满 | 无效状态不消耗，有效批次只扣钢 2 和塑料 1，找到 1 个空箱，取走装船后账实相符 |
| HH-04 | 双机同开只留一批原料，比较留站、离站、重进、保存重载；另查第二站和艇上同类物资 | 总量不超一批，不串账、不负数、取走后不重生 |
| HH-05 | 同版本、同种子分别启用与停用附属包，检查原商店货运箱、已有制造、任务和奖励条件 | 原渠道无需新科技，原价格、资格和流程不因附属包改变 |
| HH-06 | 专服连接两个真实客户端，分别以有权及无权角色操作，争抢末批，重连后核对存档 | 拒绝越权，服务端只结算一次，两端库存和实体一致 |

证据记录版本、平台、种子、启用顺序、角色权限、站点、世界步、课题点数、库存前后值、实际落点和复现频率。公开记录先做脱敏。
