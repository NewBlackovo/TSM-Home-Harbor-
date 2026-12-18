using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;

namespace TsmHarbor
{
    // HH-20/22. Only future service is booked. Physical stock stays at source
    // until both unloaded station ledgers can settle together on the game thread.
    public interface IPort
    {
        int Id { get; }
        string Name { get; }
        bool Loaded { get; }
        bool Staffed { get; }
        bool Guard { get; }
        bool Trained { get; }
        int Read(string cargo);
        void Change(string cargo, int delta);
    }

    public interface IWorld
    {
        int Step { get; }
        IPort Port(int id);
        bool Known(string tech);
        // Number of unlocked, explored legs. Exposure combines sea and border risk.
        (int legs, int exposure) Path(int from, int to);
    }

    public sealed class Order
    {
        public int Number { get; set; }
        public int From { get; set; }
        public int To { get; set; }
        public string Cargo { get; set; }
        public string Mode { get; set; }
        public int Target { get; set; }
        public int Due { get; set; }
        public int Start { get; set; }
        public int Deadline { get; set; }
        public int Ceiling { get; set; }
        public int Legs { get; set; }
        public int Delivered { get; set; }
        public int Spent { get; set; }
        public string Status { get; set; } = "booked";
    }

    public sealed class Ledger
    {
        public const string Supply = "supplylot";
        public const int Limit = 8;
        public static readonly string[] Modes = { "once", "rush", "bulk", "loop" };
        public static readonly Dictionary<string, (int cap, string tech)> Cargo = new()
        {
            ["supplylot"] = (16, "cargo"), ["blank"] = (12, "forming"),
            ["fabric"] = (10, "forming"), ["charge"] = (12, "forming"),
            ["circuit"] = (8, "electronics"), ["optic"] = (6, "electronics"),
            ["mechanism"] = (6, "armament"), ["laminate"] = (8, "armament"),
            ["shield"] = (6, "armament")
        };
        public int Version { get; set; } = 1;
        public int Next { get; set; } = 1;
        public int Step { get; set; } = -1;
        public List<Order> Open { get; set; } = new();
        public List<Order> Recent { get; set; } = new();

        public string Save() => JsonSerializer.Serialize(this);

        public static Ledger Load(string raw)
        {
            if (raw == null) return new Ledger();
            if (raw.Length > 16384 || raw.Length < 10)
                throw new FormatException("Unrecognized freight record");
            using var payload = JsonDocument.Parse(raw);
            foreach (string field in new[] { "Version", "Next", "Step", "Open", "Recent" })
                if (payload.RootElement.ValueKind != JsonValueKind.Object || !payload.RootElement.TryGetProperty(field, out _))
                    throw new FormatException("Incomplete freight record");
            var book = payload.RootElement.Deserialize<Ledger>();
            if (book == null || book.Version != 1 || book.Open == null || book.Recent == null ||
                book.Open.Count > Limit || book.Recent.Count > Limit || book.Next < 1 || book.Step < -1)
                throw new FormatException("Unsupported freight record");
            var ids = new HashSet<int>();
            foreach (var r in book.Open.Concat(book.Recent))
            {
                if (r == null || !ids.Add(r.Number) || r.Number < 1 || r.Number >= book.Next ||
                    !Valid(r) || r.Ceiling < 1 || r.Ceiling > 4000 || r.Legs < 1 || r.Legs > 10000 || r.Start < 0 || r.Due < r.Start ||
                    r.Deadline < r.Start || r.Spent < 0 || r.Delivered < 0 || string.IsNullOrEmpty(r.Status) || r.Status.Length > 24)
                    throw new FormatException("Invalid freight route");
            }
            return book;
        }

        static bool Valid(Order r) => r.From >= 0 && r.To >= 0 && r.From != r.To &&
            r.Cargo != null && Cargo.TryGetValue(r.Cargo, out var item) &&
            r.Target >= 1 && r.Target <= item.cap && Modes.Contains(r.Mode);

        static bool Eligible(IWorld world, Order r) =>
            world.Known("cargo") && world.Known(Cargo[r.Cargo].tech) &&
            (r.Mode != "rush" || world.Known("riot")) &&
            (r.Mode != "bulk" || world.Known("storage")) &&
            (r.Mode != "loop" || world.Known("electronics"));

        public static int Delay(string mode, int legs) => Math.Max(1, (legs + 1) / 2 +
            (mode == "rush" ? -1 : mode == "bulk" ? 1 : 0));
        public static int Batch(string mode) => mode == "bulk" ? 16 : mode == "rush" ? 4 : 8;

        public static int Fee(Order r, IPort port, int exposure)
        {
            int risk = Math.Max(0, exposure - (port.Guard ? 1 : 0));
            return 1 + Math.Max(0, (r.Legs - 1) / 3 - (port.Trained ? 1 : 0)) +
                risk + (r.Mode == "rush" ? 1 : 0);
        }

        public string Add(IWorld world, int expected, int from, int to, string cargo, int target, string mode)
        {
            if (expected != Next) return "stale";
            if (Open.Count >= Limit || Next == int.MaxValue) return "limit";
            var r = new Order { From = from, To = to, Cargo = cargo, Target = target, Mode = mode };
            if (!Valid(r)) return "invalid";
            if (!Eligible(world, r)) return "research";
            if (world.Port(from) == null || world.Port(to) == null) return "ownership";
            if (Open.Any(x => x.Cargo == cargo && (x.To == to || x.From == to || x.To == from)))
                return "conflict";
            var (distance, risk) = world.Path(from, to);
            if (distance < 1) return "blocked";
            r.Number = Next++;
            r.Start = world.Step;
            r.Legs = distance;
            r.Ceiling = Fee(r, world.Port(from), risk);
            r.Due = checked(r.Start + Delay(mode, distance));
            r.Deadline = checked(r.Due + 5);
            Open.Add(r);
            return "booked";
        }

        void Close(Order route, string result)
        {
            route.Status = result;
            Open.Remove(route);
            Recent.Insert(0, route);
            if (Recent.Count > Limit) Recent.RemoveAt(Limit);
        }

        public string Cancel(int id)
        {
            var route = Open.Find(r => r.Number == id);
            if (route == null) return "missing";
            Close(route, "cancelled");
            return route.Status;
        }

        // Preview the entire turn on a separate ledger. Keep a reverse journal until
        // the campaign accepts the new receipts, even when several routes share a port.
        public bool Advance(IWorld world) => AdvanceAndSave(world, null);
        public bool AdvanceAndSave(IWorld world, Action<Ledger> persist)
        {
            if (world.Step <= Step || Open.Count == 0) return false;
            var updated = Load(Save());
            var journal = new Stack<(IPort port, string key, int before)>();
            try
            {
                updated.Process(world, journal);
                persist?.Invoke(updated);
            }
            catch (Exception cause)
            {
                var failures = new List<Exception> { cause };
                while (journal.Count > 0)
                {
                    var m = journal.Pop();
                    try
                    {
                        int restore = m.before - m.port.Read(m.key);
                        if (restore != 0) m.port.Change(m.key, restore);
                        if (m.port.Read(m.key) != m.before) throw new InvalidOperationException("Stock rollback rejected");
                    }
                    catch (Exception rollback) { failures.Add(rollback); }
                }
                if (failures.Count > 1) throw new AggregateException(failures);
                throw;
            }
            Step = updated.Step;
            Open = updated.Open;
            Recent = updated.Recent;
            return true;
        }

        void Process(IWorld world, Stack<(IPort port, string key, int before)> journal)
        {
            Step = world.Step;
            // Oldest attempt first within priority, rotating continuous suppliers.
            foreach (var r in Open.OrderByDescending(x => x.Mode == "rush")
                                  .ThenBy(x => x.Due).ThenBy(x => x.Number).ToArray())
            {
                IPort a = world.Port(r.From), b = world.Port(r.To);
                if (a == null || b == null) { Close(r, "ownership"); continue; }
                if (r.Mode != "loop" && Step > r.Deadline) { Close(r, "expired"); continue; }
                if (!Eligible(world, r)) { r.Status = "research"; continue; }
                var path = world.Path(r.From, r.To);
                if (path.legs < 1) { r.Status = "blocked"; continue; }
                if (path.legs != r.Legs)
                {
                    r.Legs = path.legs;
                    r.Due = checked(Step + Delay(r.Mode, r.Legs));
                    r.Status = "rerouted";
                    continue;
                }
                if (Step < r.Due) continue;
                if (a.Loaded || b.Loaded) { r.Status = "docked"; continue; }
                if (!a.Staffed) { r.Status = "staff"; continue; }
                if (r.Mode == "rush" && !a.Guard) { r.Status = "guard"; continue; }
                int demand = r.Target - b.Read(r.Cargo);
                if (demand <= 0)
                {
                    if (r.Mode != "loop") Close(r, "stocked");
                    else r.Status = "stocked";
                    continue;
                }
                int units = Math.Min(Batch(r.Mode), demand);
                int cost = Fee(r, a, path.exposure);
                if (cost > r.Ceiling) { r.Status = "fee"; continue; }
                int reserve = a.Read(Supply) - cost - 2;
                if (reserve < (r.Cargo == Supply ? units : 0) ||
                    (r.Cargo != Supply && a.Read(r.Cargo) < units + 1))
                { r.Status = "short"; continue; }
                if (r.Delivered > int.MaxValue - units || r.Spent > int.MaxValue - cost)
                { Close(r, "limit"); continue; }
                Settle(a, b, r.Cargo, units, cost, journal);
                r.Delivered += units;
                r.Spent += cost;
                if (r.Mode != "loop" && demand == units) { Close(r, "delivered"); continue; }
                r.Status = "running";
                r.Due = checked(Step + Delay(r.Mode, r.Legs));
                r.Deadline = checked(r.Due + 5);
            }
        }

        // Only full units can be shipped. Capture preimages before touching either side.
        static void Settle(IPort a, IPort b, string item, int units, int fee,
            Stack<(IPort port, string key, int before)> journal)
        {
            var moves = new List<(IPort port, string key, int before, int delta)>();
            if (item != Supply) moves.Add((a, item, a.Read(item), -units));
            moves.Add((a, Supply, a.Read(Supply), -fee - (item == Supply ? units : 0)));
            moves.Add((b, item, b.Read(item), units));
            foreach (var m in moves)
            {
                if (m.port.Read(m.key) != m.before) throw new InvalidOperationException("Stock changed");
                journal.Push((m.port, m.key, m.before));
                m.port.Change(m.key, m.delta);
                if (m.port.Read(m.key) != m.before + m.delta)
                    throw new InvalidOperationException("Ledger rejected settlement");
            }
        }
    }
}
