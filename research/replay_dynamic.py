"""Pipe simulated flat GymKit inputs into the production analyzer. See research/README.md."""
import argparse
import json
import shutil
import subprocess
import tempfile
from pathlib import Path

import evaluate_dublin as lab

parser = argparse.ArgumentParser()
parser.add_argument("--leger", action="store_true", help="Try alternate flat running cost in a temporary build")
args = parser.parse_args()
root = Path(__file__).resolve().parent
archive, _, _ = lab.fetch_and_verify_zenodo(root / "cache")
_, records = lab.load_dublin_dataset(archive)
eligible, _ = lab.evaluate_vo2_model(records, include_minors=True)
cases = []
for index, baseline in eligible.items():
    stages = []
    for speed, hr, *_ in records[index]["samples"]:
        if hr and hr > lab.tanaka_hrmax(baseline["age"]) * lab.PRIMARY_HR_CEILING:
            break
        if speed and speed > lab.ACSM_MIN_SPEED_KMH and hr and hr >= lab.MIN_STAGE_HR_BPM:
            stages.append([speed / 3.6, hr])
    assert len(stages) == baseline["stage_count"]
    cases.append(dict(age=int(baseline["age"]), peak=baseline["ref"], stages=stages))

build = root.parent / "Packages/RunLabCore/.build/debug"
with tempfile.TemporaryDirectory() as tmp:
    if args.leger:
        package = Path(tmp) / "RunLabCore"
        original = root.parent / "Packages/RunLabCore"
        for folder in ["Sources", "Tests"]:
            shutil.copytree(original / folder, package / folder)
        shutil.copy(original / "Package.swift", package)
        estimator = package / "Sources/RunLabCore/Analytics/VO2MaxEstimator.swift"
        source = estimator.read_text()
        formula = "return 3.5 + 0.2 * v + 0.9 * v * g"
        if source.count(formula) != 1:
            raise RuntimeError("Recheck running cost implementation before replay")
        estimator.write_text(source.replace(formula, "return 2.209 + 3.1633 * speed * 3.6 + 0.9 * v * g"))
        subprocess.run(["swift", "build", "--package-path", package, "-j", "2"], check=True)
        build = package / ".build/debug"
    binary = Path(tmp) / "replay"
    subprocess.run(["swiftc", "-j", "2", "-I", build, "-L", build, "-lRunLabCore",
                    root / "ReplayDynamic.swift", "-o", binary], check=True)
    subprocess.run([binary], input=json.dumps(cases), text=True, check=True)
