# 架构与数据归属

| 入口 | 职责 | 状态所有者 |
|---|---|---|
| [包清单](../package/filelist.xml) | 声明两个必需依赖，AND 条件内加载全部内容 | 游戏内容包系统 |
| [目录](../package/Catalog.xml) | 校验站点管理及工程科技，引用同名手持目录 | DLC 目录系统 |
| [物品](../package/Items.xml) | 目录蓝图、第二处科技检查、造价与工作台转换 | DLC 蓝图、工作站与站点资源系统 |
| [简中](../package/Texts/SimplifiedChinese.xml) · [英文](../package/Texts/English.xml) | 显示名称、说明和目录提示 | 游戏文本系统 |

装箱台以 tsmhh_packingbench 注册。输入从 goods_mining 获取，输出交给 workstation_goods，引用原 TSM 物品 ID。没有自定义计时器、存档字段、后台进程、网络消息或全局配方锁。原生科研、库存和权限均由游戏处理，其真实边界按[测试计划](TEST_PLAN.md)确认。

## 扩充流程

现阶段 XML 是可执行配置的唯一来源。新增配方时先完成来源审查，再添加输入、产量、限额和双语说明，同步测试与平衡页。多工位重复结构出现后再抽取数据表及生成器，生成物与手改源要明确区分。若要新增脚本或覆盖，先补充[决策记录](DECISIONS.md)并列出卸载与联机影响。
