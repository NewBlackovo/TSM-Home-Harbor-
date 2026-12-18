using System;
using System.Collections.Generic;
using System.Linq;

namespace TsmHarbor.Tests
{
    public static class Checks
    {
        sealed class Port : IPort
        {
            public int Id { get; set; }
            public string Name => Id.ToString();
            public bool Loaded { get; set; }
            public bool Staffed { get; set; } = true;
            public bool Guard { get; set; } = true;
            public bool Trained { get; set; }
            public string Reject;
            public Dictionary<string, int> Counts = new();
            public int Read(string cargo) => Counts.TryGetValue(cargo, out int n) ? n : 0;
            public void Change(string cargo, int delta)
            {
                if (cargo == Reject) return;
                Counts[cargo] = checked(Read(cargo) + delta);
                if (Read(cargo) < 0) throw new Exception("Negative balance");
            }
        }

        sealed class World : IWorld
        {
            public int Step { get; set; }
            public int Distance = 2, Risk = 1;
            public string Missing;
            public Port A = new Port { Id = 1 }, B = new Port { Id = 2 };
            public World() { foreach (string key in Ledger.Cargo.Keys) A.Change(key, 100); }
            public IPort Port(int id) => id == 1 ? A : id == 2 ? B : null;
            public bool Known(string tech) => tech != Missing;
            public (int legs, int exposure) Path(int from, int to) => (Distance, Risk);
        }

        static int cases;
        static void Check(bool ok, string message)
        {
            if (!ok) throw new Exception(message);
        }
        static void Reject(Action call)
        {
            try { call(); }
            catch (Exception) { return; }
            throw new Exception("Expected rejection");
        }
        static Ledger Start(World world, string mode = "once", string key = "blank", int target = 3)
        {
            var book = new Ledger();
            Check(book.Add(world, 1, 1, 2, key, target, mode) == "booked", "Book");
            world.Step = book.Open[0].Due;
            return Ledger.Load(book.Save());
        }
        static void Exercise(string key, string mode, string scenario)
        {
            var w = new World();
            int target = Ledger.Cargo[key].cap, batch = Ledger.Batch(mode);
            var l = Start(w, mode, key, target);
            var r = l.Open[0];
            int expectedFee = mode == "rush" ? 2 : 1;
            Check(r.Ceiling == expectedFee && r.Due == (mode == "bulk" ? 2 : 1), "Initial quote");
            switch (scenario)
            {
                case "short": w.A.Counts[Ledger.Supply] = 2 + expectedFee - 1; break;
                case "stocked": w.B.Change(key, target + 1); break;
                case "staff": w.A.Staffed = false; break;
                case "docked": w.B.Loaded = true; break;
                case "research": w.Missing = Ledger.Cargo[key].tech; break;
                case "blocked": w.Distance = 0; break;
            }
            int origin = w.A.Read(key), fees = w.A.Read(Ledger.Supply), dest = w.B.Read(key);
            Check(l.Advance(w) && !l.Advance(w), "Single tick");
            var copy = Ledger.Load(l.Save());
            Check(!copy.Advance(w), "Reload tick");
            var line = copy.Open.Concat(copy.Recent).Single();
            if (scenario == "ok")
            {
                int shipped = Math.Min(batch, target);
                Check(w.B.Read(key) == shipped && line.Delivered == shipped && line.Spent == expectedFee, "Receipt");
                Check(w.A.Read(key) == origin - shipped - (key == Ledger.Supply ? expectedFee : 0), "Source");
                Check(w.A.Read(Ledger.Supply) == fees - expectedFee - (key == Ledger.Supply ? shipped : 0), "Fee");
                for (int i = 0; i < 10; i++) { ++w.Step; copy.Advance(w); }
                Check(w.B.Read(key) == target && copy.Open.Count == (mode == "loop" ? 1 : 0), "Complete");
                Check(copy.Open.Concat(copy.Recent).Single().Spent == (target + batch - 1) / batch * expectedFee, "Total fee");
            }
            else
            {
                Check(line.Status == scenario, key + "/" + mode + "/" + scenario + " got " + line.Status);
                Check(w.A.Read(key) == origin && w.A.Read(Ledger.Supply) == fees && w.B.Read(key) == dest, "Unexpected movement");
                Check(line.Delivered == 0 && line.Spent == 0, "Unexpected receipt");
            }
            cases++;
        }
        static void Rollback(bool persist)
        {
            var w = new World();
            var book = Start(w);
            w.Step = 0;
            Check(book.Add(w, 2, 1, 2, "charge", 4, "once") == "booked", "Second order");
            string before = book.Save();
            if (!persist) w.B.Reject = "charge";
            w.Step = 1;
            Reject(() => book.AdvanceAndSave(w, saved => { if (persist) throw new Exception("Save failed"); }));
            Check(book.Save() == before && w.A.Read("blank") == 100 && w.A.Read("charge") == 100 &&
                w.A.Read(Ledger.Supply) == 100 && w.B.Read("blank") == 0 && w.B.Read("charge") == 0, "Whole turn rollback");
            w.B.Reject = null;
            string stored = "";
            Check(book.AdvanceAndSave(w, b => stored = b.Save()) && stored == book.Save() && book.Recent.Count == 2, "Retry");
            Check(w.B.Read("blank") == 3 && w.B.Read("charge") == 4 && w.A.Read(Ledger.Supply) == 98, "Retry inventory");
        }
        public static string Run()
        {
            cases = 0;
            foreach (string key in Ledger.Cargo.Keys)
                foreach (string mode in Ledger.Modes)
                    foreach (string scenario in new[] { "ok", "short", "stocked", "staff", "docked", "research", "blocked" })
                        Exercise(key, mode, scenario);
            Rollback(true);
            Rollback(false);
            var w = new World();
            var book = Start(w, "rush");
            Check(book.Add(w, 1, 1, 2, "blank", 1, "once") == "stale", "Stale");
            Check(book.Add(w, 2, 2, 1, "blank", 1, "once") == "conflict", "Cycle");
            Check(book.Add(w, 2, 1, 2, "blank", 1, "once") == "conflict", "Duplicate");
            Check(book.Add(w, 2, 1, 2, "blank", 13, "once") == "invalid", "Excess");
            Check(book.Add(w, 2, 1, 2, "foreign", 1, "once") == "invalid", "Foreign goods");
            w.A.Guard = false;
            Check(book.Advance(w) && book.Open[0].Status == "guard", "No escort");
            w.Step += 6;
            Check(book.Advance(w) && book.Recent[0].Status == "expired", "Expiry");
            w = new World { Distance = 20 };
            book = Start(w, "rush", Ledger.Supply, 16);
            for (int n = 0; n < 4; n++) { w.Step = book.Open.Single().Due; book.Advance(w); }
            Check(book.Recent[0].Delivered == 16 && w.B.Read(Ledger.Supply) == 16, "Long express batches");
            w = new World();
            book = Start(w);
            w.B = null;
            Check(book.Advance(w) && book.Recent.Single().Status == "ownership", "Ownership loss");
            w = new World();
            book = Start(w);
            w.Distance = 7;
            Check(book.Advance(w) && book.Open[0].Status == "rerouted", "Reroute");
            w.Step = book.Open[0].Due;
            Check(book.Advance(w) && book.Open[0].Status == "fee", "Price cap");
            Check(book.Cancel(1) == "cancelled" && book.Cancel(1) == "missing", "Cancel");
            w = new World { Distance = 7, Risk = 2 };
            w.A.Trained = true;
            book = Start(w);
            Check(book.Open.Single().Ceiling == 3, "Training and escort discount");
            w.A.Counts["blank"] = 3;
            Check(book.Advance(w) && book.Open.Single().Status == "short", "Spare part");
            foreach (string bad in new[] { "{}", "{\"Version\":1}", book.Save().Replace("\"Version\":1", "\"Version\":2"),
                new string('x', 17000), book.Save().Replace("\"Target\":3", "\"Target\":777") })
                Reject(() => Ledger.Load(bad));
            w = new World();
            book = new Ledger();
            foreach (var k in Ledger.Cargo.Keys)
            {
                string expected = book.Next > 8 ? "limit" : "booked";
                Check(book.Add(w, book.Next, 1, 2, k, 1, "once") == expected, "Route cap");
            }
            foreach (var r in book.Open.ToArray()) book.Cancel(r.Number);
            for (int n = 0; n < 20; n++) { book.Add(w, book.Next, 1, 2, "blank", 1, "once"); book.Cancel(book.Next - 1); }
            Check(book.Recent.Count == 8 && book.Recent[0].Number == 28 && book.Recent[7].Number == 21, "History");
            w = new World();
            w.A.Counts[Ledger.Supply] = 5002;
            book = Start(w, "loop", Ledger.Supply, 4);
            for (int n = 1; n <= 1000; n++)
            {
                w.Step = n;
                book = Ledger.Load(book.Save());
                Check(book.Advance(w) && !book.Advance(w) && w.B.Read(Ledger.Supply) == 4, "Continuous supply");
                w.B.Change(Ledger.Supply, -4);
            }
            Check(w.A.Read(Ledger.Supply) == 2 && book.Open.Single().Delivered == 4000 &&
                book.Open.Single().Spent == 1000 && book.Save().Length < 500, "Long run");
            return $"{cases} cargo, service and failure scenarios passed. Rollback, lifecycle and 1000-step resupply passed.";
        }
    }
}
