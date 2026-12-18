"""Shared deterministic entry point for generation and build-time drift checks."""
if __package__:
    from .production import index_bytes
    from .dispatch import render_dispatch
    from .industry import ROOT, product_guide, render, require, summary
else:
    from production import index_bytes
    from dispatch import render_dispatch
    from industry import ROOT, product_guide, render, require, summary


def generated_files(root=ROOT):
    files = {}
    for generate in (render, render_dispatch):
        for path, data in generate(root).items():
            require(path not in files, f"Duplicate generated path: {path}")
            files[path] = data
    return files


def generate_all(root=ROOT):
    outputs = {"package/" + name: data for name, data in generated_files(root).items()}
    outputs["data/production_index.json"] = index_bytes(root)
    outputs["docs/PRODUCTS.md"] = product_guide(root).encode("utf-8")
    # Validate every source before writing any output.
    doc = root / "docs/INDUSTRY.md"
    body = doc.read_text(encoding="utf-8")
    marker = "<!-- generated:industry -->"
    require(body.count(marker) == 2, "Expected two industry table markers")
    start, _, end = body.split(marker)
    outputs["docs/INDUSTRY.md"] = marker.join((start, "\n" + summary(root).strip() + "\n", end)).encode("utf-8")
    for name, content in outputs.items():
        target = root / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(content)
    return sorted(outputs)


if __name__ == "__main__":
    print("\n".join(generate_all()))
