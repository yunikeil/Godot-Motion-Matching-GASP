"""Join a UE 5.9 capture and Godot replay by physics tick, without time warping."""
import argparse
import csv
import json
import math
from pathlib import Path
from statistics import mean

ROUTES = {"cmc": ("reference.csv", 146, 1006), "orbit": ("orbit.csv", 146, 900),
          "mover": ("mover_ref.csv", 1, 611)}
JOINTS = ("ball_l ball_r pelvis head thigh_l thigh_r calf_l calf_r foot_l foot_r "
          "ik_foot_l ik_foot_r clavicle_l clavicle_r root").split()


def read(path):
    with path.open(encoding="utf-8", newline="") as stream:
        return list(csv.DictReader(stream))


def compare(route, reference, replay, out):
    name, first, length = ROUTES[route]
    godot = read(replay / f"{route}_parity.csv")
    events = read(reference / name)
    mover = route == "mover"
    source = (reference / ".godot/gasp_audit/mover_pose.csv" if mover else
              reference / f"UE/Saved/{route}_reference.csv")
    with source.open(encoding="utf-8", newline="") as stream:
        poses = list(csv.reader(stream))[first-1:]
    if not len(godot) == len(events) == len(poses) == length:
        raise ValueError(f"{route}: incomplete or excessive capture")
    rows = []
    for tick, (event, pose, player) in enumerate(zip(events, poses, godot), first):
        if not int(player["tick"]) == int(pose[0]) == int(event["tick"]) == tick:
            raise ValueError(f"{route}: out of order at {tick}")
        if len(pose) != 21+3*len(JOINTS) or event["clip"] != pose[15].removeprefix("M_Neutral_"):
            raise ValueError(f"{route}: wrong source at {tick}")
        trace_fields = ("time", "pose", "cost")
        observed = all(event[field] for field in trace_fields)
        if not observed and (not mover or any(event[field] for field in trace_fields)):
            raise ValueError(f"{route}: incomplete PoseSearch event at {tick}")
        godot_time = float(player["time"])
        trace_time = float(event["time"]) if observed else None
        if not math.isfinite(godot_time) or (observed and not math.isfinite(trace_time)):
            raise ValueError(f"{route}: non-finite animation time at {tick}")
        match = player["clip"] == event["clip"]
        row = dict(tick=tick, ue=event["clip"], godot=player["clip"], match=int(match),
                   ue_db=event["database"], godot_db=player["database"],
                   ue_pose=event["pose"], gd_sample=player["sample"],
                   ue_time=event["time"], gd_time=player["time"], ms="",
                   ue_cost=event["cost"], gd_cost=player["cost"], cost_error="")
        if match and observed:
            row["ms"] = abs(trace_time-godot_time)*1000
        if row["ue_cost"] and row["gd_cost"]:
            row["cost_error"] = abs(float(row["ue_cost"])-float(row["gd_cost"]))
        for i, joint in enumerate(JOINTS):
            x, y, z = map(float, pose[21+i*3:24+i*3])
            ue = (y, z if mover else z-4900, -x-3600 if mover else -x)
            gd = [float(player[joint+"_"+axis])*100 for axis in "xyz"]
            row[joint] = math.dist(ue, gd)
        if any(isinstance(v, float) and not math.isfinite(v) for v in row.values()):
            raise ValueError(f"{route}: non-finite value on tick {tick}")
        rows.append(row)
    with (out / f"{route}.csv").open("w", newline="", encoding="utf-8") as stream:
        writer = csv.DictWriter(stream, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)

    def stats(key):
        values = [r[key] for r in rows if r[key] != ""]
        if not values:
            return dict(n=0)
        peak = max(values)
        return dict(n=len(values), mean=round(mean(values), 6), peak=round(max(values), 6),
                    peak_tick=next(r["tick"] for r in rows if r[key] == peak))

    summary = dict(ticks=length, same=sum(r["match"] for r in rows),
                   first_difference=next((r["tick"] for r in rows if not r["match"]), None),
                   ue_costs=sum(bool(r["ue_cost"]) for r in rows),
                   godot_costs=sum(bool(r["gd_cost"]) for r in rows),
                   cost=stats("cost_error"), ms=stats("ms"),
                   joints_cm={j: stats(j) for j in JOINTS})
    if not summary["ue_costs"]:
        raise ValueError(f"{route}: capture contains no PoseSearch events")
    summary["exact"] = all(r["match"] and all(r[j] == 0 for j in JOINTS) and
                           (not r["ue_time"] or (r["ms"] == 0 and r["cost_error"] == 0)) and
                           (not r["ue_db"] or r["ue_db"] == r["godot_db"])
                           for r in rows)
    print(route, summary["same"], "/", length, "clips.", "Mean cm",
          *(round(summary["joints_cm"][j]["mean"], 2) for j in JOINTS[:4]),
          "Cost pairs", summary["cost"]["n"], "Exact", summary["exact"])
    return summary


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("--replay", type=Path, default=Path(".godot"))
    parser.add_argument("--out", type=Path)
    parser.add_argument("--strict", action="store_true")
    args = parser.parse_args()
    output = args.out or args.reference / "report"
    output.mkdir(parents=True, exist_ok=True)
    results = {k: compare(k, args.reference, args.replay, output) for k in ROUTES}
    (output / "summary.json").write_text(json.dumps(results, indent=2), encoding="utf-8")
    if args.strict and not all(s["exact"] for s in results.values()):
        raise SystemExit(1)
