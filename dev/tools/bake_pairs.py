"""Convert exported 5.9 montage timing and paired root transforms to local bake inputs."""
import argparse
import json
from pathlib import Path
import re


def number(text, key, fallback=0.):
    found = re.search(rf"\b{key}=([-+\d.eE]+)", text)
    return float(found[1]) if found else fallback


def vector(line, name, axes):
    field = re.search(rf"\b{name}=\(([^)]*)\)", line)
    return [number(field[1] if field else "", a, float(a=="W")) for a in axes]


def asset(line, property_name):
    return re.search(rf"""\b{property_name}="[^"]+\.([^'.]+)'""" ,line)[1]


def montage(lines, meta):
    events = []
    segments = []
    blends = {}
    for line in lines:
        if line.startswith("SlotAnimTracks("):
            segments.append(dict(asset=asset(line,"AnimReference"), StartPos=number(line,"StartPos"),
                                 AnimStartTime=number(line,"AnimStartTime"), AnimEndTime=number(line,"AnimEndTime"),
                                 AnimPlayRate=number(line,"AnimPlayRate",1.)))
        if line.startswith(("BlendIn=","BlendOut=")):
            blends[line.split("=")[0]] = dict(BlendTime=number(line,"BlendTime",.25))
        if not line.startswith("Notifies("):
            continue
        cls = re.search(r"""\b(?:NotifyStateClass|Notify)="[^"]*?\.([^'.]+)'""", line)
        if not cls:
            continue
        at = number(line.split("Guid=")[-1],"LinkValue")
        duration = number(line,"Duration")
        events.append({"class":cls[1].removesuffix("_C"), "time":at, "end_time":at+duration})
    return dict(length=meta["length"],RateScale=meta["rate"],slots=[dict(segments=segments)],notifies=events,**blends)


def bake(source):
    data = source / "data"
    inventory = json.loads((data / "inventory.json").read_text(encoding="utf-8"))
    pairs = {}
    montages = {}
    for key, meta in inventory.items():
        if meta["type"] not in ("AnimMontage","PoseSearchInteractionAsset"):
            continue
        lines = [line.strip() for line in (source/"raw"/(key+".t3d")).read_text(encoding="utf-8-sig").splitlines()]
        if meta["type"] == "AnimMontage":
            montages[key] = montage(lines,meta)
        else:
            items = []
            for line in lines:
                if not line.startswith("Items("):
                    continue
                items.append(dict(Role=re.search(r'Role="([^"]+)"',line)[1],
                                  asset=asset(line,"Animation"),
                                  Origin=dict(translation=vector(line,"Translation","XYZ"),
                                              rotation_xyzw=vector(line,"Rotation","XYZW"))))
            if {i["Role"] for i in items} != {"Attacker","Victim"} or len(items)!=2:
                raise ValueError(f"Incomplete pair {key}")
            pairs[key] = dict(Items=items)
    if not pairs:
        raise ValueError("No character interaction assets")
    for pair in pairs.values():
        for item in pair["Items"]:
            entry = montages[item["asset"]]
            segments = entry["slots"][0]["segments"]
            if len(segments)!=1 or not (source/"anims"/(segments[0]["asset"]+".fbx")).is_file():
                raise ValueError(f"Missing track for {item['asset']}")
    for name,value in (("interactions",pairs),("montages",montages)):
        (data / f"{name}.json").write_text(json.dumps(value,indent=2),encoding="utf-8")
    print(f"{len(pairs)} interactions and {len(montages)} montages")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source",type=Path)
    bake(parser.parse_args().source)
