using System;
using System.Collections;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using Barotrauma;

namespace TsmHarbor
{
    // Isolate the DLC's optional assembly. Nothing here loads an external DLL.
    internal static class Dlc
    {
        const BindingFlags Flags = BindingFlags.Public | BindingFlags.NonPublic |
                                   BindingFlags.Instance | BindingFlags.Static;
        public static object Member(object owner, string name)
        {
            Type type = owner.GetType();
            var prop = type.GetProperty(name, Flags);
            if (prop != null) return prop.GetValue(owner);
            var field = type.GetField(name, Flags) ?? throw new MissingMemberException(type.FullName, name);
            return field.GetValue(owner);
        }
        public static MethodInfo Method(Type type, string name, params Type[] args) =>
            type.GetMethod(name, Flags, null, args, null) ?? throw new MissingMethodException(type.FullName, name);

        public static Assembly Find() => AppDomain.CurrentDomain.GetAssemblies().FirstOrDefault(a =>
            a.GetName().Name is "HomeAndHarborClient" or "HomeAndHarborServer");
    }

    // A replacement drops the worker association in DLC 1.29.5. Reject the
    // purchase before it charges money. Do not touch other packages or jobs.
    internal static class SwapGuard
    {
        public static bool Occupied(Item item)
        {
            if (item == null || item.Removed) return false;
            string key = item.Prefab.Identifier.Value;
            if (!key.StartsWith("tsmhh_", StringComparison.Ordinal) ||
                !(key.EndsWith("_insert", StringComparison.Ordinal) ||
                  key == "tsmhh_depot_electronics" || key == "tsmhh_depot_armament")) return false;
            foreach (var component in item.Components)
                if (component.GetType().Name == "WorkstationComponent")
                    return Convert.ToInt32(Dlc.Member(component, "AssignedNPCCount")) > 0;
            return false;
        }
        public static bool CanSwap(Item __instance, ref bool __result)
        {
            if (!Occupied(__instance)) return true;
            __result = false;
            return false;
        }
#if SERVER
        public static bool BeforePurchase(object __0) =>
            !Occupied(Entity.FindEntityByID((ushort)Dlc.Member(__0, "ItemId")) as Item);
#endif
    }

    internal sealed class Station : IPort
    {
        readonly object goods;
        readonly MethodInfo read, change;
        public int Id { get; }
        public string Name { get; }
        public bool Loaded { get; }
        public bool Staffed { get; }
        public bool Guard { get; }
        public bool Trained { get; }
        public int People { get; }
        public int OffShift { get; }
        public int Vacancies { get; }
        public int Risk { get; }
        public int Demand { get; }
        public string Region { get; }
        public Station(Location location, int id, object site)
        {
            Id = id;
            Name = location.DisplayName.Value;
            Region = location.Biome?.DisplayName.Value ?? "";
            Risk = (location.TurnsInRadiation > 0 ? 1 : 0) +
                (location.Connections.Any(e => !e.Locked && e.Difficulty >= 50f && e.Locations.All(x => x.Discovered)) ? 1 : 0);
            var manager = Dlc.Member(site, "ResourceManager");
            Loaded = Dlc.Method(manager.GetType(), "GetLoadedOutpost").Invoke(manager, null) != null;
            goods = Dlc.Method(manager.GetType(), "GetResource", typeof(Identifier))
                .Invoke(manager, new object[] { "workstation_goods".ToIdentifier() });
            read = Dlc.Method(goods.GetType(), "CountItems", typeof(Identifier));
            change = Dlc.Method(goods.GetType(), "Modify", typeof(Identifier), typeof(float));
            var roster = Dlc.Member(site, "DwellerManager");
            var absent = new HashSet<int>();
            foreach (var staff in (IEnumerable)Dlc.Member(roster, "DwellerInfos"))
            {
                People++;
                if (!(bool)Dlc.Member(staff, "IsUnavailableForWork")) continue;
                OffShift++;
                absent.Add((int)Dlc.Member(staff, "AssignedWorkstationId"));
            }
            foreach (var work in (IEnumerable)Dlc.Member(site, "ResourceGenerators"))
            {
                string key = ((Identifier)Dlc.Member(work, "ItemPrefabIdentifier")).Value;
                if (string.IsNullOrEmpty(key) || !key.StartsWith("tsmhh_", StringComparison.Ordinal)) continue;
                if (!(bool)Dlc.Member(work, "IsActive") || absent.Contains((int)Dlc.Member(work, "UniqueId")))
                { Vacancies++; continue; }
                if (key == "tsmhh_packingbench" || key == "tsmhh_room_receiving" ||
                    key.StartsWith("tsmhh_cargo_") || key.StartsWith("tsmhh_storage_"))
                {
                    Staffed = true;
                    if ((float)Dlc.Member(work, "AssignedSkillLevel") >= 60f) Trained = true;
                }
                if (DutyKeys.Guards.Contains(key)) Guard = true;
                Demand++;
            }
            // Suggested reserve for two production turns and current local hazards.
            Demand = Math.Min(16, 2 + Demand * 2 + Math.Max(0, Risk * 2 - (Guard ? 2 : 0)));
        }
        public int Read(string cargo)
        {
            float count = (float)read.Invoke(goods, new object[] { ("tsmhh_" + cargo).ToIdentifier() });
            if (!float.IsFinite(count) || count < 0 || count > 1000000 || count != MathF.Truncate(count))
                throw new InvalidOperationException("Unexpected stock balance");
            return (int)count;
        }
        public void Change(string cargo, int delta)
        {
            if (Loaded) throw new InvalidOperationException("Live inventory");
            change.Invoke(goods, new object[] { ("tsmhh_" + cargo).ToIdentifier(), (float)delta });
        }
    }

    public sealed class CampaignFreight : IWorld
    {
        public const string StateKey = "tsmhh_freight_v1";
        readonly CampaignMode campaign;
        readonly Map map;
        readonly object research;
        readonly MethodInfo finished;
        readonly Dictionary<int, Station> ports = new();
        public int Step => map.WorldStepCount;
        public IPort Port(int id) => ports.TryGetValue(id, out var site) ? site : null;
        public bool Known(string tech) => (bool)finished.Invoke(research,
            new object[] { ("tsmhh_" + tech).ToIdentifier() });

        public CampaignFreight(CampaignMode mode)
        {
            campaign = mode;
            map = mode.Map;
            var dll = Dlc.Find() ?? throw new InvalidOperationException("Home & Harbor unavailable");
            var type = dll.GetType("HomeAndHarbor.PersistentOutpostData", true);
            var rm = dll.GetType("HomeAndHarbor.ResearchManager", true);
            object[] args = { mode, null };
            if (!(bool)Dlc.Method(rm, "TryGetResearchManagerForCampaign", typeof(CampaignMode), rm.MakeByRefType())
                .Invoke(null, args)) throw new InvalidOperationException("Research unavailable");
            research = args[1];
            finished = Dlc.Method(rm, "IsFinished", typeof(Identifier));
            var get = Dlc.Method(type, "GetPersistentOutpostData", typeof(Location));
            foreach (Location location in (IEnumerable)Dlc.Method(type, "GetOwnedLocations").Invoke(null, null))
            {
                int id = map.Locations.IndexOf(location);
                if (id < 0 || !location.Discovered) continue;
                var site = get.Invoke(null, new object[] { location });
                if (site == null || !(bool)Dlc.Member(site, "IsPlayerOwned") ||
                    Dlc.Member(site, "ResourceManager") == null) continue;
                ports[id] = new Station(location, id, site);
            }
        }

        // Search only the explored network. A closed passage never permits transit.
        public (int legs, int exposure) Path(int from, int to)
        {
            if (!ports.ContainsKey(from) || !ports.ContainsKey(to) || from == to) return (0, 0);
            var origin = map.Locations[from];
            var target = map.Locations[to];
            var visited = new HashSet<Location> { origin };
            var queue = new Queue<(Location node, int legs, bool danger)>();
            queue.Enqueue((origin, 0, false));
            while (queue.Count > 0)
            {
                var (here, legs, risk) = queue.Dequeue();
                foreach (var edge in here.Connections)
                {
                    if (edge.Locked) continue;
                    var next = edge.Locations[0] == here ? edge.Locations[1] : edge.Locations[0];
                    if (!next.Discovered || !visited.Add(next)) continue;
                    bool danger = risk || edge.Difficulty >= 50f || next.TurnsInRadiation > 0;
                    if (next == target)
                        return (legs + 1, (danger ? 1 : 0) + (origin.Biome != target.Biome ? 1 : 0));
                    queue.Enqueue((next, legs + 1, danger));
                }
            }
            return (0, 0);
        }

        public static Ledger Read(CampaignMode campaign)
        {
            var value = campaign.CampaignMetadata.GetValue(StateKey.ToIdentifier());
            if (value != null && !(value is string)) throw new FormatException("Unknown freight data");
            return Ledger.Load((string)value);
        }

        public static bool Tick(CampaignMode campaign)
        {
            var book = Read(campaign);
            if (book.Open.Count == 0 || campaign.Map.WorldStepCount <= book.Step) return false;
            var world = new CampaignFreight(campaign);
            return book.AdvanceAndSave(world, world.Save);
        }
        public void Save(Ledger book) =>
            campaign.CampaignMetadata.SetValue(StateKey.ToIdentifier(), book.Save());

        public List<PortView> Views() => ports.Values.OrderBy(p => p.Id).Select(p => new PortView
        {
            Id = p.Id, Name = p.Name, Loaded = p.Loaded, Staff = p.Staffed, Guard = p.Guard,
            Trained = p.Trained, People = p.People, Absent = p.OffShift, Vacancies = p.Vacancies,
            Region = p.Region, Risk = p.Risk, Demand = p.Demand,
            Goods = Ledger.Cargo.Keys.ToDictionary(k => k, p.Read)
        }).ToList();
    }

    public sealed class PortView
    {
        public int Id, People, Absent, Vacancies, Risk, Demand;
        public bool Staff, Trained, Guard, Loaded;
        public string Name, Region;
        public Dictionary<string, int> Goods;
    }
}
