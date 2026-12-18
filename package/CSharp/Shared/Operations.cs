using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using Barotrauma;
using Barotrauma.LuaCs;
using Barotrauma.Networking;
using HarmonyLib;

namespace TsmHarbor
{
    // Same request schema for local play and the server. Transfers never run on a multiplayer client.
    internal sealed class Request
    {
        public enum Action : byte { List, Quote, Confirm, Cancel }
        public Action Op;
        public int Next, From, To, Target, Price, Number, Arrival;
        public string Cargo = Ledger.Supply, Mode = "once";
    }

    internal sealed class Board
    {
        public string Status;
        public bool Manage;
        public int Step;
        public Ledger Book;
        public List<PortView> Ports;
        public Order Quote;
        public string[] Research;
        public string Encode() => JsonSerializer.Serialize(this, Options);
        public static readonly JsonSerializerOptions Options = new() { IncludeFields = true };
    }

    internal static class Routes
    {
        public static Board Handle(CampaignMode campaign, Request q, bool authorized)
        {
            if (campaign?.Map == null) return new Board { Status = "campaign" };
            if (!authorized && q.Op != Request.Action.List) return new Board { Status = "denied" };
            var world = new CampaignFreight(campaign);
            var book = CampaignFreight.Read(campaign);
            var board = new Board
            {
                Status = "ready", Manage = authorized, Step = world.Step, Book = book,
                Ports = world.Views(), Research = new[] { "cargo", "riot", "storage", "electronics", "forming", "armament" }
                    .Where(world.Known).ToArray()
            };
            switch (q.Op)
            {
                case Request.Action.List: break;
                case Request.Action.Cancel:
                    board.Status = book.Cancel(q.Number);
                    if (board.Status == "cancelled") world.Save(book);
                    break;
                case Request.Action.Quote:
                case Request.Action.Confirm:
                    var proposed = Ledger.Load(book.Save());
                    board.Status = proposed.Add(world, q.Next, q.From, q.To, q.Cargo, q.Target, q.Mode);
                    if (board.Status != "booked") break;
                    var route = proposed.Open.Last();
                    if (q.Op == Request.Action.Quote)
                    {
                        board.Quote = route;
                        board.Status = "quote";
                    }
                    else if (route.Ceiling != q.Price || route.Due != q.Arrival) board.Status = "stale";
                    else { world.Save(proposed); board.Book = proposed; }
                    break;
                default: board.Status = "invalid"; break;
            }
            return board;
        }
    }

    public sealed class HarborPlugin : IAssemblyPlugin
    {
        const string Query = "tsmhh_freight_request_1", Reply = "tsmhh_freight_reply_1";
        static bool active;
        static Harmony patches;
        static bool failed;
        public void PreInitPatching() { }
        public void Initialize() { }
        public void OnLoadCompleted()
        {
            if (active || Dlc.Find() == null ||
                !ItemPrefab.Prefabs.Any(p => p.Identifier == "tsmhh_packingbench")) return;
            try
            {
                var step = AccessTools.Method(typeof(Map), "ProgressWorld",
                    new[] { typeof(CampaignMode), typeof(Location), typeof(IReadOnlyCollection<Mission>) });
                if (step == null) throw new MissingMethodException("Map.ProgressWorld");
                patches = new Harmony("tsmhh.freight.world");
                patches.Patch(step, postfix: new HarmonyMethod(typeof(HarborPlugin), nameof(AfterStep)));
                patches.Patch(AccessTools.Method(typeof(Item), "CanBeSwappedTo",
                    new[] { typeof(ItemPrefab), typeof(Identifier?) }),
                    prefix: new HarmonyMethod(typeof(SwapGuard), nameof(SwapGuard.CanSwap)));
#if SERVER
                var builder = Dlc.Find().GetType("HomeAndHarbor.OutpostBuilder", true);
                patches.Patch(AccessTools.Method(builder, "SwapOutpostItem"),
                    prefix: new HarmonyMethod(typeof(SwapGuard), nameof(SwapGuard.BeforePurchase)));
#endif
                var net = LuaCsSetup.Instance.NetworkingService;
#if SERVER
                net.Receive(Query, Receive);
#else
                net.Receive(Reply, Receive);
                HarborMenu.Install();
#endif
                active = true;
                LuaCsLogger.Log("[TSMHH] Freight 1.0.0 ready");
            }
            catch (Exception ex) { Dispose(); Fail(ex); }
        }

        public void Dispose()
        {
            active = false;
            patches?.UnpatchSelf();
            patches = null;
#if CLIENT
            HarborMenu.Uninstall();
#else
            limits.Clear();
#endif
        }

        static void Fail(Exception error)
        {
            if (!failed) LuaCsLogger.LogError("[TSMHH] " + error.GetBaseException().Message);
            failed = true;
        }

        static void AfterStep(Map __instance, CampaignMode __0)
        {
#if CLIENT
            if (GameMain.IsMultiplayer) return;
#endif
            if (!active || __0 == null || __0.Map != __instance || GameMain.GameSession?.Campaign != __0) return;
            try { CampaignFreight.Tick(__0); }
            catch (Exception ex) { Fail(ex); }
        }

#if SERVER
        static readonly Dictionary<byte, (double start, int used)> limits = new();
        static void Receive(IReadMessage m, Client client)
        {
            if (!active || client?.Connection == null || client.Character == null || client.Character.IsDead) return;
            double now = Timing.TotalTime;
            var key = client.SessionId;
            if (!limits.TryGetValue(key, out var window) || now - window.start >= 1 || now < window.start)
                window = (now, 0);
            if (window.used >= 6) return;
            limits[key] = (window.start, window.used + 1);
            try
            {
                uint serial = m.ReadUInt32();
                var q = new Request { Op = (Request.Action)m.ReadByte(), Next = m.ReadInt32(),
                    From = m.ReadInt32(), To = m.ReadInt32(), Target = m.ReadByte(),
                    Price = m.ReadInt32(), Number = m.ReadInt32(), Arrival = m.ReadInt32() };
                byte cargo = m.ReadByte(), mode = m.ReadByte();
                if (cargo >= Ledger.Cargo.Count || mode >= Ledger.Modes.Length) return;
                q.Cargo = Ledger.Cargo.Keys.ElementAt(cargo);
                q.Mode = Ledger.Modes[mode];
                bool authorized = client.Connection == GameMain.Server?.OwnerConnection ||
                    client.HasPermission(ClientPermissions.ManageCampaign);
                var board = Routes.Handle(GameMain.GameSession?.Campaign, q, authorized);
                var net = LuaCsSetup.Instance.NetworkingService;
                var reply = net.Start(Reply);
                reply.WriteUInt32(serial);
                reply.WriteString(board.Encode());
                net.SendToClient(reply, client.Connection);
            }
            catch (Exception ex) { Fail(ex); }
        }
#else
        static uint serial;
        static CampaignMode pending;
        internal static void Submit(Request q)
        {
            try
            {
                var campaign = GameMain.GameSession?.Campaign;
                if (!GameMain.IsMultiplayer || campaign == null)
                {
                    HarborMenu.Show(Routes.Handle(campaign, q, true));
                    return;
                }
                pending = campaign;
                var net = LuaCsSetup.Instance.NetworkingService;
                var m = net.Start(Query);
                m.WriteUInt32(++serial);
                m.WriteByte((byte)q.Op);
                m.WriteInt32(q.Next);
                m.WriteInt32(q.From);
                m.WriteInt32(q.To);
                m.WriteByte((byte)q.Target);
                m.WriteInt32(q.Price);
                m.WriteInt32(q.Number);
                m.WriteInt32(q.Arrival);
                m.WriteByte((byte)Ledger.Cargo.Keys.ToList().IndexOf(q.Cargo));
                m.WriteByte((byte)Array.IndexOf(Ledger.Modes, q.Mode));
                net.SendToServer(m);
                HarborMenu.Wait();
            }
            catch (Exception ex) { Fail(ex); HarborMenu.Show(new Board { Status = "error" }); }
        }
        internal static void Forget() { pending = null; ++serial; }
        static void Receive(IReadMessage m)
        {
            if (!active || pending == null || pending != GameMain.GameSession?.Campaign || m.ReadUInt32() != serial) return;
            pending = null;
            try { HarborMenu.Show(JsonSerializer.Deserialize<Board>(m.ReadString(), Board.Options)); }
            catch (Exception ex) { Fail(ex); HarborMenu.Show(new Board { Status = "error" }); }
        }
#endif
    }
}
