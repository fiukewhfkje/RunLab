"""Independent oxygen-cost check using Brill & Kram (2020), doi:10.5281/zenodo.4397482."""
import hashlib
import math
import statistics
import urllib.request

from evaluate_dublin import xlsx_rows

with urllib.request.urlopen("https://zenodo.org/records/4397482/files/data.xlsx", timeout=30) as response:
    data = response.read()
if hashlib.sha256(data).hexdigest() != "e942fd09a87fbb71fd82da3fc6dea49ac986df893b7e939072ef9451a8e3c7d9":
    raise ValueError("Workbook changed. Recheck columns and units before comparing.")
rows = xlsx_rows(data)
for degrees in (0, 5, 10, 15):
    grade = min(0.25, math.tan(math.radians(degrees)))
    current, alternate = [], []
    subjects = set()
    for row in rows:
        if row.get("C") != "R" or float(row["B"]) != degrees:
            continue
        speed = float(row["D"])
        if speed < 1.8:
            continue
        subjects.add(row["A"])
        uphill = 0.9 * speed * 60 * grade
        observed = float(row["G"])
        current.append(abs(3.5 + 0.2 * speed * 60 + uphill - observed))
        alternate.append(abs(2.209 + 3.1633 * speed * 3.6 + uphill - observed))
    print(f"{degrees}°: {len(subjects)} runners, {len(current)} trials, "
          f"mean absolute error {statistics.mean(current):.2f} vs {statistics.mean(alternate):.2f}")

with urllib.request.urlopen("https://ndownloader.figshare.com/files/24152030", timeout=30) as response:
    data = response.read()
if hashlib.sha256(data).hexdigest() != "5dc3d118b545b8858593077519f3c814ae1cce98eb68d86e5effb42f4783c53a":
    raise ValueError("Lanferdini workbook changed. Recheck columns and units.")
records = xlsx_rows(data)[2:22]
for speed, column in [(12, "F"), (16, "G")]:
    observed = [float(row[column]) for row in records if row.get(column)]
    for grade in (0, 0.01):
        uphill = 0.9 * speed * 1000 / 60 * grade
        predictions = (3.5 + speed * 1000 / 60 * 0.2, 2.209 + 3.1633 * speed)
        errors = [statistics.mean(abs(base + uphill - y) for y in observed) for base in predictions]
        print(speed, grade, len(observed), errors)
