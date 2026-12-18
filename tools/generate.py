"""Shared deterministic entry point for generation and build-time drift checks."""
import gzip
from xml.etree import ElementTree as ET

if __package__:
    from .depot import DEPOT_PATH, depot_bytes
    from .facilities import construction_table, read_modules
    from .room import ROOM_PATH
    from .production import index_bytes
    from .duties import render_duties
    from .dispatch import render_dispatch
    from .industry import ROOT, product_guide, render, require, summary
else:
    from depot import DEPOT_PATH, depot_bytes
    from facilities import construction_table, read_modules
    from room import ROOM_PATH
    from production import index_bytes
    from duties import render_duties
    from dispatch import render_dispatch
    from industry import ROOT, product_guide, render, require, summary


def generated_files(root=ROOT):
    files = {}
    for generate in (render, render_dispatch, render_duties):
        for path, data in generate(root).items():
            require(path not in files, f"Duplicate generated path: {path}")
            files[path] = data
    return files


def generate_all(root=ROOT):
    outputs = {"package/" + name: data for name, data in generated_files(root).items()}
    shell = ET.fromstring(gzip.decompress((root / "package" / ROOM_PATH).read_bytes()))
    prefabs = {n.get("identifier"): n for path in ("Items.xml", "Map/RoomItems.xml")
               for n in ET.fromstring(outputs["package/" + path])}
    generated = depot_bytes(shell, read_modules(root)["depot"], prefabs)
    # Preserve identical checked-in streams across platforms and zlib releases.
    previous = root / "package" / DEPOT_PATH
    if previous.is_file():
        original = previous.read_bytes()
        try:
            if gzip.decompress(original) == gzip.decompress(generated):
                generated = original
        except (OSError, EOFError):
            pass
    outputs["package/" + DEPOT_PATH] = generated
    outputs["data/production_index.json"] = index_bytes(root)
    outputs["docs/PRODUCTS.md"] = product_guide(root).encode("utf-8")
    # Validate every source before writing any output.
    for name, render_table in (("industry", summary), ("facilities", construction_table)):
        filename = f"docs/{name.upper()}.md"
        body = (root / filename).read_text(encoding="utf-8")
        marker = f"<!-- generated:{name} -->"
        require(body.count(marker) == 2, f"Expected two {name} table markers")
        start, _, end = body.split(marker)
        outputs[filename] = marker.join((start, "\n" + render_table(root).strip() + "\n", end)).encode("utf-8")
    for name, content in outputs.items():
        target = root / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(content)
    return sorted(outputs)


if __name__ == "__main__":
    print("\n".join(generate_all()))
