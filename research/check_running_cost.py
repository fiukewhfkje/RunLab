"""Running oxygen-cost checks. Data sources and units in research/README.md."""
import hashlib
import math
import statistics
import urllib.request

from evaluate_dublin import xlsx_rows
from running_cost import STARTS, predict

models = ["current", "leger", *STARTS, "acsm_ratio", "leger_ratio"]
print("Mean absolute oxygen cost error:", *models)


def compare(label, trials):
    errors = [statistics.mean(abs(predict(speed, grade, model) - observed)
                              for speed, grade, observed in trials) for model in models]
    print(label, len(trials), *(round(error, 3) for error in errors))


for model in models:
    for speed in (1.8, 2.5, 3, 4, 5):
        costs = [predict(speed, i / 10000, model) for i in range(2501)]
        assert all(0 <= b - a < 0.06 for a, b in zip(costs, costs[1:])), (model, speed)


jones_doust = [
    (2.92, 29.6, 31.3, 33.2, 35.6),
    (3.33, 34.6, 36.4, 38.4, 40.9),
    (3.75, 39.0, 41.4, 44.1, 46.5),
    (4.17, 44.9, 48.3, 50.3, 53.0),
    (4.58, 51.0, 55.3, 56.9, 59.3),
    (5.00, 57.3, 58.1, 61.9, 64.2),
]
for percent in range(4):
    compare(f"Jones & Doust {percent}%", [(v, percent / 100, oxygen[percent]) for v, *oxygen in jones_doust])


with urllib.request.urlopen("https://zenodo.org/records/4397482/files/data.xlsx", timeout=30) as response:
    data = response.read()
if hashlib.sha256(data).hexdigest() != "e942fd09a87fbb71fd82da3fc6dea49ac986df893b7e939072ef9451a8e3c7d9":
    raise ValueError("Workbook changed. Recheck columns and units before comparing.")
rows = xlsx_rows(data)
for degrees in (0, 5, 10, 15):
    grade = math.tan(math.radians(degrees))
    trials = []
    subjects = set()
    for row in rows:
        if row.get("C") != "R" or float(row["B"]) != degrees:
            continue
        speed = float(row["D"])
        if speed < 1.8:
            continue
        subjects.add(row["A"])
        trials.append((speed, grade, float(row["G"])))
    compare(f"Brill & Kram {degrees}° ({len(subjects)} participants)", trials)

with urllib.request.urlopen("https://ndownloader.figshare.com/files/24152030", timeout=30) as response:
    data = response.read()
if hashlib.sha256(data).hexdigest() != "5dc3d118b545b8858593077519f3c814ae1cce98eb68d86e5effb42f4783c53a":
    raise ValueError("Lanferdini workbook changed. Recheck columns and units.")
records = xlsx_rows(data)[2:22]
for speed, column in [(12, "F"), (16, "G")]:
    observed = [float(row[column]) for row in records if row.get(column)]
    for grade in (0, 0.01):
        compare(f"Lanferdini {speed} km/h assumed {grade:.0%}", [(speed / 3.6, grade, y) for y in observed])

for grade, values in [(0, [31.4, 37.2, 43.6, 50.5]), (0.05, [38.4, 44.6, 52.2, 61.5]),
                      (0.10, [48.3, 57.0, 65.9])]:
    compare(f"Lemire {grade:.0%}", [(kmh / 3.6, grade, value)
                                  for kmh, value in zip(range(8, 15, 2), values)])
