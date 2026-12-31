"""Replay a continuous 1 Hz T6 probe without exposing identifiers or timestamps."""

import argparse
import json
import math
from pathlib import Path
from statistics import mean


def read_trace(path):
    with path.open() as stream:
        header = json.loads(next(stream))
        if header["schema"] != "runlab_ble_probe_v1" or header["isReplay"]:
            raise ValueError("Expected an original RunLab probe")
        for packet in map(json.loads, stream):
            if packet["characteristicUUID"] != "2ACD":
                continue
            raw = bytes.fromhex(packet["rawHex"])
            if len(raw) != 28 or raw[:2] != b"\xfe\x07":
                raise ValueError("Unsupported T6 field layout")
            yield (int.from_bytes(raw[26:], "little"),
                   int.from_bytes(raw[6:9], "little"),
                   int.from_bytes(raw[13:15], "little") / 10,
                   int.from_bytes(raw[2:4], "little") / 360,
                   int.from_bytes(raw[9:11], "little", signed=True) / 10)


def flat_seconds(grade):
    i = min(0.30, max(-0.15, grade / 100))
    cost = ((((155.4 * i - 30.4) * i - 43.3) * i + 46.3) * i + 19.5) * i + 3.6
    return 1 / max(0.70, cost / 3.6)


def compare(rows, seconds):
    if not 0 < seconds <= len(rows):
        raise ValueError("Cutoff outside trace")
    distances = [0]
    speeds = []
    grades = []
    for index, (elapsed, distance, gain, speed, grade) in enumerate(rows, 1):
        if elapsed != index or distance < distances[-1] or speed <= 0.5:
            raise ValueError("Expected continuous movement from second one")
        distances.append(distance)
        speeds.append(speed)
        grades.append(grade)
    meters, ascent = rows[seconds - 1][1:3]
    if meters <= 0 or ascent >= 0.30 * meters:
        raise ValueError("Invalid elevation or distance")
    print(f"Shared window: {seconds} s, {meters} m, {ascent:.1f} m ascent")
    print(f"Excluded tail: {len(rows) - seconds} s, {distances[-1] - meters} m")
    for width in (1, 5, 10, 30, 60):
        errors = [abs(distances[end] - distances[end-width] - sum(speeds[end-width:end])) / width
                  for end in range(width, seconds + 1)]
        if errors:
            print(f"{width:2d} s speed MAE from distance vs belt: {mean(errors):.4f} m/s")
    reference = sum(map(flat_seconds, grades[:seconds]))
    print(f"Recorded grade flat-equivalent pace: {reference * 1000 / meters:.2f} s/km")
    if ascent:
        average = 100 * math.tan(math.asin(ascent / meters))
        delta = seconds * flat_seconds(average) - reference
        print(f"Uniform {average:.3f}% grade delta: {delta * 1000 / meters:+.2f} s/km")
    print(f"Zero grade delta: {(seconds - reference) * 1000 / meters:+.2f} s/km")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace", type=Path)
    parser.add_argument("--seconds", type=int, required=True, help="Last independently verified shared second")
    args = parser.parse_args()
    compare(list(read_trace(args.trace)), args.seconds)
