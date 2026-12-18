"""Compile independent station, research and assembly tables into a single production DAG."""
from collections import Counter
from copy import deepcopy
import json
import re

if __package__:
    from .model import LOT, ROOT, load, require
else:
    from model import LOT, ROOT, load, require


def condition(recipe):
    # Do not overfill a station when it has only part of a batch left.
    remaining = recipe["cap"] - recipe["amount"]
    return "eq 0" if not remaining else f"lte {remaining}"


def _positive(n):
    return type(n) is int and 0 < n < 2**31


def compile_plan(lines, processing, assembly):
    """Prices are in single-lot equivalents. No workbench can depend on its own output."""
    require(all(type(t.get("schema")) is int and t["schema"] == 1 for t in (processing, assembly)),
            "Unknown production schema")
    parts = processing["parts"]
    sources = deepcopy(lines)
    stations = deepcopy(processing["stations"])
    keys = {line["key"] for line in stations}
    recipes, values, owner = {}, {LOT: 1}, {}
    for station in stations:
        station.update(products={}, row=0)
    for code, spec in parts.items():
        require(re.fullmatch("tsmhh_[a-z0-9_]+", code) and code != LOT and spec["line"] in keys,
                "Invalid or unassigned intermediate")
        require(len(spec["name"]) == 2 and all(n.strip() for n in spec["name"])
                and re.fullmatch("#[a-fA-F0-9]{6}", spec["color"]), "Invalid part label or tint")
        owner[code] = spec["line"]
    for line in sources:
        for code in line["products"]:
            require(code not in owner, "Duplicate product")
            owner[code] = line["key"]
    require(set(assembly["recipes"]) == set(owner) - set(parts), "Missing or unexpected final recipe")
    all_lines = {line["key"]: line for line in stations + sources}
    require(len(all_lines) == len(stations) + len(sources), "Duplicate station")
    for code, recipe in {**parts, **assembly["recipes"]}.items():
        kind = "part" if code in parts else "product"
        fields = {"inputs", "amount", "cap"}
        expected = fields | ({"line", "name", "color"} if kind == "part" else set())
        require(set(recipe) == expected, f"Unknown recipe fields for {code}")
        qty, cap, inputs = recipe["amount"], recipe["cap"], recipe["inputs"]
        require(_positive(qty) and _positive(cap) and cap >= qty, f"Invalid batch or cap for {code}")
        require(isinstance(inputs, dict) and inputs and all(_positive(x) for x in inputs.values())
                and set(inputs) <= set(parts) | {LOT}, f"Invalid input in {code}")
        station = all_lines[owner[code]]
        for item, amount in inputs.items():
            if item == LOT:
                continue
            provider = owner[item]
            require(provider != station["key"], "Station cannot feed itself")
            if provider not in station["needs"]:
                station["needs"].append(provider)
            require(parts[item]["cap"] >= amount + parts[item]["amount"] - 1,
                    f"Stock can stall: {item} for {code}")
        recipes[code] = dict(line=station["key"], kind=kind, inputs=inputs, amount=qty, cap=cap)
    used = {i for r in recipes.values() for i in r["inputs"]}
    require(set(parts) <= used, "Unused intermediate")

    # The physical graph adds compulsory research edges. Respect the source layout
    # as a minimum row and move cells down only when a dependency or another cell needs it.
    ordered, reached, occupied, ancestors = [], {}, set(), {}
    for tier in ("basic", "advanced"):
        pending = [s for s in all_lines.values() if s["tier"] == tier]
        while pending:
            station = next((s for s in pending if set(s["needs"]) <= reached.keys()), None)
            require(station, f"Unreachable or cyclic research in {tier}")
            pending.remove(station)
            key = station["key"]
            indirect = {node for dep in station["needs"] for node in ancestors[dep]}
            ancestors[key] = indirect | set(station["needs"])
            # Do not draw a second edge to a prerequisite already enforced by another branch.
            station["needs"] = [dep for dep in station["needs"] if dep not in indirect]
            row = station["row"]
            for dep in station["needs"]:
                if reached[dep]["tier"] == tier:
                    row = max(row, reached[dep]["row"] + 1)
            while (tier, row, station["category"]) in occupied:
                row += 1
            occupied.add((tier, row, station["category"]))
            station["row"] = row
            for code, recipe in recipes.items():
                if owner[code] != key:
                    continue
                total = sum(values[k] * n for k, n in recipe["inputs"].items())
                unit, fraction = divmod(total, recipe["amount"])
                require(not fraction and unit > 0, "Fractional lot cost")
                if code in parts:
                    station["products"][code] = unit
                require(unit == station["products"][code], f"Unbalanced assembly for {code}")
                recipe["lots"] = values[code] = unit
            require(station["products"], "Empty production station")
            ordered.append(station)
            reached[key] = station
    require(len(ordered) == len(all_lines), "Unknown research tier")
    ordered.sort(key=lambda s: (s["tier"] == "advanced", s["row"]))
    return dict(schema=1, lines=ordered, recipes=recipes)


def check_batches(plan, approved):
    """An assembly edit alone must never turn a durable good into a stockpile."""
    for code, spec in plan["recipes"].items():
        if spec["kind"] == "product" and approved.get(code, {}).get("batchable") is not True:
            require(spec["amount"] == spec["cap"] == 1, f"Batch approval required for {code}")


def production_index(root=ROOT):
    plan = compile_plan(load(root, "industry"), load(root, "processes"), load(root, "assemblies"))
    check_batches(plan, load(root, "approved")["products"])
    return plan


def index_bytes(root=ROOT):
    plan = production_index(root)
    def compact(row):
        return json.dumps(row, ensure_ascii=False, separators=(",", ":"))
    lines = ",\n".join("    " + compact(line) for line in plan["lines"])
    recipes = ",\n".join(f'    "{key}": ' + compact(spec) for key, spec in plan["recipes"].items())
    return ('{\n  "schema": 1,\n  "lines": [\n' + lines + '\n  ],\n  "recipes": {\n' + recipes + '\n  }\n}\n').encode("utf-8")


def plan_batch(index, code, quantity=1):
    """Expand shared inputs once per station in reverse topological order, rounding whole batches."""
    require(_positive(quantity) and code in index["recipes"], "Invalid planning target")
    demand, steps = Counter({code: quantity}), []
    for station in reversed(index["lines"]):
        for item in station["products"]:
            if not demand[item]:
                continue
            recipe = index["recipes"][item]
            batches = (demand[item] + recipe["amount"] - 1) // recipe["amount"]
            steps.append((item, batches, batches * recipe["amount"] - demand[item]))
            for ingredient, count in recipe["inputs"].items():
                demand[ingredient] += count * batches
    return demand[LOT], list(reversed(steps))
