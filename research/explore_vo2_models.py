#!/usr/bin/env python3
"""Biomedical Engineering Submaximal VO2max Model Exploration for RunLab.

Evaluates 7 physiologically grounded, consumer-accessible submaximal VO2max
models against RunLab's current baseline (ACSM + OLS + Tanaka) using strict
subject-grouped 5-fold cross-validation on the Trinity College Dublin Graded
Incremental Running Test Dataset (doi:10.5281/zenodo.10841412, CC BY 4.0).

Also runs a deterministic 50-trial Monte Carlo optical wrist-HR noise and
cadence-lock outlier experiment comparing OLS (M1), Huber IRLS (M4), and
Empirical Bayes slope shrinkage (M5).

Zero third-party dependencies (Python 3.10+ standard library only).
All outputs contain STRICTLY aggregate metrics and synthetic probe vectors —
zero raw participant records, filenames, identifiers, or PII.

References:
- Trinity College Dublin dataset: https://doi.org/10.5281/zenodo.10841412 (CC BY 4.0)
- Tanaka et al. (2001): J Am Coll Cardiol 37(1):153-156, PMID 11153730
- Gellish et al. (2007): Med Sci Sports Exerc 39(5):822-829, PMID 17468581
- Nes et al. (2013): Scand J Med Sci Sports 23(6):697-704, PMID 22376273
- Fox et al. (1971): Ann Clin Res 3(6):404-432, PMID 5156892
- Leger & Mercier (1984): Sports Med 1(4):270-277, PMID 6390604
- di Prampero (1986) / Minetti et al. (2002): J Appl Physiol 93(3):1039-1046
- Swain & Leutholtz (1997): Med Sci Sports Exerc 29(3):410-414, PMID 9139182
- Huber (1964): Ann Math Stat 35(1):73-101
"""

from __future__ import annotations

import collections
import datetime
import hashlib
import io
import json
import math
import random
import statistics as st
import sys
import urllib.request
import xml.etree.ElementTree as et
import zipfile
from pathlib import Path
from typing import Any, Callable

ZENODO_RECORD_URL = "https://zenodo.org/api/records/10841412"
ZENODO_DOI = "10.5281/zenodo.10841412"

REPO_ROOT = Path(__file__).resolve().parent.parent
RESEARCH_DIR = REPO_ROOT / "research"
CACHE_DIR = RESEARCH_DIR / "cache"
OUTPUT_JSON_PATH = RESEARCH_DIR / "vo2_model_exploration_summary.json"

ACSM_MIN_SPEED_KMH = 8.04
MIN_STAGE_HR_BPM = 110.0
PRIMARY_HR_SPAN_BPM = 20.0
PRIMARY_MIN_STAGES = 3
PRIMARY_HR_CEILING = 0.85
RESTING_HR_MIN_BPM = 35.0
RESTING_HR_MAX_BPM = 110.0

N_OUTER_FOLDS = 5
MONTE_CARLO_SEED = 20261230
MONTE_CARLO_TRIALS = 50
MONTE_CARLO_SIGMAS = (0.0, 2.0, 4.0, 6.0)
MONTE_CARLO_OUTLIER_BPM = 10.0
HUBER_DELTA = 2.0
HUBER_MAX_ITER = 50
HUBER_TOL = 1e-9

EB_LAMBDA_GRID = (0.0, 10.0, 25.0, 50.0, 100.0, 200.0, 400.0, 800.0, 1600.0, 3200.0, 6400.0, 12800.0, 1e6)
RIDGE_ALPHA_GRID = (0.01, 0.1, 0.3, 1.0, 3.0, 10.0, 30.0, 100.0, 300.0, 1000.0)


# ---------------------------------------------------------------------------
# Download & XLSX helpers (stdlib only)
# ---------------------------------------------------------------------------


def fetch_and_verify_zenodo(cache_dir: Path) -> tuple[Path, dict[str, Any], str]:
    cache_dir.mkdir(parents=True, exist_ok=True)
    meta_path = cache_dir / "zenodo_10841412_metadata.json"

    if meta_path.exists():
        meta = json.loads(meta_path.read_text(encoding="utf-8"))
    else:
        with urllib.request.urlopen(ZENODO_RECORD_URL, timeout=60) as resp:
            meta = json.loads(resp.read().decode("utf-8"))
        meta_path.write_text(json.dumps(meta, indent=2), encoding="utf-8")

    file_entry = meta["files"][0]
    filename = file_entry["key"]
    expected_md5 = file_entry["checksum"].split(":", 1)[1]
    zip_path = cache_dir / filename

    def md5_of(path: Path) -> str:
        h = hashlib.md5()
        with path.open("rb") as f:
            for chunk in iter(lambda: f.read(1 << 20), b""):
                h.update(chunk)
        return h.hexdigest()

    if zip_path.exists():
        actual_md5 = md5_of(zip_path)
        if actual_md5 != expected_md5:
            print(
                f"Cached {filename} MD5 mismatch ({actual_md5} != {expected_md5}); re-downloading.",
                file=sys.stderr,
            )
            zip_path.unlink()

    if not zip_path.exists():
        print(f"Downloading {file_entry['links']['self']} -> {zip_path} ...")
        with urllib.request.urlopen(file_entry["links"]["self"], timeout=120) as resp:
            data = resp.read()
        actual_md5 = hashlib.md5(data).hexdigest()
        if actual_md5 != expected_md5:
            raise RuntimeError(
                f"Downloaded archive MD5 mismatch: {actual_md5} != {expected_md5}"
            )
        zip_path.write_bytes(data)
    else:
        actual_md5 = md5_of(zip_path)

    if actual_md5 != expected_md5:
        raise RuntimeError(f"Checksum verification failed for {zip_path}")

    return zip_path, meta, actual_md5


def xlsx_rows(wb_bytes: bytes, sheet_index: int = 1) -> list[dict[str, str]]:
    with zipfile.ZipFile(io.BytesIO(wb_bytes)) as a:
        if "xl/sharedStrings.xml" in a.namelist():
            shared = [
                "".join(elem.itertext())
                for elem in et.fromstring(a.read("xl/sharedStrings.xml"))
            ]
        else:
            shared = []
        target = f"xl/worksheets/sheet{sheet_index}.xml"
        if target not in a.namelist():
            return []
        root = et.fromstring(a.read(target))
        out: list[dict[str, str]] = []
        for row in root.findall(".//{*}row"):
            cells: dict[str, str] = {}
            for cell in row:
                v_text = cell.findtext("{*}v")
                if v_text is None:
                    continue
                col = cell.get("r", "").rstrip("0123456789")
                cells[col] = shared[int(v_text)] if cell.get("t") == "s" else v_text
            out.append(cells)
        return out


def to_float(value: Any) -> float | None:
    try:
        x = float(value)
        return x if math.isfinite(x) else None
    except (TypeError, ValueError):
        return None


# ---------------------------------------------------------------------------
# Pure-Python physiological equations & numerical solvers
# ---------------------------------------------------------------------------


def acsm_running_vo2(speed_kmh: float, incline_percent: float = 0.0) -> float:
    """ACSM gross running VO2 (mL/kg/min): 3.5 + 0.2*v + 0.9*v*g."""
    v_m_per_min = speed_kmh * 1000.0 / 60.0
    g = incline_percent / 100.0
    return 3.5 + 0.2 * v_m_per_min + 0.9 * v_m_per_min * g


def leger_mercier_vo2(speed_kmh: float) -> float:
    """Leger & Mercier (1984) flat running gross VO2 (mL/kg/min)."""
    return 2.209 + 3.1633 * speed_kmh


def di_prampero_vo2(speed_kmh: float) -> float:
    """di Prampero / Minetti flat running VO2 (mL/kg/min): 3.5 + 0.172*v_m_min."""
    v_m_per_min = speed_kmh * 1000.0 / 60.0
    return 3.5 + 0.172 * v_m_per_min


def tanaka_hrmax(age_years: float) -> float:
    return 208.0 - 0.7 * age_years


def gellish_hrmax(age_years: float) -> float:
    return 207.0 - 0.7 * age_years


def nes_hrmax(age_years: float) -> float:
    return 211.0 - 0.64 * age_years


def fox_hrmax(age_years: float) -> float:
    return 220.0 - age_years


def ols_simple(xs: list[float], ys: list[float]) -> tuple[float, float, float, float]:
    """Return (slope, intercept, r_squared, sxx) for simple OLS regression."""
    x_mean = st.mean(xs)
    y_mean = st.mean(ys)
    sxx = sum((x - x_mean) ** 2 for x in xs)
    sxy = sum((x - x_mean) * (y - y_mean) for x, y in zip(xs, ys))
    syy = sum((y - y_mean) ** 2 for y in ys)
    if sxx == 0.0:
        raise ValueError("Zero variance in predictor x")
    slope = sxy / sxx
    intercept = y_mean - slope * x_mean
    if syy == 0.0:
        r_squared = 1.0
    else:
        sse = sum((y - (slope * x + intercept)) ** 2 for x, y in zip(xs, ys))
        r_squared = max(0.0, min(1.0, 1.0 - sse / syy))
    return slope, intercept, r_squared, sxx


def wls_simple(xs: list[float], ys: list[float], ws: list[float]) -> tuple[float, float] | None:
    """Weighted simple linear regression returning (slope, intercept)."""
    w_sum = sum(ws)
    if w_sum <= 0.0:
        return None
    x_bar = sum(w * x for w, x in zip(ws, xs)) / w_sum
    y_bar = sum(w * y for w, y in zip(ws, ys)) / w_sum
    sxx = sum(w * (x - x_bar) ** 2 for w, x in zip(ws, xs))
    if sxx <= 1e-12:
        return None
    sxy = sum(w * (x - x_bar) * (y - y_bar) for w, x, y in zip(ws, xs, ys))
    slope = sxy / sxx
    intercept = y_bar - slope * x_bar
    return slope, intercept


def huber_irls_simple(
    xs: list[float],
    ys: list[float],
    *,
    delta: float = HUBER_DELTA,
    max_iter: int = HUBER_MAX_ITER,
    tol: float = HUBER_TOL,
) -> tuple[float, float, int]:
    """Iteratively Reweighted Least Squares (Huber loss) for y ~ slope*x + intercept."""
    slope, intercept, _, _ = ols_simple(xs, ys)
    iters = 0
    for it in range(1, max_iter + 1):
        iters = it
        ws = []
        for x, y in zip(xs, ys):
            resid = abs(y - (slope * x + intercept))
            ws.append(1.0 if resid <= delta else delta / resid)
        fit = wls_simple(xs, ys, ws)
        if fit is None:
            break
        new_slope, new_intercept = fit
        if abs(new_slope - slope) < tol and abs(new_intercept - intercept) < tol:
            slope, intercept = new_slope, new_intercept
            break
        slope, intercept = new_slope, new_intercept
    return slope, intercept, iters


def solve_linear_system(matrix: list[list[float]], rhs: list[float]) -> list[float] | None:
    """Gaussian elimination with partial pivoting."""
    n = len(rhs)
    aug = [row[:] + [rhs[i]] for i, row in enumerate(matrix)]
    for col in range(n):
        pivot = max(range(col, n), key=lambda r: abs(aug[r][col]))
        if abs(aug[pivot][col]) < 1e-12:
            return None
        aug[col], aug[pivot] = aug[pivot], aug[col]
        div = aug[col][col]
        for j in range(col, n + 1):
            aug[col][j] /= div
        for r in range(n):
            if r != col:
                factor = aug[r][col]
                for j in range(col, n + 1):
                    aug[r][j] -= factor * aug[col][j]
    return [aug[i][n] for i in range(n)]


def fit_ridge_standardized(
    x_rows: list[list[float]],
    y_vals: list[float],
    alpha: float,
) -> dict[str, Any]:
    """Closed-form Ridge regression with standardized predictors and unpenalized intercept."""
    n = len(x_rows)
    p = len(x_rows[0])
    y_mean = st.mean(y_vals)
    means = [st.mean(row[j] for row in x_rows) for j in range(p)]
    sds = []
    for j in range(p):
        col = [row[j] for row in x_rows]
        sd = st.pstdev(col)
        sds.append(sd if sd > 1e-12 else 1.0)

    z = [[(row[j] - means[j]) / sds[j] for j in range(p)] for row in x_rows]
    yc = [y - y_mean for y in y_vals]

    ztz = [
        [
            sum(z[i][j] * z[i][k] for i in range(n)) + (alpha if j == k else 0.0)
            for k in range(p)
        ]
        for j in range(p)
    ]
    zty = [sum(z[i][j] * yc[i] for i in range(n)) for j in range(p)]
    w_std = solve_linear_system(ztz, zty)
    if w_std is None:
        raise RuntimeError("Singular Ridge normal matrix")

    # Convert back to original feature scale for interpretation/deployment probe
    w_raw = [w_std[j] / sds[j] for j in range(p)]
    intercept_raw = y_mean - sum(w_raw[j] * means[j] for j in range(p))
    return {
        "y_mean": y_mean,
        "means": means,
        "sds": sds,
        "w_std": w_std,
        "w_raw": w_raw,
        "intercept_raw": intercept_raw,
        "alpha": alpha,
    }


def predict_ridge(model: dict[str, Any], x_rows: list[list[float]]) -> list[float]:
    means = model["means"]
    sds = model["sds"]
    w_std = model["w_std"]
    y_mean = model["y_mean"]
    return [
        y_mean + sum(((row[j] - means[j]) / sds[j]) * w_std[j] for j in range(len(w_std)))
        for row in x_rows
    ]


def linear_interpolate_or_fit(speeds: list[float], hrs: list[float], target_speed: float) -> tuple[float, bool]:
    """Interpolate HR at target_speed if bracketed; else extrapolate from submax OLS HR(speed)."""
    for i in range(len(speeds) - 1):
        s0, s1 = speeds[i], speeds[i + 1]
        if s0 <= target_speed <= s1 and s1 > s0:
            t = (target_speed - s0) / (s1 - s0)
            return hrs[i] + t * (hrs[i + 1] - hrs[i]), True
    slope, intercept, _, _ = ols_simple(speeds, hrs)
    return slope * target_speed + intercept, False


# ---------------------------------------------------------------------------
# Summary statistics & subject-grouped CV helpers
# ---------------------------------------------------------------------------


def error_summary(estimates: list[float], references: list[float]) -> dict[str, Any]:
    n = len(estimates)
    if n == 0:
        return {"n": 0}
    errors = [e - r for e, r in zip(estimates, references)]
    abs_errors = [abs(e) for e in errors]
    bias = st.mean(errors)
    mae = st.mean(abs_errors)
    mape = st.mean(abs(e - r) / r * 100.0 for e, r in zip(estimates, references))
    median_ae = st.median(abs_errors)
    sd_error = st.stdev(errors) if n > 1 else 0.0
    rmse = math.sqrt(st.mean(e * e for e in errors))
    loa_lo = bias - 1.96 * sd_error
    loa_hi = bias + 1.96 * sd_error
    within_5 = sum(1 for ae in abs_errors if ae <= 5.0)
    overest = sum(1 for e in errors if e > 0.0)
    if n > 1 and st.pstdev(estimates) > 1e-12 and st.pstdev(references) > 1e-12:
        r_val = st.correlation(estimates, references)
    else:
        r_val = 0.0
    return {
        "n": n,
        "mean_ref": round(st.mean(references), 3),
        "mean_est": round(st.mean(estimates), 3),
        "mean_bias": round(bias, 3),
        "mae": round(mae, 3),
        "mape_percent": round(mape, 3),
        "median_ae": round(median_ae, 3),
        "rmse": round(rmse, 3),
        "sd_error": round(sd_error, 3),
        "bland_altman_loa_lower": round(loa_lo, 3),
        "bland_altman_loa_upper": round(loa_hi, 3),
        "loa_width": round(loa_hi - loa_lo, 3),
        "within_5_count": within_5,
        "within_5_percent": round(within_5 / n * 100.0, 2),
        "overestimated_count": overest,
        "overestimated_percent": round(overest / n * 100.0, 2),
        "pearson_r": round(r_val, 4),
    }


def add_deltas(metrics: dict[str, Any], baseline: dict[str, Any]) -> dict[str, Any]:
    out = dict(metrics)
    if metrics.get("n", 0) > 0 and baseline.get("n", 0) > 0:
        out["delta_mae_vs_m1"] = round(metrics["mae"] - baseline["mae"], 3)
        out["delta_mape_vs_m1"] = round(metrics["mape_percent"] - baseline["mape_percent"], 3)
        out["delta_rmse_vs_m1"] = round(metrics["rmse"] - baseline["rmse"], 3)
        out["delta_loa_width_vs_m1"] = round(metrics["loa_width"] - baseline["loa_width"], 3)
    return out


def assign_subject_folds(items: list[dict[str, Any]], n_folds: int = N_OUTER_FOLDS) -> dict[str, int]:
    unique_subjects = sorted({it["subj_proxy"] for it in items})
    return {subj: idx % n_folds for idx, subj in enumerate(unique_subjects)}


def subject_averaged_metrics(
    items: list[dict[str, Any]],
    preds: list[float],
) -> dict[str, Any]:
    by_subj: dict[str, tuple[list[float], list[float]]] = collections.defaultdict(lambda: ([], []))
    for it, p in zip(items, preds):
        ests, refs = by_subj[it["subj_proxy"]]
        ests.append(p)
        refs.append(it["ref"])
    subj_ests = [st.mean(ests) for ests, _ in by_subj.values()]
    subj_refs = [st.mean(refs) for _, refs in by_subj.values()]
    return error_summary(subj_ests, subj_refs)


def fitness_tertile_metrics(
    items: list[dict[str, Any]],
    preds: list[float],
    q1: float,
    q2: float,
) -> dict[str, Any]:
    t1_e, t1_r = [], []
    t2_e, t2_r = [], []
    t3_e, t3_r = [], []
    for it, p in zip(items, preds):
        r = it["ref"]
        if r < q1:
            t1_e.append(p)
            t1_r.append(r)
        elif r < q2:
            t2_e.append(p)
            t2_r.append(r)
        else:
            t3_e.append(p)
            t3_r.append(r)
    return {
        "tertile_1_lowest": {"range_ml_kg_min": f"< {q1:.1f}", **error_summary(t1_e, t1_r)},
        "tertile_2_middle": {"range_ml_kg_min": f"{q1:.1f} to < {q2:.1f}", **error_summary(t2_e, t2_r)},
        "tertile_3_highest": {"range_ml_kg_min": f">= {q2:.1f}", **error_summary(t3_e, t3_r)},
    }


def fold_stability_summary(
    items: list[dict[str, Any]],
    preds: list[float],
    fold_of_subj: dict[str, int],
    n_folds: int = N_OUTER_FOLDS,
) -> dict[str, Any]:
    fold_maes = []
    fold_biases = []
    fold_ns = []
    for f in range(n_folds):
        fe = [p for it, p in zip(items, preds) if fold_of_subj[it["subj_proxy"]] == f]
        fr = [it["ref"] for it in items if fold_of_subj[it["subj_proxy"]] == f]
        errs = [e - r for e, r in zip(fe, fr)]
        fold_ns.append(len(fe))
        fold_maes.append(st.mean(abs(e) for e in errs))
        fold_biases.append(st.mean(errs))
    return {
        "fold_sizes": fold_ns,
        "fold_maes": [round(x, 3) for x in fold_maes],
        "fold_mae_mean": round(st.mean(fold_maes), 3),
        "fold_mae_sd": round(st.stdev(fold_maes), 3),
        "fold_bias_mean": round(st.mean(fold_biases), 3),
        "fold_bias_sd": round(st.stdev(fold_biases), 3),
    }


def package_model_result(
    model_id: str,
    name: str,
    family: str,
    inputs: list[str],
    items: list[dict[str, Any]],
    preds: list[float],
    fold_of_subj: dict[str, int],
    baseline_test: dict[str, Any],
    baseline_subj: dict[str, Any],
    q1: float,
    q2: float,
    extra: dict[str, Any] | None = None,
) -> dict[str, Any]:
    test_m = add_deltas(error_summary(preds, [it["ref"] for it in items]), baseline_test)
    subj_m = add_deltas(subject_averaged_metrics(items, preds), baseline_subj)
    out: dict[str, Any] = {
        "id": model_id,
        "name": name,
        "family": family,
        "inputs": inputs,
        "oof_test_level": test_m,
        "oof_subject_averaged": subj_m,
        "fold_stability": fold_stability_summary(items, preds, fold_of_subj),
        "fitness_tertiles_oof": fitness_tertile_metrics(items, preds, q1, q2),
    }
    if extra:
        out.update(extra)
    return out


# ---------------------------------------------------------------------------
# Dataset loading (strictly de-identified in memory; zero PII ever emitted)
# ---------------------------------------------------------------------------


def load_dublin_records(zip_path: Path) -> tuple[list[dict[str, Any]], set[str]]:
    records: list[dict[str, Any]] = []
    forbidden_filenames: set[str] = set()

    with zipfile.ZipFile(zip_path) as z:
        sm_rows = xlsx_rows(z.read("data/Data_Summary.xlsx"), 1)
        running_rows = [
            row for row in sm_rows[1:] if (row.get("D") or "").strip() == "Running"
        ]
        for r in running_rows:
            fname = r["B"]
            forbidden_filenames.add(fname)
            wb_bytes = z.read("data/" + fname)
            s2_all = xlsx_rows(wb_bytes, 2)
            s2_data = s2_all[1:] if len(s2_all) > 1 else []
            s3_rows = xlsx_rows(wb_bytes, 3)

            gender = (r.get("F") or "").strip().upper()
            dob_raw = (r.get("G") or "").strip()
            dob = to_float(r.get("G"))
            tdate = to_float(r.get("H"))
            age = (tdate - dob) / 365.2425 if (dob and tdate and dob > 0) else None
            ref_vo2max = to_float(r.get("J"))
            obs_hrmax = to_float(r.get("K"))

            height_raw = to_float(r.get("L"))
            weight_kg = to_float(r.get("M"))
            height_m = (
                (height_raw / 100.0 if height_raw > 3.0 else height_raw)
                if (height_raw is not None and height_raw > 0)
                else None
            )
            bmi = (
                weight_kg / (height_m * height_m)
                if (weight_kg is not None and weight_kg > 0 and height_m is not None and height_m > 0)
                else None
            )

            samples: list[tuple[float | None, float | None, float | None]] = []
            resting_hr_raw: float | None = None
            for row_idx, row in enumerate(s2_data):
                sp = to_float(row.get("A"))
                hr = to_float(row.get("B"))
                vo = to_float(row.get("C"))
                if row_idx == 0 and sp == 0.0 and hr is not None and hr > 0:
                    resting_hr_raw = hr
                samples.append((sp, hr, vo))

            resting_hr_qc = (
                resting_hr_raw
                if (
                    resting_hr_raw is not None
                    and RESTING_HR_MIN_BPM <= resting_hr_raw <= RESTING_HR_MAX_BPM
                )
                else None
            )

            subj_proxy = hashlib.sha256(f"{dob_raw}|{gender}".encode("utf-8")).hexdigest()[:16]
            subj_proxy_ht = (
                hashlib.sha256(
                    f"{dob_raw}|{gender}|{round(height_raw, 1)}".encode("utf-8")
                ).hexdigest()[:16]
                if (dob_raw and gender and height_raw is not None)
                else subj_proxy
            )

            records.append(
                {
                    "age": age,
                    "gender": gender,
                    "sex_male": 1.0 if gender == "M" else (0.0 if gender == "F" else None),
                    "height_m": height_m,
                    "weight_kg": weight_kg,
                    "bmi": bmi,
                    "ref_vo2max": ref_vo2max,
                    "obs_hrmax": obs_hrmax,
                    "resting_hr_raw": resting_hr_raw,
                    "resting_hr": resting_hr_qc,
                    "s3_first_b": to_float(s3_rows[0].get("B")) if s3_rows else None,
                    "samples": samples,
                    "subj_proxy": subj_proxy,
                    "subj_proxy_ht": subj_proxy_ht,
                }
            )
    return records, forbidden_filenames


# ---------------------------------------------------------------------------
# Cohort extraction
# ---------------------------------------------------------------------------


def extract_cohort(
    records: list[dict[str, Any]],
    *,
    min_stages: int = PRIMARY_MIN_STAGES,
    span_bpm: float = PRIMARY_HR_SPAN_BPM,
    hr_ceiling: float = PRIMARY_HR_CEILING,
    hrmax_fn: Callable[[float], float] = tanaka_hrmax,
    require_positive_ols_slope: bool = True,
) -> tuple[list[dict[str, Any]], dict[str, int]]:
    items: list[dict[str, Any]] = []
    excl: collections.Counter[str] = collections.Counter()

    for rec in records:
        ref = rec["ref_vo2max"]
        samples = [
            (s if s is not None else -1.0, h if h is not None else -1.0, o if o is not None else -1.0)
            for s, h, o in rec["samples"]
        ]
        valid_stage_speeds = {
            s for s, h, o in samples if 0.0 < s < 35.0 and 40.0 < h < 230.0 and o > 0.0
        }
        if ref is None or ref <= 0.0 or len(valid_stage_speeds) < 3:
            excl["invalid_ref_or_lt3_valid_stages"] += 1
            continue

        age = rec["age"]
        if age is None or not (10.0 < age < 90.0):
            excl["age_missing_or_out_of_range"] += 1
            continue
        if age < 18.0:
            excl["minor_under_18"] += 1
            continue

        s3_first_b = rec["s3_first_b"]
        if max(o for _, _, o in samples) > 1.1 * ref or s3_first_b is None or abs(s3_first_b - ref) > 0.1:
            excl["ref_qc_failed"] += 1
            continue

        target_hrmax = hrmax_fn(age)
        pts: list[tuple[float, float]] = []
        for s, h, _ in samples:
            if h > target_hrmax * hr_ceiling:
                break
            if s > ACSM_MIN_SPEED_KMH and h >= MIN_STAGE_HR_BPM:
                pts.append((s, h))

        if len(pts) < min_stages:
            excl["insufficient_stages"] += 1
            continue
        if any(s2 <= s1 for (s1, _), (s2, _) in zip(pts, pts[1:])):
            excl["non_monotonic_speed"] += 1
            continue

        xs = [h for _, h in pts]
        speeds = [s for s, _ in pts]
        ys_acsm = [acsm_running_vo2(s, 0.0) for s in speeds]
        hr_span = max(xs) - min(xs)
        if hr_span < span_bpm:
            excl["hr_span_below_min"] += 1
            continue
        if hr_span <= 0.0:
            excl["zero_hr_span"] += 1
            continue

        slope_acsm, intercept_acsm, r2_acsm, sxx = ols_simple(xs, ys_acsm)
        if require_positive_ols_slope and slope_acsm <= 0.0:
            excl["non_positive_slope"] += 1
            continue

        hr_at_12, hr_12_bracketed = linear_interpolate_or_fit(speeds, xs, 12.0)

        items.append(
            {
                "subj_proxy": rec["subj_proxy"],
                "subj_proxy_ht": rec["subj_proxy_ht"],
                "ref": ref,
                "obs_hrmax": rec["obs_hrmax"],
                "age": age,
                "sex_male": rec["sex_male"],
                "bmi": rec["bmi"],
                "resting_hr_raw": rec["resting_hr_raw"],
                "resting_hr": rec["resting_hr"],
                "pts": pts,
                "hrs": xs,
                "speeds": speeds,
                "vo2_acsm": ys_acsm,
                "vo2_leger": [leger_mercier_vo2(s) for s in speeds],
                "vo2_diprampero": [di_prampero_vo2(s) for s in speeds],
                "hr_span": hr_span,
                "sxx": sxx,
                "hr_mean": st.mean(xs),
                "vo2_acsm_mean": st.mean(ys_acsm),
                "vo2_leger_mean": st.mean(leger_mercier_vo2(s) for s in speeds),
                "slope_acsm": slope_acsm,
                "intercept_acsm": intercept_acsm,
                "r2_acsm": r2_acsm,
                "hr_at_12kmh": hr_at_12,
                "hr_12_bracketed": hr_12_bracketed,
                "hrmax_tanaka": tanaka_hrmax(age),
                "hrmax_gellish": gellish_hrmax(age),
                "hrmax_nes": nes_hrmax(age),
                "hrmax_fox": fox_hrmax(age),
            }
        )

    return items, dict(excl)


# ---------------------------------------------------------------------------
# Learned cross-validated estimators (strictly zero leakage!)
# ---------------------------------------------------------------------------


def fit_eb_hyperparams(
    train_items: list[dict[str, Any]],
    *,
    vo2_key: str = "vo2_acsm",
    slope_fn: Callable[[dict[str, Any]], float] | None = None,
) -> dict[str, float]:
    """Fit Empirical Bayes prior_slope and lambda strictly on training fold.

    lambda is chosen via inner subject-grouped 4-fold CV minimizing MSE.
    prior_slope is the unweighted mean positive slope in the training fold.
    """
    if slope_fn is None:
        slopes = [ols_simple(it["hrs"], it[vo2_key])[0] for it in train_items]
    else:
        slopes = [slope_fn(it) for it in train_items]
    pos_slopes = [b for b in slopes if b > 0.0]
    prior_slope = st.mean(pos_slopes) if pos_slopes else 0.40

    # Inner subject-grouped CV (4 folds) inside training fold
    inner_subjects = sorted({it["subj_proxy"] for it in train_items})
    inner_fold_of = {s: idx % 4 for idx, s in enumerate(inner_subjects)}

    best_lam = 0.0
    best_mse = float("inf")
    for lam in EB_LAMBDA_GRID:
        sq_errs = []
        for infold in range(4):
            in_tr = [it for it in train_items if inner_fold_of[it["subj_proxy"]] != infold]
            in_va = [it for it in train_items if inner_fold_of[it["subj_proxy"]] == infold]
            if not in_tr or not in_va:
                continue
            tr_slopes = [
                (slope_fn(it) if slope_fn else ols_simple(it["hrs"], it[vo2_key])[0])
                for it in in_tr
            ]
            tr_pos = [b for b in tr_slopes if b > 0.0]
            mu_b = st.mean(tr_pos) if tr_pos else prior_slope
            for it in in_va:
                b_raw = slope_fn(it) if slope_fn else ols_simple(it["hrs"], it[vo2_key])[0]
                sxx = it["sxx"]
                w = sxx / (sxx + lam) if (sxx + lam) > 0.0 else 0.0
                b_shrunk = w * b_raw + (1.0 - w) * mu_b
                y_mean = st.mean(it[vo2_key])
                pred = y_mean + b_shrunk * (it["hrmax_tanaka"] - it["hr_mean"])
                sq_errs.append((pred - it["ref"]) ** 2)
        if sq_errs:
            mse = st.mean(sq_errs)
            if mse < best_mse:
                best_mse = mse
                best_lam = lam

    return {"prior_slope": prior_slope, "lambda": best_lam}


def predict_eb(
    items: list[dict[str, Any]],
    params: dict[str, float],
    *,
    vo2_key: str = "vo2_acsm",
) -> list[float]:
    mu_b = params["prior_slope"]
    lam = params["lambda"]
    preds = []
    for it in items:
        b_raw, _, _, sxx = ols_simple(it["hrs"], it[vo2_key])
        w = sxx / (sxx + lam) if (sxx + lam) > 0.0 else 0.0
        b_shrunk = w * b_raw + (1.0 - w) * mu_b
        y_mean = st.mean(it[vo2_key])
        preds.append(y_mean + b_shrunk * (it["hrmax_tanaka"] - it["hr_mean"]))
    return preds


def run_cv_ridge(
    items: list[dict[str, Any]],
    fold_of_subj: dict[str, int],
    feature_names: list[str],
    feature_builder: Callable[[dict[str, Any], dict[str, float]], list[float]],
    n_folds: int = N_OUTER_FOLDS,
) -> tuple[list[float], dict[str, Any]]:
    """Nested subject-grouped CV Ridge regression with inner 4-fold alpha selection."""
    oof_preds = [0.0] * len(items)
    selected_alphas: list[float] = []
    fold_w_std: list[list[float]] = []
    fold_w_raw: list[list[float]] = []
    fold_intercepts: list[float] = []

    for f in range(n_folds):
        tr_idx = [i for i, it in enumerate(items) if fold_of_subj[it["subj_proxy"]] != f]
        va_idx = [i for i, it in enumerate(items) if fold_of_subj[it["subj_proxy"]] == f]
        tr_items = [items[i] for i in tr_idx]
        va_items = [items[i] for i in va_idx]

        # Strict train/val subject disjointness check
        tr_subjs = {it["subj_proxy"] for it in tr_items}
        va_subjs = {it["subj_proxy"] for it in va_items}
        assert tr_subjs.isdisjoint(va_subjs), "Data leakage detected in outer CV!"

        tr_rhrs = [it["resting_hr"] for it in tr_items if it["resting_hr"] is not None]
        impute_stats = {"resting_hr_median": st.median(tr_rhrs) if tr_rhrs else 70.0}

        x_tr = [feature_builder(it, impute_stats) for it in tr_items]
        y_tr = [it["ref"] for it in tr_items]
        x_va = [feature_builder(it, impute_stats) for it in va_items]

        # Inner 4-fold subject-grouped CV for alpha selection
        inner_subjs = sorted(tr_subjs)
        inner_fold_of = {s: idx % 4 for idx, s in enumerate(inner_subjs)}
        best_alpha = 1.0
        best_mse = float("inf")
        for alpha in RIDGE_ALPHA_GRID:
            sq_errs = []
            for inf in range(4):
                in_tr_x = [x_tr[k] for k, it in enumerate(tr_items) if inner_fold_of[it["subj_proxy"]] != inf]
                in_tr_y = [y_tr[k] for k, it in enumerate(tr_items) if inner_fold_of[it["subj_proxy"]] != inf]
                in_va_x = [x_tr[k] for k, it in enumerate(tr_items) if inner_fold_of[it["subj_proxy"]] == inf]
                in_va_y = [y_tr[k] for k, it in enumerate(tr_items) if inner_fold_of[it["subj_proxy"]] == inf]
                if not in_tr_x or not in_va_x:
                    continue
                rm = fit_ridge_standardized(in_tr_x, in_tr_y, alpha)
                in_preds = predict_ridge(rm, in_va_x)
                sq_errs.extend((p - y) ** 2 for p, y in zip(in_preds, in_va_y))
            mse = st.mean(sq_errs)
            if mse < best_mse:
                best_mse = mse
                best_alpha = alpha

        model = fit_ridge_standardized(x_tr, y_tr, best_alpha)
        va_preds = predict_ridge(model, x_va)
        for idx, p in zip(va_idx, va_preds):
            oof_preds[idx] = p
        selected_alphas.append(best_alpha)
        fold_w_std.append(model["w_std"])
        fold_w_raw.append(model["w_raw"])
        fold_intercepts.append(model["intercept_raw"])

    # Also compute full-cohort domain-shift probe model ONLY to illustrate overfitting risk
    all_rhrs = [it["resting_hr"] for it in items if it["resting_hr"] is not None]
    all_impute = {"resting_hr_median": st.median(all_rhrs) if all_rhrs else 70.0}
    x_all = [feature_builder(it, all_impute) for it in items]
    y_all = [it["ref"] for it in items]
    median_alpha = st.median(selected_alphas)
    probe_model = fit_ridge_standardized(x_all, y_all, median_alpha)

    meta = {
        "feature_names": feature_names,
        "selected_alphas_per_fold": selected_alphas,
        "median_alpha": median_alpha,
        "intercept_raw_mean": round(st.mean(fold_intercepts), 3),
        "intercept_raw_sd": round(st.stdev(fold_intercepts), 3),
        "coefficients_standardized": {
            fname: {
                "mean": round(st.mean(fw[j] for fw in fold_w_std), 3),
                "sd": round(st.stdev(fw[j] for fw in fold_w_std), 3),
            }
            for j, fname in enumerate(feature_names)
        },
        "coefficients_raw": {
            fname: {
                "mean": round(st.mean(fw[j] for fw in fold_w_raw), 4),
                "sd": round(st.stdev(fw[j] for fw in fold_w_raw), 4),
            }
            for j, fname in enumerate(feature_names)
        },
        "_probe_model": probe_model,
    }
    return oof_preds, meta


# ---------------------------------------------------------------------------
# Mechanistic error decomposition (diagnostic only)
# ---------------------------------------------------------------------------


def compute_mechanistic_diagnostics(
    records: list[dict[str, Any]],
    primary_items: list[dict[str, Any]],
) -> dict[str, Any]:
    # 1. Stage-level running VO2 cost vs measured gas exchange (all adult active stages)
    stage_errs: dict[str, list[float]] = {
        "acsm": [],
        "leger_mercier_1984": [],
        "di_prampero_minetti": [],
    }
    speeds, obs_vo2s = [], []
    for rec in records:
        age = rec["age"]
        if age is None or age < 18.0:
            continue
        for sp, hr, vo in rec["samples"]:
            if sp is not None and sp > ACSM_MIN_SPEED_KMH and hr is not None and hr >= MIN_STAGE_HR_BPM and vo is not None and vo > 0:
                speeds.append(sp)
                obs_vo2s.append(vo)
                stage_errs["acsm"].append(acsm_running_vo2(sp, 0.0) - vo)
                stage_errs["leger_mercier_1984"].append(leger_mercier_vo2(sp) - vo)
                stage_errs["di_prampero_minetti"].append(di_prampero_vo2(sp) - vo)

    sp_slope, sp_int, sp_r2, _ = ols_simple(speeds, obs_vo2s)
    stage_summary = {
        k: {
            "n_stages": len(v),
            "bias_ml_kg_min": round(st.mean(v), 3),
            "mae_ml_kg_min": round(st.mean(abs(e) for e in v), 3),
            "rmse_ml_kg_min": round(math.sqrt(st.mean(e * e for e in v)), 3),
        }
        for k, v in stage_errs.items()
    }

    # 2. HRmax formula check across all adult tests with valid observed HRmax
    hrmax_errs: dict[str, list[float]] = {
        "tanaka_208_0.7": [],
        "gellish_207_0.7": [],
        "nes_211_0.64": [],
        "fox_220_1.0": [],
    }
    for rec in records:
        age = rec["age"]
        obs = rec["obs_hrmax"]
        if age is not None and 18.0 <= age < 90.0 and obs is not None and obs > 100.0:
            hrmax_errs["tanaka_208_0.7"].append(tanaka_hrmax(age) - obs)
            hrmax_errs["gellish_207_0.7"].append(gellish_hrmax(age) - obs)
            hrmax_errs["nes_211_0.64"].append(nes_hrmax(age) - obs)
            hrmax_errs["fox_220_1.0"].append(fox_hrmax(age) - obs)

    hrmax_summary = {
        k: {
            "n_adults": len(v),
            "bias_bpm": round(st.mean(v), 2),
            "mae_bpm": round(st.mean(abs(e) for e in v), 2),
            "sd_bpm": round(st.stdev(v), 2),
            "rmse_bpm": round(math.sqrt(st.mean(e * e for e in v)), 2),
        }
        for k, v in hrmax_errs.items()
    }

    # 3. Resting HR QC summary on primary 141 cohort
    rhr_valid = [it["resting_hr"] for it in primary_items if it["resting_hr"] is not None]
    rhr_excluded = [it["resting_hr_raw"] for it in primary_items if it["resting_hr"] is None]
    return {
        "empirical_adult_stage_vo2_vs_speed": {
            "n_stages": len(speeds),
            "intercept_ml_kg_min": round(sp_int, 3),
            "slope_ml_kg_min_per_kmh": round(sp_slope, 3),
            "r_squared": round(sp_r2, 4),
        },
        "running_economy_stage_errors": stage_summary,
        "hrmax_formula_errors_vs_observed": hrmax_summary,
        "primary_cohort_resting_hr_qc": {
            "qc_bounds_bpm": [RESTING_HR_MIN_BPM, RESTING_HR_MAX_BPM],
            "n_valid": len(rhr_valid),
            "n_flagged_excluded": len(rhr_excluded),
            "mean_bpm": round(st.mean(rhr_valid), 2),
            "sd_bpm": round(st.stdev(rhr_valid), 2),
            "median_bpm": round(st.median(rhr_valid), 2),
            "min_bpm": round(min(rhr_valid), 1),
            "max_bpm": round(max(rhr_valid), 1),
        },
    }


# ---------------------------------------------------------------------------
# Monte Carlo optical wrist-HR noise robustness experiment
# ---------------------------------------------------------------------------


def run_monte_carlo_robustness(
    items: list[dict[str, Any]],
    fold_of_subj: dict[str, int],
    eb_params_per_fold: list[dict[str, float]],
    eb_leger_params_per_fold: list[dict[str, float]],
) -> dict[str, Any]:
    """Compare M1 (OLS), M4 (Huber delta=2.0), and M5 (Empirical Bayes) under
    synthetic Gaussian optical HR jitter (0, 2, 4, 6 bpm) with and without a
    single-stage +/-10 bpm cadence-lock outlier across 50 deterministic trials.
    """
    regimes = ("gaussian_only", "gaussian_plus_10bpm_outlier")
    algorithms = ("M1_ols_acsm", "M4_huber_acsm", "M5_eb_acsm", "M3a_ols_leger", "M3a_plus_M5_eb_leger")
    output: dict[str, Any] = {
        "seed": MONTE_CARLO_SEED,
        "n_trials": MONTE_CARLO_TRIALS,
        "n_tests_per_trial": len(items),
        "sigmas_bpm": list(MONTE_CARLO_SIGMAS),
        "outlier_magnitude_bpm": MONTE_CARLO_OUTLIER_BPM,
        "outlier_rule": "1 random eligible stage shifted by +10 or -10 bpm (p=0.5 each)",
        "stability_bounds_ml_kg_min": [10.0, 120.0],
        "regimes": {},
    }

    for regime in regimes:
        with_outlier = regime == "gaussian_plus_10bpm_outlier"
        output["regimes"][regime] = {}
        for sigma in MONTE_CARLO_SIGMAS:
            rng = random.Random(
                MONTE_CARLO_SEED + (1000 if with_outlier else 0) + int(sigma * 10)
            )
            # Track per-trial stats across all algorithms
            trial_stats: dict[str, dict[str, list[float]]] = {
                alg: {
                    "valid_mae": [],
                    "valid_median_ae": [],
                    "valid_p95_ae": [],
                    "capped_mae_120": [],
                    "within_5_pct": [],
                    "unstable_pct": [],
                }
                for alg in algorithms
            }
            n_trials_eff = 1 if (sigma == 0.0 and not with_outlier) else MONTE_CARLO_TRIALS

            for _ in range(n_trials_eff):
                per_alg_valid_ae: dict[str, list[float]] = {a: [] for a in algorithms}
                per_alg_capped_ae: dict[str, list[float]] = {a: [] for a in algorithms}
                per_alg_unstable: dict[str, int] = {a: 0 for a in algorithms}
                per_alg_w5: dict[str, int] = {a: 0 for a in algorithms}

                for it in items:
                    hrs_noisy = [h + rng.gauss(0.0, sigma) for h in it["hrs"]]
                    if with_outlier:
                        k = rng.randrange(len(hrs_noisy))
                        hrs_noisy[k] += MONTE_CARLO_OUTLIER_BPM if rng.random() < 0.5 else -MONTE_CARLO_OUTLIER_BPM

                    ref = it["ref"]
                    target_hr = it["hrmax_tanaka"]
                    ys_acsm = it["vo2_acsm"]
                    ys_leger = it["vo2_leger"]
                    fold = fold_of_subj[it["subj_proxy"]]
                    eb_p = eb_params_per_fold[fold]
                    eb_lp = eb_leger_params_per_fold[fold]

                    hr_mean_n = st.mean(hrs_noisy)
                    preds_map: dict[str, float | None] = {}

                    # M1: OLS (ACSM)
                    try:
                        b1, a1, _, sxx_n = ols_simple(hrs_noisy, ys_acsm)
                        preds_map["M1_ols_acsm"] = (b1 * target_hr + a1) if b1 > 0.0 else None
                    except ValueError:
                        b1, sxx_n = 0.0, 0.0
                        preds_map["M1_ols_acsm"] = None

                    # M4: Huber IRLS (ACSM)
                    try:
                        b4, a4, _ = huber_irls_simple(hrs_noisy, ys_acsm, delta=HUBER_DELTA)
                        preds_map["M4_huber_acsm"] = (b4 * target_hr + a4) if b4 > 0.0 else None
                    except ValueError:
                        preds_map["M4_huber_acsm"] = None

                    # M5: Empirical Bayes Shrinkage (ACSM, fold-trained prior & lambda)
                    if sxx_n > 0.0:
                        w = sxx_n / (sxx_n + eb_p["lambda"])
                        b5 = w * b1 + (1.0 - w) * eb_p["prior_slope"]
                        p5 = it["vo2_acsm_mean"] + b5 * (target_hr - hr_mean_n)
                        preds_map["M5_eb_acsm"] = p5 if b5 > 0.0 else None
                    else:
                        preds_map["M5_eb_acsm"] = None

                    # M3a: OLS (Leger)
                    try:
                        bl, al, _, sxx_ln = ols_simple(hrs_noisy, ys_leger)
                        preds_map["M3a_ols_leger"] = (bl * target_hr + al) if bl > 0.0 else None
                    except ValueError:
                        bl, sxx_ln = 0.0, 0.0
                        preds_map["M3a_ols_leger"] = None

                    # M3a + M5: Empirical Bayes Shrinkage (Leger)
                    if sxx_ln > 0.0:
                        wl = sxx_ln / (sxx_ln + eb_lp["lambda"])
                        b5l = wl * bl + (1.0 - wl) * eb_lp["prior_slope"]
                        p5l = it["vo2_leger_mean"] + b5l * (target_hr - hr_mean_n)
                        preds_map["M3a_plus_M5_eb_leger"] = p5l if b5l > 0.0 else None
                    else:
                        preds_map["M3a_plus_M5_eb_leger"] = None

                    for alg in algorithms:
                        est = preds_map[alg]
                        if est is None or not math.isfinite(est) or est < 10.0 or est > 120.0:
                            per_alg_unstable[alg] += 1
                            if est is not None and math.isfinite(est):
                                clamped = max(10.0, min(120.0, est))
                                per_alg_capped_ae[alg].append(abs(clamped - ref))
                            else:
                                # Assign worst-case capped error penalty only to capped diagnostic
                                per_alg_capped_ae[alg].append(abs(120.0 - ref))
                        else:
                            ae = abs(est - ref)
                            per_alg_valid_ae[alg].append(ae)
                            per_alg_capped_ae[alg].append(ae)
                            if ae <= 5.0:
                                per_alg_w5[alg] += 1

                n_tot = len(items)
                for alg in algorithms:
                    vaes = sorted(per_alg_valid_ae[alg])
                    if vaes:
                        p95_idx = min(len(vaes) - 1, int(0.95 * len(vaes)))
                        trial_stats[alg]["valid_mae"].append(st.mean(vaes))
                        trial_stats[alg]["valid_median_ae"].append(st.median(vaes))
                        trial_stats[alg]["valid_p95_ae"].append(vaes[p95_idx])
                    trial_stats[alg]["capped_mae_120"].append(st.mean(per_alg_capped_ae[alg]))
                    trial_stats[alg]["within_5_pct"].append(per_alg_w5[alg] / n_tot * 100.0)
                    trial_stats[alg]["unstable_pct"].append(per_alg_unstable[alg] / n_tot * 100.0)

            output["regimes"][regime][f"sigma_{int(sigma)}bpm"] = {
                alg: {
                    "valid_mae_mean": round(st.mean(trial_stats[alg]["valid_mae"]), 3),
                    "valid_mae_sd": round(st.stdev(trial_stats[alg]["valid_mae"]), 3) if len(trial_stats[alg]["valid_mae"]) > 1 else 0.0,
                    "valid_median_ae_mean": round(st.mean(trial_stats[alg]["valid_median_ae"]), 3),
                    "valid_p95_ae_mean": round(st.mean(trial_stats[alg]["valid_p95_ae"]), 3),
                    "capped_mae_mean": round(st.mean(trial_stats[alg]["capped_mae_120"]), 3),
                    "within_5_percent_of_all": round(st.mean(trial_stats[alg]["within_5_pct"]), 2),
                    "unstable_or_rejected_percent": round(st.mean(trial_stats[alg]["unstable_pct"]), 2),
                }
                for alg in algorithms
            }

    return output


# ---------------------------------------------------------------------------
# Broader cohort check (>=2 stages, >=3 stages no span gate, ceiling 0.90)
# ---------------------------------------------------------------------------


def run_broader_cohorts(records: list[dict[str, Any]]) -> dict[str, Any]:
    specs = [
        ("broad_ge2_stages_ce085", {"min_stages": 2, "span_bpm": 0.0, "hr_ceiling": 0.85, "require_positive_ols_slope": True}),
        ("broad_ge3_no_span_gate_ce085", {"min_stages": 3, "span_bpm": 0.0, "hr_ceiling": 0.85, "require_positive_ols_slope": True}),
        ("broad_ge3_span20_ce090", {"min_stages": 3, "span_bpm": 20.0, "hr_ceiling": 0.90, "require_positive_ols_slope": True}),
        ("broad_ge2_including_neg_slope_ce085", {"min_stages": 2, "span_bpm": 0.0, "hr_ceiling": 0.85, "require_positive_ols_slope": False}),
    ]
    out: dict[str, Any] = {}
    for label, kwargs in specs:
        items, excl = extract_cohort(records, **kwargs)
        folds = assign_subject_folds(items, N_OUTER_FOLDS)
        refs = [it["ref"] for it in items]

        # M1 (OLS ACSM) - for neg slope cohort, report only positive slope subset + count rescued by EB
        m1_preds = [
            it["slope_acsm"] * it["hrmax_tanaka"] + it["intercept_acsm"]
            for it in items
        ]
        m3a_preds = []
        for it in items:
            bl, al, _, _ = ols_simple(it["hrs"], it["vo2_leger"])
            m3a_preds.append(bl * it["hrmax_tanaka"] + al)

        # M5 (EB ACSM) strictly subject-grouped CV
        m5_preds = [0.0] * len(items)
        m5_lams = []
        m3a_m5_preds = [0.0] * len(items)
        m3a_m5_lams = []
        for f in range(N_OUTER_FOLDS):
            tr_idx = [i for i, it in enumerate(items) if folds[it["subj_proxy"]] != f]
            va_idx = [i for i, it in enumerate(items) if folds[it["subj_proxy"]] == f]
            tr_items = [items[i] for i in tr_idx]
            va_items = [items[i] for i in va_idx]
            ep = fit_eb_hyperparams(tr_items, vo2_key="vo2_acsm")
            m5_lams.append(ep["lambda"])
            for idx, p in zip(va_idx, predict_eb(va_items, ep, vo2_key="vo2_acsm")):
                m5_preds[idx] = p
            elp = fit_eb_hyperparams(tr_items, vo2_key="vo2_leger")
            m3a_m5_lams.append(elp["lambda"])
            for idx, p in zip(va_idx, predict_eb(va_items, elp, vo2_key="vo2_leger")):
                m3a_m5_preds[idx] = p

        valid_m1_idx = [i for i, it in enumerate(items) if it["slope_acsm"] > 0.0]
        m1_summary = error_summary([m1_preds[i] for i in valid_m1_idx], [refs[i] for i in valid_m1_idx])
        m3a_valid_idx = [
            i for i, it in enumerate(items)
            if ols_simple(it["hrs"], it["vo2_leger"])[0] > 0.0
        ]
        m3a_summary = error_summary([m3a_preds[i] for i in m3a_valid_idx], [refs[i] for i in m3a_valid_idx])

        m5_summary = error_summary(m5_preds, refs)
        m3a_m5_summary = error_summary(m3a_m5_preds, refs)
        # Also evaluate M5 on identical valid_m1_idx when cohort includes non-positive slopes
        entry: dict[str, Any] = {
            "n_tests": len(items),
            "n_unique_subjects": len(folds),
            "exclusions": excl,
            "M1_ols_acsm": m1_summary,
            "M3a_ols_leger": m3a_summary,
            "M5_eb_acsm_oof": {**m5_summary, "selected_lambdas": m5_lams},
            "M3a_plus_M5_eb_leger_oof": {**m3a_m5_summary, "selected_lambdas": m3a_m5_lams},
        }
        if not kwargs["require_positive_ols_slope"]:
            entry["n_non_positive_raw_ols_slope"] = len(items) - len(valid_m1_idx)
            entry["M5_eb_acsm_oof_on_valid_ols_subset"] = error_summary(
                [m5_preds[i] for i in valid_m1_idx], [refs[i] for i in valid_m1_idx]
            )
            entry["M3a_plus_M5_eb_leger_oof_on_valid_ols_subset"] = error_summary(
                [m3a_m5_preds[i] for i in valid_m1_idx], [refs[i] for i in valid_m1_idx]
            )
        out[label] = entry
    return out


# ---------------------------------------------------------------------------
# Privacy assertion (zero filenames, hashes, or raw participant records)
# ---------------------------------------------------------------------------


def assert_no_pii_or_filenames(payload: dict[str, Any], forbidden_filenames: set[str], items: list[dict[str, Any]]) -> None:
    serialized = json.dumps(payload)
    for fname in forbidden_filenames:
        if fname in serialized:
            raise RuntimeError(f"Privacy check failed: workbook filename leaked into JSON output!")
    for it in items:
        if it["subj_proxy"] in serialized or it["subj_proxy_ht"] in serialized:
            raise RuntimeError("Privacy check failed: subject proxy hash leaked into JSON output!")
    if ".xlsx" in serialized:
        raise RuntimeError("Privacy check failed: '.xlsx' substring detected in JSON output!")


# ---------------------------------------------------------------------------
# Main study runner
# ---------------------------------------------------------------------------


def main() -> int:
    zip_path, meta, actual_md5 = fetch_and_verify_zenodo(CACHE_DIR)
    print(f"Verified archive: {zip_path.name} (MD5: {actual_md5})")

    records, forbidden_filenames = load_dublin_records(zip_path)
    primary_items, primary_excl = extract_cohort(records)
    fold_of_subj = assign_subject_folds(primary_items, N_OUTER_FOLDS)

    # Sanity verification of baseline reproduction
    assert len(primary_items) == 141, f"Expected 141 primary tests, got {len(primary_items)}"
    assert len(fold_of_subj) == 100, f"Expected 100 unique proxy subjects, got {len(fold_of_subj)}"

    # Exact baseline tertile cutoffs (matching evaluate_dublin.py)
    sorted_refs = sorted(it["ref"] for it in primary_items)
    n_a = len(sorted_refs)
    q1 = sorted_refs[n_a // 3]
    q2 = sorted_refs[(2 * n_a) // 3]

    # Precompute M1 predictions & baseline summaries
    m1_preds = [
        it["slope_acsm"] * it["hrmax_tanaka"] + it["intercept_acsm"]
        for it in primary_items
    ]
    baseline_test = error_summary(m1_preds, [it["ref"] for it in primary_items])
    baseline_subj = subject_averaged_metrics(primary_items, m1_preds)

    # Verify exact match with dublin_benchmark_summary.json baseline
    assert abs(baseline_test["mae"] - 5.334) < 0.002, f"Baseline MAE drift: {baseline_test['mae']}"
    assert abs(baseline_test["mape_percent"] - 8.202) < 0.002, f"Baseline MAPE drift: {baseline_test['mape_percent']}"

    diagnostics = compute_mechanistic_diagnostics(records, primary_items)
    models: dict[str, Any] = {}

    # M1: Baseline ACSM + OLS + Tanaka
    models["M1_baseline_acsm_ols_tanaka"] = package_model_result(
        "M1_baseline_acsm_ols_tanaka",
        "ACSM (3.5 + 0.2v) + OLS + Tanaka (208 - 0.7*age)",
        "mechanistic_baseline",
        ["speed", "submax_hr", "age"],
        primary_items,
        m1_preds,
        fold_of_subj,
        baseline_test,
        baseline_subj,
        q1,
        q2,
    )

    # M2: HRmax Formula Sensitivity (same n=141 stages, swap extrapolation target)
    m2a_preds = [
        it["slope_acsm"] * it["hrmax_gellish"] + it["intercept_acsm"]
        for it in primary_items
    ]
    m2b_preds = [
        it["slope_acsm"] * it["hrmax_nes"] + it["intercept_acsm"]
        for it in primary_items
    ]
    models["M2a_acsm_ols_gellish"] = package_model_result(
        "M2a_acsm_ols_gellish",
        "ACSM + OLS + Gellish (207 - 0.7*age) [same n=141 stages]",
        "mechanistic_hrmax_swap",
        ["speed", "submax_hr", "age"],
        primary_items,
        m2a_preds,
        fold_of_subj,
        baseline_test,
        baseline_subj,
        q1,
        q2,
    )
    models["M2b_acsm_ols_nes"] = package_model_result(
        "M2b_acsm_ols_nes",
        "ACSM + OLS + Nes (211 - 0.64*age) [same n=141 stages]",
        "mechanistic_hrmax_swap",
        ["speed", "submax_hr", "age"],
        primary_items,
        m2b_preds,
        fold_of_subj,
        baseline_test,
        baseline_subj,
        q1,
        q2,
    )

    # Also report own-cohort eligibility when Gellish / Nes set the 85% ceiling
    m2_own_cohort = {}
    for label, fn in (("gellish_own_cohort", gellish_hrmax), ("nes_own_cohort", nes_hrmax)):
        own_items, own_excl = extract_cohort(records, hrmax_fn=fn)
        own_preds = [it["slope_acsm"] * fn(it["age"]) + it["intercept_acsm"] for it in own_items]
        m2_own_cohort[label] = {
            "exclusions": own_excl,
            "metrics": error_summary(own_preds, [it["ref"] for it in own_items]),
        }

    # M3: Running Economy Equation Swap
    m3a_preds = []
    for it in primary_items:
        b, a, _, _ = ols_simple(it["hrs"], it["vo2_leger"])
        m3a_preds.append(b * it["hrmax_tanaka"] + a)
    models["M3a_leger_mercier_ols_tanaka"] = package_model_result(
        "M3a_leger_mercier_ols_tanaka",
        "Leger & Mercier (1984: 2.209 + 3.1633*v_kmh) + OLS + Tanaka",
        "mechanistic_economy_swap",
        ["speed", "submax_hr", "age"],
        primary_items,
        m3a_preds,
        fold_of_subj,
        baseline_test,
        baseline_subj,
        q1,
        q2,
    )

    m3b_preds = []
    for it in primary_items:
        b, a, _, _ = ols_simple(it["hrs"], it["vo2_diprampero"])
        m3b_preds.append(b * it["hrmax_tanaka"] + a)
    models["M3b_diprampero_minetti_ols_tanaka"] = package_model_result(
        "M3b_diprampero_minetti_ols_tanaka",
        "di Prampero/Minetti (3.5 + 0.172*v_m_min) + OLS + Tanaka",
        "mechanistic_economy_swap",
        ["speed", "submax_hr", "age"],
        primary_items,
        m3b_preds,
        fold_of_subj,
        baseline_test,
        baseline_subj,
        q1,
        q2,
    )

    # M4: Huber / IRLS Robust Multi-Stage Regression (ACSM, delta=2.0)
    m4_preds = []
    m4_iters = []
    for it in primary_items:
        b, a, n_it = huber_irls_simple(it["hrs"], it["vo2_acsm"], delta=HUBER_DELTA)
        m4_preds.append(b * it["hrmax_tanaka"] + a)
        m4_iters.append(n_it)
    models["M4_huber_irls_acsm_tanaka"] = package_model_result(
        "M4_huber_irls_acsm_tanaka",
        "ACSM + Huber IRLS (delta=2.0 mL/kg/min) + Tanaka",
        "mechanistic_robust_regression",
        ["speed", "submax_hr", "age"],
        primary_items,
        m4_preds,
        fold_of_subj,
        baseline_test,
        baseline_subj,
        q1,
        q2,
        extra={"huber_delta": HUBER_DELTA, "mean_iterations": round(st.mean(m4_iters), 2)},
    )

    # M5: Empirical Bayes / Sloped-Prior Shrinkage (ACSM, nested subject-grouped CV)
    m5_preds = [0.0] * len(primary_items)
    eb_params_per_fold: list[dict[str, float]] = []
    for f in range(N_OUTER_FOLDS):
        tr_idx = [i for i, it in enumerate(primary_items) if fold_of_subj[it["subj_proxy"]] != f]
        va_idx = [i for i, it in enumerate(primary_items) if fold_of_subj[it["subj_proxy"]] == f]
        tr_items = [primary_items[i] for i in tr_idx]
        va_items = [primary_items[i] for i in va_idx]
        assert {it["subj_proxy"] for it in tr_items}.isdisjoint({it["subj_proxy"] for it in va_items})
        params = fit_eb_hyperparams(tr_items, vo2_key="vo2_acsm")
        eb_params_per_fold.append(params)
        for idx, p in zip(va_idx, predict_eb(va_items, params, vo2_key="vo2_acsm")):
            m5_preds[idx] = p

    models["M5_empirical_bayes_acsm_tanaka"] = package_model_result(
        "M5_empirical_bayes_acsm_tanaka",
        "ACSM + Empirical Bayes Slope Shrinkage + Tanaka (nested subject-grouped CV)",
        "hybrid_empirical_bayes",
        ["speed", "submax_hr", "age"],
        primary_items,
        m5_preds,
        fold_of_subj,
        baseline_test,
        baseline_subj,
        q1,
        q2,
        extra={
            "prior_slope_per_fold": [round(p["prior_slope"], 4) for p in eb_params_per_fold],
            "lambda_per_fold": [p["lambda"] for p in eb_params_per_fold],
            "mean_prior_slope": round(st.mean(p["prior_slope"] for p in eb_params_per_fold), 4),
            "median_lambda": st.median(p["lambda"] for p in eb_params_per_fold),
            "mean_shrinkage_weight_sxx_over_sxx_plus_lam": round(
                st.mean(
                    it["sxx"] / (it["sxx"] + eb_params_per_fold[fold_of_subj[it["subj_proxy"]]]["lambda"])
                    for it in primary_items
                ),
                3,
            ),
        },
    )

    # M6: Resting HR Reserve / Karvonen (%HRR = %VO2R) Models
    # Note: Unconstrained OLS on %HRR is algebraically identical to OLS on HR!
    # The physiologically distinct Karvonen model anchors VO2R = 0 at HRR = 0: (RHR, 3.5 mL/kg/min).
    m6_valid_idx = [i for i, it in enumerate(primary_items) if it["resting_hr"] is not None]
    m6_items = [primary_items[i] for i in m6_valid_idx]
    m6_folds = assign_subject_folds(m6_items, N_OUTER_FOLDS)
    m6_base_test = error_summary([m1_preds[i] for i in m6_valid_idx], [it["ref"] for it in m6_items])
    m6_base_subj = subject_averaged_metrics(m6_items, [m1_preds[i] for i in m6_valid_idx])

    m6a_last_preds = []
    m6a_anchored_preds = []
    m6a_unconstrained_hrr_preds = []
    for it in m6_items:
        rhr = it["resting_hr"]
        hrmax = it["hrmax_tanaka"]
        hrr_max = hrmax - rhr
        # Unconstrained OLS on %HRR (algebraic invariance verification vs M1)
        hrrs = [(h - rhr) / hrr_max for h in it["hrs"]]
        bh, ah, _, _ = ols_simple(hrrs, it["vo2_acsm"])
        m6a_unconstrained_hrr_preds.append(bh * 1.0 + ah)
        # Single-stage Karvonen %HRR = %VO2R at highest eligible submax stage
        h_last = it["hrs"][-1]
        v_last = it["vo2_acsm"][-1]
        pct_hrr_last = (h_last - rhr) / hrr_max
        m6a_last_preds.append(3.5 + (v_last - 3.5) / pct_hrr_last)
        # Multi-stage zero-intercept anchored OLS: VO2 - 3.5 = k * %HRR -> VO2max = 3.5 + k
        vo2r = [v - 3.5 for v in it["vo2_acsm"]]
        denom = sum(p * p for p in hrrs)
        k_slope = sum(p * vr for p, vr in zip(hrrs, vo2r)) / denom
        m6a_anchored_preds.append(3.5 + k_slope)

    max_hrr_invariance_diff = max(
        abs(p - m1_preds[idx]) for p, idx in zip(m6a_unconstrained_hrr_preds, m6_valid_idx)
    )

    models["M6a_karvonen_hrr_last_stage"] = package_model_result(
        "M6a_karvonen_hrr_last_stage",
        "Pure Karvonen %HRR = %VO2R (single highest submax stage, QC'd resting HR)",
        "mechanistic_resting_hr",
        ["speed", "submax_hr", "resting_hr", "age"],
        m6_items,
        m6a_last_preds,
        m6_folds,
        m6_base_test,
        m6_base_subj,
        q1,
        q2,
        extra={
            "n_excluded_resting_hr_qc": len(primary_items) - len(m6_items),
            "baseline_mae_on_identical_subset": m6_base_test["mae"],
            "unconstrained_hrr_ols_max_diff_vs_m1": round(max_hrr_invariance_diff, 12),
        },
    )
    models["M6a_karvonen_hrr_anchored_ols"] = package_model_result(
        "M6a_karvonen_hrr_anchored_ols",
        "Multi-stage Karvonen %HRR = %VO2R (anchored through resting HR, 3.5 mL/kg/min)",
        "mechanistic_resting_hr",
        ["speed", "submax_hr", "resting_hr", "age"],
        m6_items,
        m6a_anchored_preds,
        m6_folds,
        m6_base_test,
        m6_base_subj,
        q1,
        q2,
        extra={
            "n_excluded_resting_hr_qc": len(primary_items) - len(m6_items),
            "baseline_mae_on_identical_subset": m6_base_test["mae"],
        },
    )

    # M6b: Does adding resting_hr to M1 improve cross-validated Ridge accuracy?
    m6b_m1_only_preds, m6b_m1_only_meta = run_cv_ridge(
        m6_items,
        m6_folds,
        ["m1_acsm_extrap"],
        lambda it, imp: [it["slope_acsm"] * it["hrmax_tanaka"] + it["intercept_acsm"]],
    )
    m6b_plus_rhr_preds, m6b_plus_rhr_meta = run_cv_ridge(
        m6_items,
        m6_folds,
        ["m1_acsm_extrap", "resting_hr"],
        lambda it, imp: [
            it["slope_acsm"] * it["hrmax_tanaka"] + it["intercept_acsm"],
            it["resting_hr"],
        ],
    )
    m6b_m1_only_meta.pop("_probe_model")
    m6b_plus_rhr_meta.pop("_probe_model")

    models["M6b_m1_plus_resting_hr_ridge"] = package_model_result(
        "M6b_m1_plus_resting_hr_ridge",
        "Ridge(M1_acsm_extrap, resting_hr) [nested subject-grouped CV]",
        "learned_ridge_ablation",
        ["speed", "submax_hr", "resting_hr", "age"],
        m6_items,
        m6b_plus_rhr_preds,
        m6_folds,
        m6_base_test,
        m6_base_subj,
        q1,
        q2,
        extra={
            "m1_only_ridge_control_mae": error_summary(m6b_m1_only_preds, [it["ref"] for it in m6_items])["mae"],
            "delta_mae_adding_resting_hr_over_m1_ridge": round(
                error_summary(m6b_plus_rhr_preds, [it["ref"] for it in m6_items])["mae"]
                - error_summary(m6b_m1_only_preds, [it["ref"] for it in m6_items])["mae"],
                3,
            ),
            "ridge_details": m6b_plus_rhr_meta,
        },
    )

    # M7: Interpretable Ridge-Calibrated Submaximal Models (Subject-Grouped CV)
    # Control: 1-feature Ridge on M1 alone (tests pure elite-mean shrinkage/intercept shift!)
    m7_ctrl_preds, m7_ctrl_meta = run_cv_ridge(
        primary_items,
        fold_of_subj,
        ["m1_acsm_extrap"],
        lambda it, imp: [it["slope_acsm"] * it["hrmax_tanaka"] + it["intercept_acsm"]],
    )
    ctrl_probe = m7_ctrl_meta.pop("_probe_model")
    models["M7_control_m1_only_ridge"] = package_model_result(
        "M7_control_m1_only_ridge",
        "Control: 1-feature Ridge(M1_acsm_extrap) [isolates elite-mean intercept shrinkage]",
        "learned_ridge_control",
        ["speed", "submax_hr", "age"],
        primary_items,
        m7_ctrl_preds,
        fold_of_subj,
        baseline_test,
        baseline_subj,
        q1,
        q2,
        extra={"ridge_details": m7_ctrl_meta},
    )

    # M7a: Minimal Watch + Treadmill (no anthropometrics)
    m7a_features = ["m1_acsm_extrap", "submax_slope", "hr_at_12kmh", "age"]
    m7a_preds, m7a_meta = run_cv_ridge(
        primary_items,
        fold_of_subj,
        m7a_features,
        lambda it, imp: [
            it["slope_acsm"] * it["hrmax_tanaka"] + it["intercept_acsm"],
            it["slope_acsm"],
            it["hr_at_12kmh"],
            it["age"],
        ],
    )
    m7a_probe = m7a_meta.pop("_probe_model")
    n_hr12_bracketed = sum(1 for it in primary_items if it["hr_12_bracketed"])
    models["M7a_ridge_minimal_watch_treadmill"] = package_model_result(
        "M7a_ridge_minimal_watch_treadmill",
        "Ridge: [M1_acsm_extrap, submax_slope, hr_at_12kmh, age] (nested subject-grouped CV)",
        "learned_ridge",
        ["speed", "submax_hr", "age"],
        primary_items,
        m7a_preds,
        fold_of_subj,
        baseline_test,
        baseline_subj,
        q1,
        q2,
        extra={
            "hr_at_12kmh_bracketed_count": n_hr12_bracketed,
            "hr_at_12kmh_submax_extrapolated_count": len(primary_items) - n_hr12_bracketed,
            "ridge_details": m7a_meta,
        },
    )

    # M7b: Full Apple Health Profile (adds optional resting_hr, sex, bmi)
    m7b_features = ["m1_acsm_extrap", "submax_slope", "hr_at_12kmh", "age", "resting_hr", "sex_male", "bmi"]
    m7b_preds, m7b_meta = run_cv_ridge(
        primary_items,
        fold_of_subj,
        m7b_features,
        lambda it, imp: [
            it["slope_acsm"] * it["hrmax_tanaka"] + it["intercept_acsm"],
            it["slope_acsm"],
            it["hr_at_12kmh"],
            it["age"],
            it["resting_hr"] if it["resting_hr"] is not None else imp["resting_hr_median"],
            it["sex_male"] if it["sex_male"] is not None else 0.5,
            it["bmi"] if it["bmi"] is not None else 21.5,
        ],
    )
    m7b_probe = m7b_meta.pop("_probe_model")
    models["M7b_ridge_full_apple_health"] = package_model_result(
        "M7b_ridge_full_apple_health",
        "Ridge: [M1, slope, hr_at_12kmh, age, resting_hr, sex, bmi] (nested subject-grouped CV)",
        "learned_ridge",
        ["speed", "submax_hr", "resting_hr", "age", "sex", "bmi"],
        primary_items,
        m7b_preds,
        fold_of_subj,
        baseline_test,
        baseline_subj,
        q1,
        q2,
        extra={
            "n_resting_hr_imputed_with_train_median": sum(1 for it in primary_items if it["resting_hr"] is None),
            "ridge_details": m7b_meta,
        },
    )

    # Bonus Secondary Exploration (clearly marked): Leger + Huber / Leger + Empirical Bayes / Leger + Nes
    m3a_m4_preds = []
    for it in primary_items:
        bl, al, _ = huber_irls_simple(it["hrs"], it["vo2_leger"], delta=HUBER_DELTA)
        m3a_m4_preds.append(bl * it["hrmax_tanaka"] + al)
    m3a_m5_preds = [0.0] * len(primary_items)
    eb_leger_params_per_fold: list[dict[str, float]] = []
    for f in range(N_OUTER_FOLDS):
        tr_idx = [i for i, it in enumerate(primary_items) if fold_of_subj[it["subj_proxy"]] != f]
        va_idx = [i for i, it in enumerate(primary_items) if fold_of_subj[it["subj_proxy"]] == f]
        tr_items = [primary_items[i] for i in tr_idx]
        va_items = [primary_items[i] for i in va_idx]
        params_l = fit_eb_hyperparams(tr_items, vo2_key="vo2_leger")
        eb_leger_params_per_fold.append(params_l)
        for idx, p in zip(va_idx, predict_eb(va_items, params_l, vo2_key="vo2_leger")):
            m3a_m5_preds[idx] = p
    m3a_m2b_preds = []
    for it in primary_items:
        bl, al, _, _ = ols_simple(it["hrs"], it["vo2_leger"])
        m3a_m2b_preds.append(bl * it["hrmax_nes"] + al)

    secondary_combos = {
        "S1_leger_plus_huber_tanaka": package_model_result(
            "S1_leger_plus_huber_tanaka",
            "Leger & Mercier (1984) + Huber IRLS (delta=2.0) + Tanaka",
            "secondary_mechanistic_combo",
            ["speed", "submax_hr", "age"],
            primary_items,
            m3a_m4_preds,
            fold_of_subj,
            baseline_test,
            baseline_subj,
            q1,
            q2,
        ),
        "S2_leger_plus_empirical_bayes_tanaka": package_model_result(
            "S2_leger_plus_empirical_bayes_tanaka",
            "Leger & Mercier (1984) + Empirical Bayes Slope Shrinkage + Tanaka",
            "secondary_hybrid_combo",
            ["speed", "submax_hr", "age"],
            primary_items,
            m3a_m5_preds,
            fold_of_subj,
            baseline_test,
            baseline_subj,
            q1,
            q2,
            extra={
                "prior_slope_per_fold": [round(p["prior_slope"], 4) for p in eb_leger_params_per_fold],
                "lambda_per_fold": [p["lambda"] for p in eb_leger_params_per_fold],
                "median_lambda": st.median(p["lambda"] for p in eb_leger_params_per_fold),
            },
        ),
        "S3_leger_plus_nes_hrmax": package_model_result(
            "S3_leger_plus_nes_hrmax",
            "Leger & Mercier (1984) + OLS + Nes (211 - 0.64*age) [same n=141 stages]",
            "secondary_mechanistic_combo",
            ["speed", "submax_hr", "age"],
            primary_items,
            m3a_m2b_preds,
            fold_of_subj,
            baseline_test,
            baseline_subj,
            q1,
            q2,
        ),
    }

    # Synthetic domain-shift probe: what do learned Ridge models predict for recreational runners?
    # Strictly synthetic phenotypes (zero participant data).
    domain_shift_probes = []
    synthetic_profiles = [
        ("recreational_beginner_vo2_38", 38.0, 0.25, 165.0, 35.0, 72.0, 0.0, 26.0),
        ("recreational_novice_vo2_45", 45.0, 0.30, 155.0, 32.0, 68.0, 1.0, 24.5),
        ("trained_amateur_vo2_55", 55.0, 0.38, 142.0, 30.0, 62.0, 1.0, 22.5),
        ("dublin_mean_trained_vo2_67", 67.0, 0.45, 132.0, 29.0, 56.0, 1.0, 21.2),
    ]
    for label, m1_v, slp, hr12, age_v, rhr_v, sex_v, bmi_v in synthetic_profiles:
        p_ctrl = predict_ridge(ctrl_probe, [[m1_v]])[0]
        p_m7a = predict_ridge(m7a_probe, [[m1_v, slp, hr12, age_v]])[0]
        p_m7b = predict_ridge(m7b_probe, [[m1_v, slp, hr12, age_v, rhr_v, sex_v, bmi_v]])[0]
        domain_shift_probes.append(
            {
                "synthetic_profile": label,
                "mechanistic_m1_vo2": m1_v,
                "ridge_control_m1_only": round(p_ctrl, 2),
                "ridge_m7a_minimal": round(p_m7a, 2),
                "ridge_m7b_full": round(p_m7b, 2),
                "m7a_inflation_vs_m1": round(p_m7a - m1_v, 2),
                "m7b_inflation_vs_m1": round(p_m7b - m1_v, 2),
            }
        )

    # Monte Carlo optical wrist-HR robustness experiment
    monte_carlo = run_monte_carlo_robustness(
        primary_items, fold_of_subj, eb_params_per_fold, eb_leger_params_per_fold
    )

    # Broader cohorts check
    broader_cohorts = run_broader_cohorts(records)

    # Rank primary models by subject-grouped OOF MAE
    ranking_primary = sorted(
        (
            {
                "id": k,
                "oof_test_mae": v["oof_test_level"]["mae"],
                "oof_test_mape": v["oof_test_level"]["mape_percent"],
                "oof_test_loa_width": v["oof_test_level"]["loa_width"],
                "oof_subj_mae": v["oof_subject_averaged"]["mae"],
                "n": v["oof_test_level"]["n"],
            }
            for k, v in models.items()
        ),
        key=lambda x: x["oof_test_mae"],
    )

    payload: dict[str, Any] = {
        "schema_version": "1.0.0",
        "generated_utc": datetime.datetime.now(datetime.timezone.utc).strftime(
            "%Y-%m-%dT%H:%M:%SZ"
        ),
        "dataset": {
            "doi": ZENODO_DOI,
            "license": meta["metadata"]["license"]["id"],
            "archive_md5": actual_md5,
            "data_governance": (
                "Aggregate metrics and synthetic domain-shift probe vectors ONLY. "
                "Zero raw participant records, filenames, hashes, or PII."
            ),
        },
        "cv_protocol": {
            "method": "deterministic subject-grouped 5-fold cross-validation",
            "subject_key": "de-identified in-memory SHA-256 proxy of (DOB, stripped gender)",
            "fold_assignment": "sorted unique subject keys modulo 5",
            "n_primary_tests": len(primary_items),
            "n_unique_subjects_primary": len(fold_of_subj),
            "primary_exclusions": primary_excl,
            "baseline_tertile_cutoffs_ml_kg_min": [round(q1, 2), round(q2, 2)],
            "inner_cv_hyperparam_tuning": "4-fold subject-grouped CV strictly inside each outer training fold",
            "leakage_assertions_passed": True,
        },
        "mechanistic_diagnostics": diagnostics,
        "models_primary_comparison": models,
        "m2_hrmax_own_cohort_sensitivity": m2_own_cohort,
        "secondary_mechanistic_and_hybrid_combos": secondary_combos,
        "primary_ranking_by_oof_test_mae": ranking_primary,
        "domain_shift_audit_synthetic_probes": {
            "warning": (
                "Dublin cohort mean reference VO2max is 65.7 mL/kg/min (trained/elite runners). "
                "Learned Ridge models shrink predictions strongly toward ~65.7 mL/kg/min, "
                "creating large upward bias on recreational runners (VO2max 38-50 mL/kg/min)."
            ),
            "probes": domain_shift_probes,
        },
        "monte_carlo_optical_hr_robustness": monte_carlo,
        "broader_cohort_checks": broader_cohorts,
        "scientific_recommendation": {
            "headline": (
                "Keep predictions strictly mechanistic (zero learned elite-cohort intercept) "
                "for consumer deployment across recreational-to-trained runners; pair "
                "improved running economy / HRmax equations ONLY where physiologically "
                "generalizable, and use regularized submaximal slope estimation to protect "
                "against Apple Watch SE optical HR noise and narrow HR spans."
            ),
            "note": (
                "See exact comparative deltas in models_primary_comparison, "
                "secondary_mechanistic_and_hybrid_combos, monte_carlo_optical_hr_robustness, "
                "and domain_shift_audit_synthetic_probes."
            ),
        },
    }

    # Automated privacy & filename check
    assert_no_pii_or_filenames(payload, forbidden_filenames, primary_items)

    OUTPUT_JSON_PATH.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")

    # Concise stdout summary
    print("\n=== Primary Cohort (n=141 tests, 100 subjects) — Subject-Grouped 5-Fold OOF ===")
    print(f"{'Model':<40} {'n':>4} {'Bias':>7} {'MAE':>6} {'MAPE%':>7} {'RMSE':>6} {'LoA Width':>10} {'w5%':>6} {'r':>6}")
    print("-" * 102)
    for k, m in models.items():
        t = m["oof_test_level"]
        print(
            f"{k:<40} {t['n']:>4} {t['mean_bias']:>+7.3f} {t['mae']:>6.3f} "
            f"{t['mape_percent']:>6.2f}% {t['rmse']:>6.3f} {t['loa_width']:>10.2f} "
            f"{t['within_5_percent']:>5.1f}% {t['pearson_r']:>6.3f}"
        )
    print("\n--- Secondary Combos (n=141) ---")
    for k, m in secondary_combos.items():
        t = m["oof_test_level"]
        print(
            f"{k:<40} {t['n']:>4} {t['mean_bias']:>+7.3f} {t['mae']:>6.3f} "
            f"{t['mape_percent']:>6.2f}% {t['rmse']:>6.3f} {t['loa_width']:>10.2f} "
            f"{t['within_5_percent']:>5.1f}% {t['pearson_r']:>6.3f}"
        )

    print("\n--- Monte Carlo Optical Wrist-HR Robustness (50 trials x 141 tests) ---")
    for regime in ("gaussian_only", "gaussian_plus_10bpm_outlier"):
        print(f"Regime: {regime}")
        for sigma in MONTE_CARLO_SIGMAS:
            row = monte_carlo["regimes"][regime][f"sigma_{int(sigma)}bpm"]
            m1 = row["M1_ols_acsm"]
            m4 = row["M4_huber_acsm"]
            m5 = row["M5_eb_acsm"]
            print(
                f"  sigma={int(sigma)}bpm | "
                f"M1 OLS: vMAE={m1['valid_mae_mean']:.2f} (rej={m1['unstable_or_rejected_percent']:.1f}%) | "
                f"M4 Huber: vMAE={m4['valid_mae_mean']:.2f} (rej={m4['unstable_or_rejected_percent']:.1f}%) | "
                f"M5 EB: vMAE={m5['valid_mae_mean']:.2f} (rej={m5['unstable_or_rejected_percent']:.1f}%)"
            )

    print(f"\nWrote {OUTPUT_JSON_PATH} (privacy check PASSED)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
