using System;
using System.Collections.Generic;
using System.Linq;
using Barotrauma;
using Barotrauma.LuaCs;
using Microsoft.Xna.Framework;
using Microsoft.Xna.Framework.Input;

namespace TsmHarbor
{
    // Native modal and scrolling rows. The client only chooses parameters and requests a quote.
    internal static class HarborMenu
    {
        const string HookId = "tsmhh.freight.menu";
        static GUIMessageBox panel;
        static GUIListBox list;
        static DebugConsole.Command command;
        static Board view;
        static CampaignMode session;
        static double timeout;
        static string L(string cn, string en) =>
            GameSettings.CurrentConfig.Language.Value.Value.Contains("chinese", StringComparison.OrdinalIgnoreCase) ? cn : en;
        static string Item(string key) => TextManager.Get("entityname.tsmhh_" + key).Value;
        static string Tech(string key) => TextManager.Get("technologyname.tsmhh_" + key).Value;
        static string Status(string code) => code switch
        {
            "ready" => L("军需调度", "Freight desk"),
            "campaign" => L("请先进入战役", "Start a campaign first"),
            "denied" => L("需要管理战役权限", "Campaign management required"),
            "stale" => L("报价已变化，请重新选择", "Quote changed. Select again."),
            "limit" => L("最多同时安排 8 条航线", "Up to 8 open routes"),
            "research" => L("研究未完成", "Research required"),
            "ownership" => L("站点已失去控制", "Ownership lost"),
            "conflict" => L("已有同货目的站或反向运输", "Duplicate destination or reverse flow"),
            "blocked" => L("没有已探索且畅通的航道", "No open charted path"),
            "staff" => L("起点缺勤", "Source unstaffed"),
            "guard" => L("加急待驻防", "Waiting for security"),
            "docked" => L("等待离站", "Waiting for departure"),
            "stocked" => L("目标库存已满足", "Stock target reached"),
            "short" => L("等待原料或运费", "Waiting for cargo or freight fee"),
            "fee" => L("超出原报价，待降费或重订", "Over quote. Wait or rebook."),
            "rerouted" => L("航程已重算", "Rerouted"),
            "booked" => L("已排程", "Scheduled"),
            "running" => L("继续补给", "Restocking"),
            "delivered" => L("已交付", "Delivered"),
            "cancelled" => L("已撤销", "Cancelled"),
            "expired" => L("已过期", "Expired"),
            "missing" => L("航线已结束", "Already closed"),
            "timeout" => L("服务端未回应，请检查两端 LuaCs 与模组版本", "No reply. Check LuaCs and versions on both peers."),
            "once" => L("常规", "Standard"), "rush" => L("加急", "Express"),
            "bulk" => L("大宗", "Bulk"), "loop" => L("常备", "Standing"),
            _ => L("操作未完成，请刷新并查看日志", "Refresh and check the log")
        };

        public static void Install()
        {
            if (!DebugConsole.Commands.Any(c => c.Names.Contains("tsmhh".ToIdentifier())))
            {
                command = new DebugConsole.Command("tsmhh", "TSM Home & Harbor / Ctrl+Shift+H", _ => Refresh(), null, false)
                { OnClientExecute = _ => Refresh(), RelayToServer = false };
                DebugConsole.Commands.Add(command);
            }
            LuaCsSetup.Instance.Hook.Add("think", HookId, Update);
        }

        static object Update(object[] args)
        {
            if (session != GameMain.GameSession?.Campaign && (session != null || panel != null)) Close();
            if (timeout > 0 && Timing.TotalTime >= timeout)
            {
                HarborPlugin.Forget();
                Show(new Board { Status = "timeout" });
            }
            if (panel != null && (PlayerInput.KeyHit(Keys.Escape) || !GUIMessageBox.MessageBoxes.Contains(panel))) Close();
            if (GameMain.GameSession?.Campaign != null && PlayerInput.IsCtrlDown() && PlayerInput.IsShiftDown() &&
                PlayerInput.KeyHit(Keys.H))
            {
                if (panel == null) Refresh(); else Close();
            }
            return null;
        }
        public static void Uninstall()
        {
            Close();
            if (command != null) DebugConsole.Commands.Remove(command);
            command = null;
            LuaCsSetup.Instance?.Hook.Remove("think", HookId);
        }
        static void Refresh() => HarborPlugin.Submit(new Request());
        public static void Wait()
        {
            Open(L("军需调度", "Freight desk"), L("正在读取战役账本…", "Reading campaign ledger…"));
            timeout = Timing.TotalTime + 6;
        }
        static void Close()
        {
            panel?.Close();
            panel = null;
            list = null;
            session = null;
            view = null;
            timeout = 0;
            HarborPlugin.Forget();
        }
        static void Open(string title, string text)
        {
            panel?.Close();
            session = GameMain.GameSession?.Campaign;
            timeout = 0;
            panel = new GUIMessageBox(title, text, new LocalizedString[] { L("关闭", "Close") },
                relativeSize: new Vector2(.57f, .76f), minSize: new Point(600, 460));
            panel.Buttons[0].OnClicked = (_, _) => { Close(); return true; };
            list = new GUIListBox(new RectTransform(new Vector2(1f, .72f), panel.Content.RectTransform));
        }
        static void Row(string text, Action click = null)
        {
            var rect = new RectTransform(new Vector2(1f, .115f), list.Content.RectTransform, minSize: new Point(0, 38));
            if (click == null) new GUITextBlock(rect, text, textAlignment: Alignment.Center, wrap: true);
            else new GUIButton(rect, text) { OnClicked = (_, _) => { click(); return true; } };
        }
        static string Name(int id) => view.Ports.Find(p => p.Id == id)?.Name ?? "#" + id;
        static string Route(Order r) => $"#{r.Number}  {Name(r.From)} → {Name(r.To)}    {Item(r.Cargo)} ×{r.Target}    {Status(r.Mode)}";

        public static void Show(Board data)
        {
            view = data;
            if (data.Quote != null)
            {
                var q = data.Quote;
                Open(L("确认航线", "Review route"), Route(q));
                Row(L($"途经 {q.Legs} 段航道，最早第 {q.Due} 步到达", $"{q.Legs} legs, earliest arrival at step {q.Due}"));
                Row(L($"每批至多 {Ledger.Batch(q.Mode)} 件，运费上限 {q.Ceiling} 份料包",
                    $"Up to {Ledger.Batch(q.Mode)} units per batch. Fee cap {q.Ceiling} supply lots."));
                Row(L("到期补至目标库存，起点保留 2 份料包和 1 件零件", "Top up on arrival. Keep 2 lots and 1 part at source."));
                Row(q.Mode == "loop" ? L("持续补货，直至撤销", "Repeated deliveries until cancelled")
                    : L("超过到期步 5 步仍未完成则停止", "Expires 5 steps after scheduled arrival"));
                Row(L("确认排程", "Schedule"), () => HarborPlugin.Submit(new Request {
                    Op = Request.Action.Confirm, Next = q.Number, From = q.From, To = q.To,
                    Cargo = q.Cargo, Target = q.Target, Mode = q.Mode, Price = q.Ceiling, Arrival = q.Due }));
                Row(L("返回", "Back"), Refresh);
                return;
            }
            if (data.Book == null) { Open("TSM Home & Harbor", Status(data.Status)); return; }
            Open(Status(data.Status), L($"世界步 {data.Step}    在办 {data.Book.Open.Count}/8    {data.Ports.Count} 座自有站",
                $"World step {data.Step}    Open {data.Book.Open.Count}/8    {data.Ports.Count} owned stations"));
            Row(L("刷新库存", "Refresh stock"), Refresh);
            if (!data.Manage) Row(Status("denied"));
            else if (!data.Research.Contains("cargo")) Row(Status("research") + " · " + Tech("cargo"));
            else if (data.Ports.Count < 2) Row(L("需要两座自有站", "Two owned stations required"));
            else Row(L("新航线", "New route"), () => PickPort(null));
            foreach (var p in data.Ports)
                Row($"{p.Name}    {Item(Ledger.Supply)} ×{p.Goods[Ledger.Supply]}    " +
                    (p.Staff ? L("后勤在岗", "Staffed") : L("缺后勤", "No staff")) +
                    (p.Guard ? L(" · 驻防", " · Guard") : ""), () => Details(p));
            if (data.Book.Open.Count > 0) Row(L("在办航线", "Scheduled routes"));
            foreach (var r in data.Book.Open)
                Row(Route(r) + " · " + Status(r.Status), () => Review(r));
            if (data.Book.Recent.Count > 0) Row(L("最近回执", "Recent receipts"));
            foreach (var r in data.Book.Recent) Row(Route(r) + " · " + Status(r.Status), () => Review(r));
        }

        static void Review(Order r)
        {
            Open(Route(r), Status(r.Status));
            Row(L($"已交 {r.Delivered} 件，累计运费 {r.Spent} 份料包", $"Delivered {r.Delivered}, fees {r.Spent} lots"));
            if (view.Book.Open.Contains(r))
            {
                Row(L($"下次到期第 {r.Due} 步，运费上限 {r.Ceiling}", $"Due at {r.Due}, fee cap {r.Ceiling}"));
                if (view.Manage) Row(L("撤销后续运输", "Cancel future deliveries"),
                    () => HarborPlugin.Submit(new Request { Op = Request.Action.Cancel, Number = r.Number }));
            }
            Row(L("返回", "Back"), Refresh);
        }

        static void Details(PortView p)
        {
            Open(p.Name, L($"居民 {p.People}    暂离 {p.Absent}    军工空岗 {p.Vacancies}",
                $"Residents {p.People}    Unavailable {p.Absent}    Vacant posts {p.Vacancies}"));
            Row(L($"{p.Region}    海域风险 {p.Risk}/2    建议储备 {p.Demand} 份料包",
                $"{p.Region}    Local risk {p.Risk}/2    Suggested reserve {p.Demand} lots"));
            if (p.Loaded) Row(L("站内实物以离站结算为准", "Stock reconciles on departure"));
            if (!p.Staff) Row(L("请给备料、携行或收纳工位派工", "Staff a packing, cargo or storage station"));
            if (p.Trained) Row(L("熟练后勤享受长途运费减免", "Trained staff reduce long haul fees"));
            if (!p.Guard) Row(L("安保岗位到岗可开加急航线", "Staff security for express service"));
            else Row(L("安保在岗，可护送加急货物", "Security on duty. Express escort available."));
            foreach (var kv in p.Goods) Row($"{Item(kv.Key)}   {kv.Value} / {Ledger.Cargo[kv.Key].cap}");
            Row(L("返回", "Back"), Refresh);
        }

        static void PickPort(PortView source)
        {
            Open(L("新航线", "New route"), source == null ? L("选择起点", "Select origin") : L("选择终点", "Select destination"));
            foreach (var p in view.Ports.Where(p => p != source))
                Row(p.Name + (p.Staff ? "" : L(" · 缺后勤", " · No staff")), () =>
                {
                    if (source == null) PickPort(p); else PickGoods(source, p);
                });
            Row(L("返回", "Back"), Refresh);
        }
        static void PickGoods(PortView a, PortView b)
        {
            Open(a.Name + " → " + b.Name, L("选择货物，数字为起点与终点库存", "Choose cargo. Origin and destination stock shown."));
            foreach (var kv in Ledger.Cargo)
            {
                string k = kv.Key;
                if (!view.Research.Contains(kv.Value.tech)) { Row(Item(k) + " · " + Tech(kv.Value.tech)); continue; }
                Row($"{Item(k)}    {a.Goods[k]} → {b.Goods[k]}", () =>
                {
                    Open(Item(k), L("选择终点库存目标", "Destination stock target"));
                    if (k == Ledger.Supply && b.Demand > b.Goods[k])
                        Row(L($"按当地缺口补至 {b.Demand} 份", $"Top up to local reserve of {b.Demand}"),
                            () => PickMode(a, b, k, b.Demand));
                    for (int i = 1; i <= kv.Value.cap; ++i)
                    {
                        int n = i;
                        Row($"{Item(k)} ×{n}", () => PickMode(a, b, k, n));
                    }
                    Row(L("返回", "Back"), () => PickGoods(a, b));
                });
            }
            Row(L("返回", "Back"), () => PickPort(a));
        }
        static void PickMode(PortView a, PortView b, string key, int n)
        {
            Open($"{Item(key)} ×{n}", L("选择运输方式", "Select service"));
            foreach (string mode in Ledger.Modes)
            {
                string tech = mode switch { "rush" => "riot", "bulk" => "storage", "loop" => "electronics", _ => "cargo" };
                if (!view.Research.Contains(tech)) { Row(Status(mode) + " · " + Tech(tech)); continue; }
                Row($"{Status(mode)}    {Ledger.Batch(mode)} " + L("件/批", "per batch"), () =>
                    HarborPlugin.Submit(new Request { Op = Request.Action.Quote, Next = view.Book.Next,
                        From = a.Id, To = b.Id, Cargo = key, Target = n, Mode = mode }));
            }
            Row(L("返回", "Back"), () => PickGoods(a, b));
        }
    }
}
