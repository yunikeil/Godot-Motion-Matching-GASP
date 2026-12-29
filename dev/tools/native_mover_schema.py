"""Index the six UE 5.9 PoseSearchColumn databases embedded in the Mover chooser."""
import json
from pathlib import Path
import re
import sys
import numpy as np
from native_schema import number


def channels(text):
    for match in re.finditer(r'Begin Object Name="PoseSearchFeatureChannel_(Position|Heading|Velocity|Curve)_\d+".*?\n(.*?)End Object', text, re.S):
        data = match[2]

        def prop(key, default=""):
            found = re.search(r"\b" + key + r'=(?:\(BoneName=)?"?([\w.]+)', data)
            return found[1] if found else default

        weight = number(data, "Weight", 1.)
        if weight:
            yield dict(kind=match[1], bone=prop("Bone", "root"), origin=prop("OriginBone", "root"),
                       time=number(data, "SampleTimeOffset", 0.), weight=weight,
                       strip=prop("ComponentStripping"), normalized=prop("bNormalize") == "True",
                       group=prop("NormalizationGroup"), curve=prop("CurveName"))


def rotate(q, vector):
    t = 2*np.cross(q[:, :3], vector)
    return vector + q[:, 3:]*t + np.cross(q[:, :3], t)


def multiply(a, b):
    v = a[:, 3:]*b[:, :3] + b[:, 3:]*a[:, :3] + np.cross(a[:, :3], b[:, :3])
    return np.column_stack((v, a[:, 3]*b[:, 3] - (a[:, :3]*b[:, :3]).sum(axis=1)))


def normalized(x):
    length = np.linalg.norm(x, axis=1, keepdims=True)
    return np.divide(x, length, out=np.zeros_like(x), where=length > 1e-6)


def sample(folder, key, meta, schema):
    bones, parents = json.loads((folder/"bones.json").read_text())
    raw = np.fromfile(folder/"samples"/(key+".bin"), "<f4").reshape(-1, len(bones), 7).astype(float)
    fps = schema["fps"]
    stop = (len(raw)-1)/30
    time = np.arange(round(stop*fps)+1)/fps
    valid = time <= (stop if meta["loop"] else stop-.30)+1e-6
    blocked = np.zeros(len(time), dtype=bool)
    for kind, a, b, _ in meta["states"]:
        hit = (time >= (0 if a <= .0001 else a)) & (time <= b)
        if kind == "PoseSearchExcludeFromDatabase":
            valid &= ~hit
        elif kind == "PoseSearchBlockTransition":
            blocked |= hit
    root = raw[:, 0, :3]
    face = rotate(raw[:, 0, 3:], [0., -1., 0.])
    yaw = np.unwrap(np.arctan2(face[:, 0], face[:, 2]))
    frames = np.arange(len(raw))/30
    angles = np.interp(time, frames, yaw)
    c, s = np.cos(angles), np.sin(angles)
    fk = {0: (root, raw[:, 0, 3:])}

    def bone(i):
        if i not in fk:
            p, q = bone(parents[i])
            fk[i] = p+rotate(q, raw[:, i, :3]), multiply(q, raw[:, i, 3:])
        return fk[i]

    def relative(vector):
        x, y, z = vector.T
        return np.stack([-c*x+s*z, y, -s*x-c*z], axis=1)

    def interp(data, t):
        return np.column_stack([np.interp(t, frames, x) for x in data.T])

    def trajectory(t):
        # Extend each end using the terminal 1/30 s root sample.
        p = interp(root, t)
        a = np.interp(t, frames, yaw)
        if stop == 0:
            return p, a
        for side, endpoint, step in ((t < 0, 0, -1), (t > stop, -1, 1)):
            if not np.any(side):
                continue
            if meta["loop"]:
                wrap = np.floor(t[side]/stop)
                u = t[side] - wrap*stop
                p[side] = interp(root, u) + wrap[:, None]*(root[-1]-root[0])
                a[side] = np.interp(u, frames, yaw) + wrap*(yaw[-1]-yaw[0])
            else:
                extra = abs(t[side]-frames[endpoint])*30
                p[side] += extra[:, None]*(root[endpoint]-root[endpoint-step])
                a[side] += extra*(yaw[endpoint]-yaw[endpoint-step])
        return p, a

    values = []
    for ch in schema["channels"]:
        t = time + ch["time"]
        if ch["kind"] == "Curve":
            if ch["curve"] != "Phase":
                raise ValueError(ch)
            times, keys = meta["phase"]
            x = np.zeros((len(t), 3))
            if times:
                x[:, 0] = np.interp(np.mod(t, stop) if stop and meta["loop"] else t, times, keys)
        elif ch["bone"] == "root":
            p, a = trajectory(t)
            if ch["kind"] == "Position":
                x = relative(p-interp(root, time))
            elif ch["kind"] == "Velocity":
                x = relative((p-trajectory(t-1/60)[0])*60)
            else:
                x = np.column_stack((-np.sin(a-angles), np.zeros_like(t), -np.cos(a-angles)))
        else:
            p, q = bone(bones.index(ch["bone"]))
            origin = bone(bones.index(ch["origin"]))[0]
            if ch["kind"] == "Heading":
                x = relative(interp(rotate(q, [0., -1., 0.]), t))
            elif ch["kind"] == "Position":
                x = relative(interp(p-origin, t))
            else:
                local = p-origin
                u, y, v = local.T
                local = np.stack([-np.cos(yaw)*u+np.sin(yaw)*v, y, -np.sin(yaw)*u-np.cos(yaw)*v], axis=1)
                past = np.mod(t-1/60, stop) if meta["loop"] and stop else t-1/60
                x = (interp(local, t)-interp(local, past))*60
        if ch["strip"] == "StripZ":
            x[:, 1] = 0.
        # bNormalize clamps the velocity in centimetres per second. A
        # residual below 1 cm/s must keep its magnitude, even at a stop.
        if ch["normalized"]:
            x /= np.maximum(.01, np.linalg.norm(x, axis=1, keepdims=True))
        values.append(normalized(x) if ch["kind"] == "Heading" else x)
    return np.stack(values, axis=1), valid, blocked


def weights(channels, rows):
    groups = {}
    total = 0.
    for i, channel in enumerate(channels):
        groups.setdefault(channel["group"] or i, []).append(i)
        total += channel["weight"]*(1 if channel["kind"] == "Curve" else 2 if channel["strip"] else 3)
    result = np.zeros(len(channels))
    for slots in groups.values():
        features = rows[:, slots].reshape(-1, 3)
        deviation = np.linalg.norm(features-features.mean(axis=0), axis=1).mean()
        for i in slots:
            ch = channels[i]
            unit = 1 if ch["normalized"] or ch["kind"] in ("Heading", "Curve") else .01
            dev = unit if deviation <= .1*unit else deviation
            result[i] = ch["weight"]/(dev*dev*total)
    return result.tolist()


def build(dest):
    dest = Path(dest)
    audit = dest.parent/"gasp_audit"
    meta = json.loads((dest/"pose_metadata.json").read_text())
    source = (audit/"CHT_MoverCharacterAnimations_PoseMatch.t3d").read_text(encoding="utf-8-sig")
    dbs = {}
    for block in re.findall(r'Begin Object Name="PSD .*?End Object', source, re.S):
        name = block.split('"')[1]
        profile = re.search(r"\.(PSS_\w+)'", block)[1]
        text = (audit/(profile+".t3d")).read_text(encoding="utf-8-sig")
        dbs[name] = dict(schema=profile, fps=int(number(text, "SampleRate", 30)),
                         channels=list(channels(text)), clips={})
    pairs = re.findall(r"AnimAsset=[^'\n]*'[^']+?\.(\w+)'[^\n]*?Database=.*?:([^']+)'", source)
    for key, name in pairs:
        # The single sample from the slope BlendSpace is the level clip.
        if key.startswith("BS_Relaxed_"):
            key = "M_"+key[3:].removesuffix("_Slopes")
        dbs[name]["clips"][key] = {}
    if len(dbs) != 6 or not all(db["clips"] and db["channels"] for db in dbs.values()):
        raise ValueError("Incomplete UE 5.9 Mover chooser")
    with (dest/"mover_rows.bin").open("wb") as stream:
        for db in dbs.values():
            rows = []
            for key, clip in db["clips"].items():
                folder = dest if key.startswith("M_Neutral_") else dest.parent/"library"
                info = meta[key.removeprefix("M_Neutral_")]
                data, valid, blocked = sample(folder, key, info, db)
                rows.append(data[valid])
                indices = np.flatnonzero(valid & ~blocked)
                clip.update(offset=stream.tell(), indices=indices.tolist(), loop=info["loop"])
                data[indices].astype("<f4").tofile(stream)
            db["weights"] = weights(db["channels"], np.concatenate(rows))
    (dest/"mover_schema.json").write_text(json.dumps(dbs), encoding="utf-8")
    print("Mover databases", len(dbs), "assets", sum(len(db["clips"]) for db in dbs.values()))


if __name__ == "__main__":
    build(Path(sys.argv[1]) if len(sys.argv)>1 else Path(".godot/native"))
