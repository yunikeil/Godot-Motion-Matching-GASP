"""Read UE 5.9 CMC Pose Search exports. Only the derived Resource stays in the game."""
import json
import math
from pathlib import Path
import re


def number(text, key, default):
    match = re.search(r"\b" + key + r"=(-?[\d.]+)", text)
    return float(match[1]) if match else default


def schema(text):
    channels = []
    for match in re.finditer(r'Begin Object Name="PoseSearchFeatureChannel_(Position|Heading|Velocity)_\d+".*?\n(.*?)End Object', text, re.S):
        data = match[2]
        def prop(key, default=""):
            found = re.search(r"\b" + key + r'=(?:\(BoneName=)?"?([\w.]+)', data)
            return found[1] if found else default
        channels.append(dict(kind=match[1], bone=prop("Bone","root"), origin=prop("OriginBone","root"),
                             time=number(data,"SampleTimeOffset",0.), weight=number(data,"Weight",1.),
                             strip=prop("ComponentStripping"), axis=prop("HeadingAxis","X"),
                             normalized=prop("bNormalize")=="True", group=prop("NormalizationGroup"),
                             query=prop("InputQueryPose","UseContinuingPose")))
    if number(text,"SampleRate",30) != 30:
        raise ValueError("The CMC bank requires a 30 Hz schema")
    if any(not math.isfinite(ch["weight"]) or ch["weight"]<0 for ch in channels):
        raise ValueError("Pose Search weights must be finite and nonnegative")
    if "DataPreprocessor=NormalizeWithCommonSchema" not in text or not channels:
        raise ValueError("Unexpected Pose Search schema")
    return {"preprocessor":"NormalizeWithCommonSchema", "channels":channels}


def column(line, rows):
    if "bDisabled=True" in line:
        return
    binding = re.search(r'PropertyBindingChain=\(([^)]*)\)', line)[1].split(",")[-1].strip('"')
    if ".BoolColumn(" in line:
        cells = re.search(r"RowValuesWithAny=\(([^)]*)\)", line)[1].split(",")
    else:
        cells = re.findall(r"\(([^()]*)\)", line.split("RowValues=(",1)[1].split("),bDisabled",1)[0])
    if len(cells) != len(rows):
        raise ValueError(f"{binding}: {len(cells)} values for {len(rows)} chooser rows")
    for row, value in zip(rows,cells):
        if "MatchAny" in value:
            continue
        if ".EnumColumn(" in line:
            test = int(number(value,"Value",0))
        elif ".BoolColumn(" in line:
            test = value=="MatchTrue"
        elif ".FloatRangeColumn(" in line:
            test = [-1e20 if "bNoMin=True" in value else number(value,"Min",0.),
                    1e20 if "bNoMax=True" in value else number(value,"Max",0.)]
        else:
            raise ValueError(line)
        row["if"][binding] = test


def chooser(text):
    tables = {"root":[]}
    rows = tables["root"]
    for raw in text.splitlines():
        line = raw.strip()
        if line.startswith("Begin Object Name="):
            rows = tables.setdefault(line.split('"')[1],[])
        elif line=="End Object":
            rows = tables["root"]
        elif line.startswith("ResultsStructs("):
            result = line.split("'")[-2].split(".")[-1]
            rows.append({"result":result,"if":{}})
        elif line.startswith("DisabledRows(") and line.endswith("=True"):
            rows[int(re.search(r"\d+",line)[0])]["disabled"]=True
        elif line.startswith("ColumnsStructs("):
            column(line,rows)
    return [{ "database":child["result"], "if":{**parent["if"],**child["if"]}}
            for parent in tables["root"] if not parent.get("disabled")
            for child in tables[parent["result"]] if not child.get("disabled")]


def database(text):
    clips, locked = [], []
    for row in text.splitlines():
        if "DatabaseAnimationAssets(" not in row or "bEnabled=False" in row:
            continue
        name = row.split("'")[1].split(".")[-1].removeprefix("M_Neutral_")
        clips.append(name)
        if "bDisableReselection=True" in row:
            locked.append(name)
    return dict(schema=re.search(r"\.(PSS_\w+)'",text)[1], normalization=re.search(r"\.(PSN_\w+)'",text)[1],
                clips=clips, locked=locked, bias=number(text,"BaseCostBias",0.),
                continuing=number(text,"ContinuingPoseCostBias",-.01), loop=number(text,"LoopingCostBias",-.005))


def collect(dest, audit, project):
    engine = json.loads(project.read_text(encoding="utf-8-sig")).get("EngineAssociation")
    if engine != "5.9":
        raise ValueError(f"Expected the UE 5.9 Game Animation Sample, found {engine!r}")
    def read(name):
        return (audit / (name+".t3d")).read_text(encoding="utf-8-sig")
    rules = {lod:chooser(read("CHT_PoseSearchDatabases_"+lod)) for lod in ("Dense","Sparse")}
    db = {file.stem: database(file.read_text(encoding="utf-8-sig"))
          for file in sorted(dest.glob("PSD_*.t3d")) if file.stem.startswith(("PSD_Dense_","PSD_Sparse_"))}
    sets = {name: re.findall(r"\.(PSD_\w+)'",(dest/(name+".t3d")).read_text(encoding="utf-8-sig"))
            for name in sorted({d["normalization"] for d in db.values()})}
    schemas = {name: schema(read(name)) for name in sorted({d["schema"] for d in db.values()})}
    anim = read("default_SandboxCharacter_CMC_ABP")
    history = number(anim,"PoseReselectHistory",None)
    if not history or not db or not all(rules.values()) or not all(sets.values()):
        raise ValueError("Incomplete CMC Pose Search export")
    for row in rules.values():
        for rule in row:
            if not db[rule["database"]]["clips"]:
                raise ValueError(rule["database"])
    for group in sets.values():
        for key in group:
            assert key in db,key
    metadata = json.loads((dest/"pose_metadata.json").read_text(encoding="utf-8"))
    used = sorted({key for data in db.values() for key in data["clips"]})
    return dict(source_engine=engine, rules=rules, databases=db, sets=sets, schemas=schemas,
                history=history, metadata={key: metadata[key] for key in used})


def build(dest):
    project = dest.resolve().parents[1] / "UE/GameAnimationSample.uproject"
    result = collect(dest,dest.parent/"gasp_audit",project)
    (dest/"pose_schema.json").write_text(json.dumps(result,indent=1),encoding="utf8")
    print("UE",result["source_engine"],"Pose Search:",len(result["databases"]),"databases,",
          sum(map(len,result["rules"].values())),"rules,",len(result["schemas"]),"schemas")


if __name__=="__main__":
    import sys
    build(Path(sys.argv[1]) if len(sys.argv)>1 else Path(".godot/native"))
