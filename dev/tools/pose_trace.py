"""Read the Windows UE 5.9 PoseSearch trace channel from a local PIE capture."""
import csv
from bisect import bisect_left
from pathlib import Path
from struct import unpack_from, pack
from collections import defaultdict


def expand(block, expected):
    # LZ4 independent blocks in TraceLog FTidPacketEncoded.
    pos = 0

    def length(n):
        nonlocal pos
        if n == 15:
            while True:
                x = block[pos]
                pos += 1
                n += x
                if x < 255:
                    break
        return n

    out = bytearray()
    while pos < len(block):
        token = block[pos]
        pos += 1
        literals = length(token >> 4)
        out.extend(block[pos:pos+literals])
        pos += literals
        if pos == len(block):
            break
        offset, = unpack_from("<H", block, pos)
        pos += 2
        n = length(token & 15) + 4
        if not 0 < offset <= len(out) or len(out) + n > expected:
            raise ValueError("Invalid trace packet")
        out.extend((out[-offset:] * ((n + offset-1)//offset))[:n])
    if len(out) != expected or pos != len(block):
        raise ValueError("Truncated trace packet")
    return out


def streams(path):
    data = path.read_bytes()
    start = 6 + unpack_from("<H", data, 4)[0]
    if data[:4] != b"2CRT" or data[start:start+2] != b"\x04\x07":
        raise ValueError("Expected Windows TraceLog transport 4, protocol 7")
    pos = start + 2
    threads = defaultdict(bytearray)
    while pos < len(data):
        size, tid = unpack_from("<HH", data, pos)
        if size < 4 or size > len(data)-pos or tid & 0x4000:
            raise ValueError("Unsupported or damaged trace stream")
        payload = data[pos+4:pos+size]
        pos += size
        if tid & 0x8000:
            payload = expand(payload[2:], unpack_from("<H", payload)[0])
        threads[tid & 0x3fff].extend(payload)
    return threads

def matching_events(threads):
    # Protocol 6 new-event descriptions are also used by protocol 7.
    definitions = threads[0]
    pos = 0
    uid = None
    while pos < len(definitions):
        marker, size, event, fields, flags, nlog, ntype = unpack_from("<HHHBBBB", definitions, pos)
        name = pos + 10 + fields*8
        if definitions[name:name+nlog+ntype] == b"PoseSearchMotionMatchingState3":
            if marker or flags != 2 or fields != 1:
                raise ValueError("Unexpected PoseSearch channel layout")
            uid = event
        pos += size + 4
    if uid is None:
        raise ValueError("Trace with -trace=PoseSearch,Object")
    # Serialized messages have a two-byte UID, a 24-bit serial and an array
    # auxiliary field. Accept complete archives only, including the terminator.
    key = pack("<H", uid*2+1)
    for thread, data in threads.items():
        if not 2 <= thread < 0x3ff0:
            continue
        pos = 0
        while (pos := data.find(key, pos)) >= 0:
            start = pos + 9
            pos += 1
            if start > len(data):
                break
            chunks = []
            end = start-4
            while end+4 <= len(data):
                aux, = unpack_from("<I", data, end)
                if aux & 8191 != 2:
                    break
                start = end+4
                end = start+(aux >> 13)
                chunks.append(data[start:end])
            if not chunks or end >= len(data) or data[end] != 6:
                continue
            archive = b"".join(chunks)
            if len(archive) >= 100:
                yield archive
                pos = end+1


def winner(ev):
    # FTraceMotionMatchingStateMessage header, component IDs, roles, databases.
    cycle, actor, node, *v = unpack_from("<QQi13fi", ev)
    count, = unpack_from("<i", ev, 76)
    if count != 1:
        raise ValueError("Expected one character per trace event")
    pos = 80 + 8*count
    roles, = unpack_from("<i", ev, pos)
    pos += 4
    for _ in range(roles):
        length, = unpack_from("<i", ev, pos)
        pos += 4 + max(length, -2*length)
    count, = unpack_from("<i", ev, pos)
    pos += 4
    candidates = []
    for _ in range(count):
        db, width = unpack_from("<Qi", ev, pos)
        if not 0 <= width <= 4096:
            raise ValueError("Unexpected PoseSearch vector width")
        vector = unpack_from(f"<{width}f", ev, pos+12)
        pos += 12 + width*4
        size, = unpack_from("<i", ev, pos)
        pos += 4
        for _ in range(size):
            index, total, notify, continuing, _, _, flags = unpack_from("<i5fI", ev, pos)
            pos += 28
            if flags & 4:  # EPoseCandidateFlags::Valid_CurrentPose
                candidates.append([db, index, total, notify, continuing, flags, vector])
    if len(candidates) != 1 or candidates[0][2] != v[11]:
        raise ValueError(f"Trace cost or selection mismatch at {cycle}")
    db, index, total, notify, continuing, flags, vector = candidates[0]
    return [actor, v[10], v[1], v[7], db, index, total, notify, continuing, flags, list(vector)]


def extract(route, trace, output, first=146, length=1006, sparse=False):
    ticks = defaultdict(list)
    with route.with_suffix(".clock").open(encoding="ascii") as f:
        marks = [list(map(int, row)) for row in csv.reader(f)]
    clock = [c for _, c in marks]
    with route.open(encoding="utf-8", newline="") as f:
        records = list(csv.reader(f))
    if (len(clock) != len(records) or len(clock) != first-1+length
            or any(t != i+1 or t != int(records[i][0]) or (i and clock[i-1] >= c)
                   for i, (t, c) in enumerate(marks))):
        raise ValueError("Missing or out-of-order clock boundaries")
    for ev in matching_events(streams(trace)):
        cycle, = unpack_from("<Q", ev)
        slot = bisect_left(clock, cycle)
        if first <= slot+1 <= len(records):
            # Sparse Mover capture can include pre-roll before its first mark.
            if slot == 0 and unpack_from("<f", ev, 60)[0] < float(records[0][1])-.00001:
                continue
            ticks[slot].append(ev)
    result = []
    actors = set()
    for i in range(first-1, len(records)):
        row = records[i]
        if sparse and not ticks[i]:
            result.append([i+1, row[15].removeprefix("M_Neutral_"), row[16], *([""]*9)])
            continue
        if len(ticks[i]) != 1:
            raise ValueError(f"Tick {i+1}: expected one motion matching event, got {len(ticks[i])}")
        actor, world_time, *rest = winner(ticks[i][0])
        actors.add(actor)
        if abs(world_time-float(row[1])) > .00001:
            raise ValueError(f"World clock mismatch at tick {i+1}")
        result.append([i+1, row[15].removeprefix("M_Neutral_"), row[16], *rest])
    if len(actors) != 1:
        raise ValueError("Actor changed during capture")
    with output.open("w", encoding="utf-8", newline="") as f:
        writer = csv.writer(f)
        writer.writerow("tick clip database time playrate db_id pose cost notify continuing flags query".split())
        writer.writerows(result)
    print(f"{output.name}: {sum(bool(r[5]) for r in result)} searches across {len(result)} ticks")


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("route", type=Path)
    parser.add_argument("trace", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--route-type", choices=("cmc", "orbit", "mover"), default="cmc")
    args = parser.parse_args()
    settings = {"cmc": (146, 1006, False), "orbit": (146, 900, False), "mover": (1, 611, True)}
    extract(args.route, args.trace, args.output, *settings[args.route_type])
