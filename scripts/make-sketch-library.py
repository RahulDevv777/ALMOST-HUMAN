#!/usr/bin/env python3
"""Builds Resources/sketch-library.json, the board's picture library, from the Tabler Icons package (MIT).

Usage: python3 -I scripts/make-sketch-library.py <path to the unpacked @tabler/icons package>
Only outline drawings of things are kept: no brand logos, letters, numbers, arrows or "-off" variants.
"""
import json, sys, os

src = sys.argv[1]
nodes = json.load(open(os.path.join(src, "tabler-nodes-outline.json")))
meta = json.load(open(os.path.join(src, "icons.json")))
skip_categories = {"Brand", "Letters", "Numbers", "Text", "Arrows", "Badges", "Version control", "Extensions", "Logic", "Zodiac", "Math"}
out = {}
for name, parts in sorted(nodes.items()):
    m = meta.get(name, {})
    if m.get("category", "") in skip_categories or name.endswith("-off") or name.startswith("brand-"):
        continue
    if any(name.startswith(p) for p in ("arrow", "chevron", "letter-", "number-", "square-letter", "circle-letter", "square-number", "circle-number")):
        continue
    paths = [a["d"] for kind, a in parts if kind == "path" and "d" in a]
    if not paths:
        continue
    tags = [t for t in m.get("tags", []) if isinstance(t, str)][:12]
    out[name] = {"d": paths, "t": tags}
dest = os.path.join(os.path.dirname(__file__), "..", "Resources", "sketch-library.json")
with open(dest, "w") as f:
    json.dump(out, f, separators=(",", ":"))
print(len(out), "drawings,", os.path.getsize(dest), "bytes")
