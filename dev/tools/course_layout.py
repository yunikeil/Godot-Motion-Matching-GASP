"""Convert the exported GASP 5.9 DefaultLevel to metres, relative to PlayerStart."""
import json
import sys
from pathlib import Path


def bake(rows):
    start, = (r["p"] for r in rows if r["kind"] == "PlayerStart")

    def position(p):
        x, y, z = p
        # The capsule is above ground at spawn. Keep the floor at world Y = 0.
        return [round((y-start[1])/100, 5), round(z/100, 5), round((start[0]-x)/100, 5)]

    blocks, destinations, pads, levels = [], {}, [], {}
    for row in rows:
        kind, name = row["kind"], row["name"]
        if kind.startswith("LevelBlock") and name != "Floor":
            m = row["parts"][0]
            if m["mesh"] not in ("SM_Cube", "SM_Cylinder") or any(m["r"][1:]):
                raise ValueError(f"Unsupported obstacle geometry on {name}")
            x, y, z = m["s"]
            entry = [position(m["p"]), [y, z, x], m["r"][0], "Traversable" in kind, m["mesh"] == "SM_Cylinder"]
            if entry not in blocks:
                blocks.append(entry)
        elif kind == "Teleporter_Level_C":
            levels[row["Destination"]] = position(row["p"])
        elif kind == "Teleporter_Destination_C":
            if name in destinations:
                raise ValueError(f"Duplicate destination label {name}")
            destinations[name] = position(row["p"])
        elif kind == "Teleporter_Sender_C":
            if "destination_label" not in row:
                raise ValueError("Re-export the level with gasp_course.py to resolve destination actors")
            pads.append([position(row["p"]), row["destination_label"]])
    # Numeric labels are part of the course signage. The UObject instance
    # numbers embedded in Destination are unrelated to those labels.
    indices = {name: int(name.removeprefix("Teleporter_Destination") or 1) for name in destinations}
    for pad in pads:
        pad[1] = indices[pad[1]]
    if set(levels) != {"NPCLevel", "RagdollLevel"}:
        raise ValueError(f"Unexpected GASP level pads: {sorted(levels)}")
    if len(pads) != 15 or sum(b[3] for b in blocks) != 28 or set(indices.values()) != set(range(1,8)):
        raise ValueError("Incomplete GASP course, expected 15 pads, 28 traversable blocks and destinations 1 to 7")
    return {"blocks":blocks, "destinations":{indices[k]: v for k,v in destinations.items()}, "pads":pads, "levels":levels}


if __name__ == "__main__":
    layout = bake(json.loads(Path(sys.argv[1]).read_text(encoding="utf8")))
    out = Path("scenes/demos/course_layout.json")
    out.write_text(json.dumps(layout, separators=(",",":")).replace("]],[[","]],\n[[").replace("],[[", "],\n[["), encoding="utf8")
