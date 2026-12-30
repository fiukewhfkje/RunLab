#!/usr/bin/env python3
"""Reproducible Biomedical Engineering Validation Suite for RunLab.

Evaluates submaximal VO2max estimation models and non-invasive HR-only lactate
threshold estimators against the Trinity College Dublin Human Performance
Laboratory Graded Incremental Test Dataset (doi:10.5281/zenodo.10841412, CC BY 4.0).

Zero third-party dependencies (Python 3.10+ standard library only).
All raw downloads are cached and MD5-verified strictly inside research/cache/
(gitignored). Outputs contain ONLY aggregate metrics and synthetic mathematical
parity vectors — never participant records, identifiers, or raw workbook data.

References:
- Trinity College Dublin dataset: https://doi.org/10.5281/zenodo.10841412 (CC BY 4.0)
- Tanaka et al. (2001): J Am Coll Cardiol 37(1):153-156, PMID 11153730
- Fox et al. (1971): Ann Clin Res 3(6):404-432, PMID 5156892
- Swain et al. (1994): Med Sci Sports Exerc 26(7):925-930
- ACSM running equation: Glass & Dwyer / PMC10747607
- Multi-stage submaximal extrapolation adapted from PMID 22262016
- Modified Dmax: Bishop et al. (1998): Med Sci Sports Exerc 30(8):1270-1275, PMID 9710868
- Segmental Tlac (Dublin lab reference): Raleigh et al. (2018): Int J Exerc Sci 11:391-403, PMID 29541332
"""

from __future__ import annotations

import collections
import datetime
import hashlib
import io
import json
import math
import statistics as st
import sys
import urllib.request
import xml.etree.ElementTree as et
import zipfile
from pathlib import Path
from typing import Any

ZENODO_RECORD_URL = "https://zenodo.org/api/records/10841412"
ZENODO_DOI = "10.5281/zenodo.10841412"

REPO_ROOT = Path(__file__).resolve().parent.parent
RESEARCH_DIR = REPO_ROOT / "research"
CACHE_DIR = RESEARCH_DIR / "cache"
SUMMARY_JSON_PATH = RESEARCH_DIR / "dublin_benchmark_summary.json"
PARITY_FIXTURE_PATH = (
    REPO_ROOT
    / "Packages"
    / "RunLabCore"
    / "Tests"
    / "RunLabCoreTests"
    / "Fixtures"
    / "dublin_math_parity_vectors.json"
)

ACSM_MIN_SPEED_KMH = 8.04
MIN_STAGE_HR_BPM = 110.0
PRIMARY_HR_SPAN_BPM = 20.0
PRIMARY_MIN_STAGES = 3
PRIMARY_HR_CEILING = 0.85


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


def xlsx_sheet_names(wb_bytes: bytes) -> list[str]:
    with zipfile.ZipFile(io.BytesIO(wb_bytes)) as a:
        wb = et.fromstring(a.read("xl/workbook.xml"))
        return [sh.attrib.get("name", "") for sh in wb.findall(".//{*}sheet")]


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
# Pure-Python numerical helpers
# ---------------------------------------------------------------------------


def acsm_running_vo2(speed_kmh: float, incline_percent: float = 0.0) -> float:
    """ACSM gross running VO2 (mL/kg/min): 3.5 + 0.2*v + 0.9*v*g."""
    v_m_per_min = speed_kmh * 1000.0 / 60.0
    g = incline_percent / 100.0
    return 3.5 + 0.2 * v_m_per_min + 0.9 * v_m_per_min * g


def tanaka_hrmax(age_years: float) -> float:
    return 208.0 - 0.7 * age_years


def fox_hrmax(age_years: float) -> float:
    return 220.0 - age_years


def ols_simple(xs: list[float], ys: list[float]) -> tuple[float, float, float]:
    """Return (slope, intercept, r_squared) for simple OLS regression."""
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
    return slope, intercept, r_squared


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


def ols_multiple(design: list[list[float]], y: list[float]) -> tuple[list[float], float] | None:
    """Solve normal equations for OLS; returns (beta, sse)."""
    p = len(design[0])
    xtx = [
        [sum(design[i][j] * design[i][k] for i in range(len(design))) for k in range(p)]
        for j in range(p)
    ]
    xty = [sum(design[i][j] * y[i] for i in range(len(design))) for j in range(p)]
    beta = solve_linear_system(xtx, xty)
    if beta is None:
        return None
    sse = sum(
        (y[i] - sum(design[i][j] * beta[j] for j in range(p))) ** 2
        for i in range(len(design))
    )
    return beta, sse


def linear_interpolate(xs: list[float], ys: list[float], target_x: float) -> float | None:
    for i in range(len(xs) - 1):
        x0, x1 = xs[i], xs[i + 1]
        if (x0 <= target_x <= x1) or (x1 <= target_x <= x0):
            if x1 == x0:
                return ys[i]
            t = (target_x - x0) / (x1 - x0)
            return ys[i] + t * (ys[i + 1] - ys[i])
    return None


def round_opt(value: float | None, digits: int = 4) -> float | None:
    return round(value, digits) if value is not None else None


# ---------------------------------------------------------------------------
# Summary statistics helpers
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
    r_val = st.correlation(estimates, references) if n > 1 else 0.0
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
        "within_5_count": within_5,
        "within_5_percent": round(within_5 / n * 100.0, 2),
        "overestimated_count": overest,
        "overestimated_percent": round(overest / n * 100.0, 2),
        "pearson_r": round(r_val, 4),
    }


def paired_threshold_summary(
    pred_speeds: list[float],
    ref_speeds: list[float],
    pred_hrs: list[float],
    ref_hrs: list[float],
) -> dict[str, Any]:
    n = len(pred_speeds)
    if n == 0:
        return {"n": 0}
    sp_err = [p - r for p, r in zip(pred_speeds, ref_speeds)]
    hr_err = [p - r for p, r in zip(pred_hrs, ref_hrs)]
    sp_sd = st.stdev(sp_err) if n > 1 else 0.0
    hr_sd = st.stdev(hr_err) if n > 1 else 0.0
    sp_bias = st.mean(sp_err)
    hr_bias = st.mean(hr_err)
    return {
        "n": n,
        "speed_bias_kmh": round(sp_bias, 3),
        "speed_mae_kmh": round(st.mean(abs(e) for e in sp_err), 3),
        "speed_rmse_kmh": round(math.sqrt(st.mean(e * e for e in sp_err)), 3),
        "speed_sd_kmh": round(sp_sd, 3),
        "speed_loa_lower_kmh": round(sp_bias - 1.96 * sp_sd, 3),
        "speed_loa_upper_kmh": round(sp_bias + 1.96 * sp_sd, 3),
        "speed_pearson_r": round(st.correlation(pred_speeds, ref_speeds), 4) if n > 1 else 0.0,
        "hr_bias_bpm": round(hr_bias, 2),
        "hr_mae_bpm": round(st.mean(abs(e) for e in hr_err), 2),
        "hr_rmse_bpm": round(math.sqrt(st.mean(e * e for e in hr_err)), 2),
        "hr_sd_bpm": round(hr_sd, 2),
        "hr_loa_lower_bpm": round(hr_bias - 1.96 * hr_sd, 2),
        "hr_loa_upper_bpm": round(hr_bias + 1.96 * hr_sd, 2),
        "hr_pearson_r": round(st.correlation(pred_hrs, ref_hrs), 4) if n > 1 else 0.0,
        "mean_ref_speed_kmh": round(st.mean(ref_speeds), 3),
        "mean_pred_speed_kmh": round(st.mean(pred_speeds), 3),
        "mean_ref_hr_bpm": round(st.mean(ref_hrs), 2),
        "mean_pred_hr_bpm": round(st.mean(pred_hrs), 2),
    }


# ---------------------------------------------------------------------------
# Lactate threshold & HRDP algorithms
# ---------------------------------------------------------------------------


def obla_4_reference(stages: list[tuple[float, float, float]]) -> tuple[float, float] | None:
    """First upward crossing of 4.0 mmol/L blood lactate, linearly interpolated."""
    for i in range(len(stages) - 1):
        s0, h0, b0 = stages[i]
        s1, h1, b1 = stages[i + 1]
        if b0 < 4.0 <= b1 and b1 > b0:
            t = (4.0 - b0) / (b1 - b0)
            return s0 + t * (s1 - s0), h0 + t * (h1 - h0)
    return None


def modified_dmax_reference(stages: list[tuple[float, float, float]]) -> tuple[float, float] | None:
    """Modified Dmax (Bishop et al. 1998): 3rd-order polynomial Bla(speed) vs chord."""
    if len(stages) < 5:
        return None
    xs = [s for s, _, _ in stages]
    hrs = [h for _, h, _ in stages]
    bs = [b for _, _, b in stages]

    start_idx = 0
    for i in range(len(bs) - 1):
        if bs[i + 1] - bs[i] >= 0.4:
            start_idx = i
            break
    if start_idx >= len(stages) - 2:
        start_idx = 0

    x_mean = st.mean(xs)
    x_scale = (max(xs) - min(xs)) / 2.0
    if x_scale <= 0.0:
        return None
    zn = [(x - x_mean) / x_scale for x in xs]
    design = [[1.0, z, z * z, z * z * z] for z in zn]
    fit = ols_multiple(design, bs)
    if fit is None:
        return None
    beta, _ = fit

    z0, z1 = zn[start_idx], zn[-1]
    y0, y1 = bs[start_idx], bs[-1]
    if z1 <= z0:
        return None
    chord_slope = (y1 - y0) / (z1 - z0)

    best_dist = -1e18
    best_z: float | None = None
    for k in range(1, 200):
        z = z0 + (z1 - z0) * (k / 200.0)
        y_line = y0 + chord_slope * (z - z0)
        y_curve = beta[0] + beta[1] * z + beta[2] * z * z + beta[3] * z * z * z
        # Vertical distance shares identical argmax with perpendicular distance.
        dist = y_line - y_curve
        if dist > best_dist:
            best_dist = dist
            best_z = z
    if best_z is None or best_dist <= 0.0:
        return None

    speed_dmax = x_mean + best_z * x_scale
    hr_dmax = linear_interpolate(xs, hrs, speed_dmax)
    if hr_dmax is None:
        return None
    return speed_dmax, hr_dmax


def fit_hr_speed_deflection(
    stages_sh: list[tuple[float, float]], mode: str = "knots"
) -> dict[str, Any] | None:
    """Continuous piecewise 2-segment linear hinge fit requiring slope2 < slope1.

    Model: HR(s) = intercept + slope1 * s + delta * max(0, s - c)
    where slope2 = slope1 + delta. Requires >= 5 strictly increasing speeds,
    slope1 > 0, and downward deflection (delta < 0).
    """
    if len(stages_sh) < 5:
        return None
    xs = [s for s, _ in stages_sh]
    ys = [h for _, h in stages_sh]
    if any(b <= a for a, b in zip(xs, xs[1:])):
        return None

    lin_slope, lin_intercept, _ = ols_simple(xs, ys)
    sse_single = sum((y - (lin_slope * x + lin_intercept)) ** 2 for x, y in zip(xs, ys))

    if mode == "knots":
        candidates = xs[1:-1]
    elif mode == "grid":
        lo, hi = xs[1], xs[-2]
        candidates = [lo + (hi - lo) * i / 100.0 for i in range(101)]
    else:
        raise ValueError(f"Unknown HRDP mode: {mode}")

    best: dict[str, Any] | None = None
    for knot in candidates:
        design = [[1.0, x, max(0.0, x - knot)] for x in xs]
        fit = ols_multiple(design, ys)
        if fit is None:
            continue
        beta, sse_pw = fit
        intercept, slope1, delta = beta
        slope2 = slope1 + delta
        if slope1 > 0.0 and slope2 < slope1:
            if best is None or sse_pw < best["sse_piecewise"]:
                hr_knot = intercept + slope1 * knot
                confidence = (
                    max(0.0, min(1.0, (sse_single - sse_pw) / sse_single))
                    if sse_single > 0.0
                    else 0.0
                )
                best = {
                    "knot_speed_kmh": knot,
                    "knot_speed_mps": knot / 3.6,
                    "knot_hr_bpm": hr_knot,
                    "intercept": intercept,
                    "slope1_bpm_per_kmh": slope1,
                    "slope2_bpm_per_kmh": slope2,
                    "sse_single": sse_single,
                    "sse_piecewise": sse_pw,
                    "deflection_confidence": confidence,
                }
    return best


def proxy_85_tanaka(
    stages_sh: list[tuple[float, float]], age_years: float
) -> tuple[float, float] | None:
    target_hr = PRIMARY_HR_CEILING * tanaka_hrmax(age_years)
    xs = [s for s, _ in stages_sh]
    ys = [h for _, h in stages_sh]
    sp = linear_interpolate(ys, xs, target_hr)
    if sp is None:
        return None
    return sp, target_hr


# ---------------------------------------------------------------------------
# Dataset loading & schema inspection (no PII emitted)
# ---------------------------------------------------------------------------


def load_dublin_dataset(zip_path: Path) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    modality_counts: collections.Counter[str] = collections.Counter()
    s1_labels: collections.Counter[str] = collections.Counter()
    s2_header_variants: collections.Counter[tuple[tuple[str, str], ...]] = collections.Counter()
    s3_labels: collections.Counter[str] = collections.Counter()
    sheet_name_variants: collections.Counter[tuple[str, ...]] = collections.Counter()
    speed_steps: collections.Counter[float] = collections.Counter()
    stage_counts: collections.Counter[int] = collections.Counter()
    events: collections.Counter[str] = collections.Counter()
    genders: collections.Counter[str] = collections.Counter()
    subject_keys_dob_gender: collections.Counter[tuple[str, str]] = collections.Counter()
    subject_keys_dob_gender_ht: collections.Counter[tuple[str, str, float]] = collections.Counter()

    speeds_all: list[float] = []
    hrs_all: list[float] = []
    vo2s_all: list[float] = []
    blas_all: list[float] = []
    sr_valid_cells = 0
    non_monotonic_tests = 0
    tests_with_bla = 0
    tests_bracketing_obla4 = 0
    tlac_speed_valid = 0
    tlac_speed_outliers = 0
    tlac_hr_valid = 0
    tlac_hr_outliers = 0
    tlac_pct_hrmax_vals: list[float] = []
    tlac_bla_vals: list[float] = []

    records: list[dict[str, Any]] = []

    with zipfile.ZipFile(zip_path) as z:
        sm_rows = xlsx_rows(z.read("data/Data_Summary.xlsx"), 1)
        summary_header = {k: v for k, v in sorted(sm_rows[0].items())}
        running_rows = []
        for row in sm_rows[1:]:
            sport = (row.get("D") or "").strip()
            if sport:
                modality_counts[sport] += 1
            if sport == "Running":
                running_rows.append(row)

        for r in running_rows:
            wb_bytes = z.read("data/" + r["B"])
            sheet_name_variants[tuple(xlsx_sheet_names(wb_bytes))] += 1

            s1 = xlsx_rows(wb_bytes, 1)
            for row in s1:
                if "A" in row:
                    s1_labels[row["A"].strip()] += 1

            s2_all = xlsx_rows(wb_bytes, 2)
            if s2_all:
                hdr_sig = tuple(sorted((k, v.strip()) for k, v in s2_all[0].items()))
                s2_header_variants[hdr_sig] += 1
            s2_data = s2_all[1:]
            stage_counts[len(s2_data)] += 1

            s3_rows = xlsx_rows(wb_bytes, 3)
            s3_map: dict[str, float | None] = {}
            for row in s3_rows:
                if "A" in row:
                    lbl = row["A"].strip()
                    s3_labels[lbl] += 1
                    s3_map[lbl] = to_float(row.get("B"))

            events[(r.get("E") or "").strip() or "unspecified"] += 1
            gender = (r.get("F") or "").strip().upper()
            genders[gender or "unspecified"] += 1

            dob_raw = (r.get("G") or "").strip()
            height_val = to_float(r.get("L"))
            if dob_raw and gender:
                subject_keys_dob_gender[(dob_raw, gender)] += 1
                if height_val is not None:
                    subject_keys_dob_gender_ht[(dob_raw, gender, round(height_val, 1))] += 1

            dob = to_float(r.get("G"))
            tdate = to_float(r.get("H"))
            age = (tdate - dob) / 365.2425 if (dob and tdate and dob > 0) else None
            ref_vo2max = to_float(r.get("J"))
            obs_hrmax = to_float(r.get("K"))

            samples: list[tuple[float | None, float | None, float | None, float | None]] = []
            active_speeds: list[float] = []
            bla_pts: list[float] = []
            for row in s2_data:
                sp = to_float(row.get("A"))
                hr = to_float(row.get("B"))
                vo = to_float(row.get("C"))
                bl = to_float(row.get("D"))
                sr = to_float(row.get("E"))
                samples.append((sp, hr, vo, bl))
                if sp is not None and sp > 0:
                    speeds_all.append(sp)
                    active_speeds.append(sp)
                if hr is not None and hr > 0:
                    hrs_all.append(hr)
                if vo is not None and vo > 0:
                    vo2s_all.append(vo)
                if bl is not None and bl > 0:
                    blas_all.append(bl)
                    if sp is not None and sp > 0 and hr is not None and hr > 0:
                        bla_pts.append(bl)
                if sr is not None and sr > 0:
                    sr_valid_cells += 1

            for a, b in zip(active_speeds, active_speeds[1:]):
                speed_steps[round(b - a, 2)] += 1
            if any(b <= a for a, b in zip(active_speeds, active_speeds[1:])):
                non_monotonic_tests += 1

            if bla_pts:
                tests_with_bla += 1
                if min(bla_pts) <= 4.0 <= max(bla_pts):
                    tests_bracketing_obla4 += 1

            tlac_sp = (
                s3_map.get("Load @ Tlac")
                or s3_map.get("Velocity @ Tlac")
                or s3_map.get("Velocity @Tlac")
            )
            tlac_hr = s3_map.get("HR @ Tlac")
            tlac_bla = s3_map.get("Bla @ Tlac")
            tlac_pct_hr = s3_map.get("%HRmax @ Tlac")
            if tlac_sp is not None:
                if 5.0 <= tlac_sp <= 30.0:
                    tlac_speed_valid += 1
                else:
                    tlac_speed_outliers += 1
            if tlac_hr is not None:
                if 80.0 <= tlac_hr <= 220.0:
                    tlac_hr_valid += 1
                else:
                    tlac_hr_outliers += 1
            if tlac_bla is not None and tlac_bla > 0:
                tlac_bla_vals.append(tlac_bla)
            if tlac_pct_hr is not None and 50.0 <= tlac_pct_hr <= 105.0:
                tlac_pct_hrmax_vals.append(tlac_pct_hr)

            # De-identified hash proxy strictly in memory for subject-grouped stats only.
            subj_key_hash = hashlib.sha256(f"{dob_raw}|{gender}".encode("utf-8")).hexdigest()[:16]
            subj_key_ht_hash = (
                hashlib.sha256(
                    f"{dob_raw}|{gender}|{round(height_val, 1)}".encode("utf-8")
                ).hexdigest()[:16]
                if (dob_raw and gender and height_val is not None)
                else subj_key_hash
            )

            records.append(
                {
                    "age": age,
                    "gender": gender,
                    "ref_vo2max": ref_vo2max,
                    "obs_hrmax": obs_hrmax,
                    "s3_first_b": to_float(s3_rows[0].get("B")) if s3_rows else None,
                    "tlac_speed_kmh": tlac_sp if (tlac_sp is not None and 5.0 <= tlac_sp <= 30.0) else None,
                    "tlac_hr_bpm": tlac_hr if (tlac_hr is not None and 80.0 <= tlac_hr <= 220.0) else None,
                    "samples": samples,
                    "subj_proxy": subj_key_hash,
                    "subj_proxy_with_height": subj_key_ht_hash,
                }
            )

    schema = {
        "total_tests_all_sports": sum(modality_counts.values()),
        "modality_counts": dict(modality_counts.most_common()),
        "data_summary_columns": summary_header,
        "running_tests_total": len(records),
        "running_sheet_name_variants": {
            ",".join(k): v for k, v in sheet_name_variants.items()
        },
        "running_sheet1_labels": dict(s1_labels.most_common()),
        "running_sheet2_header_variants": [
            {"columns": dict(k), "test_count": v}
            for k, v in s2_header_variants.most_common()
        ],
        "running_sheet2_notes": (
            "Column A holds treadmill speed in km/h (0% incline per protocol) even "
            "where labeled 'Actual Power' (template header reuse). Row 1 of data is "
            "a stationary resting stage (speed 0 km/h)."
        ),
        "running_sheet2_stage_row_counts": {
            str(k): v for k, v in sorted(stage_counts.items())
        },
        "running_sheet2_speed_step_kmh_counts": {
            str(k): v for k, v in speed_steps.most_common(10)
        },
        "running_sheet2_non_monotonic_speed_tests": non_monotonic_tests,
        "running_sheet2_ranges": {
            "active_speed_kmh": {
                "count": len(speeds_all),
                "min": round(min(speeds_all), 2),
                "max": round(max(speeds_all), 2),
            },
            "hr_bpm": {
                "count": len(hrs_all),
                "min": round(min(hrs_all), 1),
                "max": round(max(hrs_all), 1),
            },
            "vo2_ml_kg_min": {
                "count": len(vo2s_all),
                "min": round(min(vo2s_all), 2),
                "max": round(max(vo2s_all), 2),
            },
            "blood_lactate_mmol_l": {
                "count": len(blas_all),
                "min": round(min(blas_all), 2),
                "median": round(st.median(blas_all), 2),
                "max": round(max(blas_all), 2),
            },
            "sr_cadence_populated_cells": sr_valid_cells,
        },
        "lactate_availability": {
            "units": "mmol/L (capillary fingertip blood, end of minute 2 of each 3-min stage)",
            "running_tests_with_active_stage_lactate": tests_with_bla,
            "running_tests_bracketing_obla_4_mmol_l": tests_bracketing_obla4,
            "sheet3_tlac_speed_valid_5_to_30_kmh": tlac_speed_valid,
            "sheet3_tlac_speed_outliers": tlac_speed_outliers,
            "sheet3_tlac_hr_valid_80_to_220_bpm": tlac_hr_valid,
            "sheet3_tlac_hr_outliers": tlac_hr_outliers,
            "sheet3_bla_at_tlac_median_mmol_l": round(st.median(tlac_bla_vals), 2),
            "sheet3_pct_hrmax_at_tlac_median": round(st.median(tlac_pct_hrmax_vals), 2),
        },
        "running_sheet3_labels": dict(s3_labels.most_common()),
        "running_events": dict(events.most_common()),
        "running_genders_normalized": dict(genders.most_common()),
        "repeated_subject_proxies": {
            "note": (
                "Data_Summary 'name' column is blank; DOB + stripped gender is used "
                "as a de-identified repeated-subject proxy (cross-checked with height)."
            ),
            "dob_gender_unique_keys": len(subject_keys_dob_gender),
            "dob_gender_repeated_keys": sum(
                1 for v in subject_keys_dob_gender.values() if v > 1
            ),
            "dob_gender_max_tests_per_key": max(subject_keys_dob_gender.values()),
            "dob_gender_multiplicity": {
                str(k): v
                for k, v in sorted(collections.Counter(subject_keys_dob_gender.values()).items())
            },
            "dob_gender_height_unique_keys": len(subject_keys_dob_gender_ht),
            "dob_gender_height_repeated_keys": sum(
                1 for v in subject_keys_dob_gender_ht.values() if v > 1
            ),
        },
    }
    return schema, records


# ---------------------------------------------------------------------------
# VO2 Max evaluation
# ---------------------------------------------------------------------------


def evaluate_vo2_model(
    records: list[dict[str, Any]],
    *,
    model: str = "tanaka_multistage",
    span_bpm: float = PRIMARY_HR_SPAN_BPM,
    min_stages: int = PRIMARY_MIN_STAGES,
    hr_ceiling: float = PRIMARY_HR_CEILING,
    include_minors: bool = False,
) -> tuple[dict[int, dict[str, Any]], dict[str, int]]:
    results: dict[int, dict[str, Any]] = {}
    excl: collections.Counter[str] = collections.Counter()
    qc_valid_adult = 0

    for idx, rec in enumerate(records):
        ref = rec["ref_vo2max"]
        samples = [
            (s if s is not None else -1.0, h if h is not None else -1.0, o if o is not None else -1.0)
            for s, h, o, _ in rec["samples"]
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
        if not include_minors and age < 18.0:
            excl["minor_under_18"] += 1
            continue

        s3_first_b = rec["s3_first_b"]
        if max(o for _, _, o in samples) > 1.1 * ref or s3_first_b is None or abs(s3_first_b - ref) > 0.1:
            excl["ref_qc_failed"] += 1
            continue

        if age >= 18.0:
            qc_valid_adult += 1

        if model == "fox_multistage":
            target_hrmax = fox_hrmax(age)
        else:
            target_hrmax = tanaka_hrmax(age)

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
        ys = [acsm_running_vo2(s, 0.0) for s, _ in pts]
        hr_span = max(xs) - min(xs)
        if hr_span < span_bpm:
            excl["hr_span_below_min"] += 1
            continue

        slope, intercept, r_squared = ols_simple(xs, ys)
        if slope <= 0.0:
            excl["non_positive_slope"] += 1
            continue

        if model in ("tanaka_multistage", "fox_multistage"):
            est = slope * target_hrmax + intercept
        elif model == "swain_singlestage":
            s_last, h_last = pts[-1]
            pct_hrmax = (h_last / target_hrmax) * 100.0
            pct_vo2max = (pct_hrmax - 37.182) / 0.6463
            if pct_vo2max <= 0.0:
                excl["invalid_swain_pct_vo2"] += 1
                continue
            est = acsm_running_vo2(s_last, 0.0) / (pct_vo2max / 100.0)
        else:
            raise ValueError(f"Unknown model: {model}")

        results[idx] = {
            "est": est,
            "ref": ref,
            "error": est - ref,
            "age": age,
            "stage_count": len(pts),
            "hr_span": hr_span,
            "r_squared": r_squared,
            "subj_proxy": rec["subj_proxy"],
            "subj_proxy_with_height": rec["subj_proxy_with_height"],
        }

    excl_dict = dict(excl)
    excl_dict["_n_qc_valid_adult"] = qc_valid_adult
    return results, excl_dict


def run_vo2_suite(records: list[dict[str, Any]]) -> dict[str, Any]:
    res_a, excl_a = evaluate_vo2_model(records, model="tanaka_multistage")
    n_qc_valid = excl_a.pop("_n_qc_valid_adult")
    res_b_own, excl_b = evaluate_vo2_model(records, model="fox_multistage")
    excl_b.pop("_n_qc_valid_adult")
    res_c_own, excl_c = evaluate_vo2_model(records, model="swain_singlestage")
    excl_c.pop("_n_qc_valid_adult")

    common_ids = sorted(set(res_a) & set(res_b_own) & set(res_c_own))

    def summarize(subset: dict[int, dict[str, Any]], ids: list[int] | None = None) -> dict[str, Any]:
        keys = sorted(subset) if ids is None else ids
        return error_summary([subset[k]["est"] for k in keys], [subset[k]["ref"] for k in keys])

    # Subject-grouped stats on Model A
    by_subj: dict[str, list[dict[str, Any]]] = collections.defaultdict(list)
    for item in res_a.values():
        by_subj[item["subj_proxy"]].append(item)
    subj_ests = [st.mean(x["est"] for x in grp) for grp in by_subj.values()]
    subj_refs = [st.mean(x["ref"] for x in grp) for grp in by_subj.values()]
    within_sds = [st.stdev(x["error"] for x in grp) for grp in by_subj.values() if len(grp) > 1]

    by_subj_ht: dict[str, list[dict[str, Any]]] = collections.defaultdict(list)
    for item in res_a.values():
        by_subj_ht[item["subj_proxy_with_height"]].append(item)
    subj_ht_ests = [st.mean(x["est"] for x in grp) for grp in by_subj_ht.values()]
    subj_ht_refs = [st.mean(x["ref"] for x in grp) for grp in by_subj_ht.values()]

    subject_grouped = {
        "proxy_dob_gender": {
            "unique_subjects": len(by_subj),
            "repeated_subjects": sum(1 for grp in by_subj.values() if len(grp) > 1),
            "max_tests_per_subject": max(len(grp) for grp in by_subj.values()),
            "mean_within_subject_error_sd": round(st.mean(within_sds), 3) if within_sds else None,
            "metrics": error_summary(subj_ests, subj_refs),
        },
        "proxy_dob_gender_height": {
            "unique_subjects": len(by_subj_ht),
            "repeated_subjects": sum(1 for grp in by_subj_ht.values() if len(grp) > 1),
            "metrics": error_summary(subj_ht_ests, subj_ht_refs),
        },
    }

    # Sensitivity ablations on Model A
    ablations: dict[str, list[dict[str, Any]]] = {
        "hr_span_bpm": [],
        "min_stages": [],
        "hr_ceiling": [],
    }
    for sp in (10.0, 20.0, 25.0):
        r, e = evaluate_vo2_model(records, model="tanaka_multistage", span_bpm=sp)
        e.pop("_n_qc_valid_adult")
        ablations["hr_span_bpm"].append(
            {"value": sp, "exclusions": e, **summarize(r)}
        )
    for ms in (3, 4):
        r, e = evaluate_vo2_model(records, model="tanaka_multistage", min_stages=ms)
        e.pop("_n_qc_valid_adult")
        ablations["min_stages"].append(
            {"value": ms, "exclusions": e, **summarize(r)}
        )
    for hc in (0.80, 0.85, 0.90):
        r, e = evaluate_vo2_model(records, model="tanaka_multistage", hr_ceiling=hc)
        e.pop("_n_qc_valid_adult")
        ablations["hr_ceiling"].append(
            {"value": hc, "exclusions": e, **summarize(r)}
        )

    # Age-band stratification (plus separate <18 exploratory check)
    res_with_minors, _ = evaluate_vo2_model(
        records, model="tanaka_multistage", include_minors=True
    )
    minor_items = [v for v in res_with_minors.values() if v["age"] < 18.0]
    age_bands: dict[str, Any] = {}
    for label, lo, hi in [("18-29", 18.0, 30.0), ("30-44", 30.0, 45.0), ("45+", 45.0, 120.0)]:
        grp = [v for v in res_a.values() if lo <= v["age"] < hi]
        age_bands[label] = error_summary([v["est"] for v in grp], [v["ref"] for v in grp])
    age_bands["<18_exploratory_excluded_from_primary"] = {
        "total_running_tests_under_18": excl_a.get("minor_under_18", 0),
        "eligible_if_adult_gate_removed": error_summary(
            [v["est"] for v in minor_items], [v["ref"] for v in minor_items]
        ),
    }

    # Fitness-tertile stratification on Model A reference VO2peak
    sorted_refs = sorted(v["ref"] for v in res_a.values())
    n_a = len(sorted_refs)
    q1 = sorted_refs[n_a // 3]
    q2 = sorted_refs[(2 * n_a) // 3]
    t1 = [v for v in res_a.values() if v["ref"] < q1]
    t2 = [v for v in res_a.values() if q1 <= v["ref"] < q2]
    t3 = [v for v in res_a.values() if v["ref"] >= q2]
    fitness_tertiles = {
        "tertile_1_lowest": {
            "range_ml_kg_min": f"< {q1:.1f}",
            **error_summary([v["est"] for v in t1], [v["ref"] for v in t1]),
        },
        "tertile_2_middle": {
            "range_ml_kg_min": f"{q1:.1f} to < {q2:.1f}",
            **error_summary([v["est"] for v in t2], [v["ref"] for v in t2]),
        },
        "tertile_3_highest": {
            "range_ml_kg_min": f">= {q2:.1f}",
            **error_summary([v["est"] for v in t3], [v["ref"] for v in t3]),
        },
    }

    # Observed HRmax vs Tanaka / Fox (adults >= 18)
    tanaka_hrmax_err = []
    fox_hrmax_err = []
    adult_ages = []
    for rec in records:
        age = rec["age"]
        obs = rec["obs_hrmax"]
        if age is not None and 18.0 <= age < 90.0 and obs is not None and obs > 100.0:
            adult_ages.append(age)
            tanaka_hrmax_err.append(tanaka_hrmax(age) - obs)
            fox_hrmax_err.append(fox_hrmax(age) - obs)

    hrmax_validation = {
        "n_adults": len(adult_ages),
        "age_mean": round(st.mean(adult_ages), 2),
        "age_min": round(min(adult_ages), 2),
        "age_max": round(max(adult_ages), 2),
        "tanaka_minus_observed_bpm": {
            "bias": round(st.mean(tanaka_hrmax_err), 2),
            "mae": round(st.mean(abs(e) for e in tanaka_hrmax_err), 2),
            "sd": round(st.stdev(tanaka_hrmax_err), 2),
        },
        "fox_minus_observed_bpm": {
            "bias": round(st.mean(fox_hrmax_err), 2),
            "mae": round(st.mean(abs(e) for e in fox_hrmax_err), 2),
            "sd": round(st.stdev(fox_hrmax_err), 2),
        },
    }

    ages_a = [v["age"] for v in res_a.values()]
    return {
        "protocol_notes": (
            "Motorized treadmill (Powerjog) continuous graded incremental test at 0% "
            "incline; 3-minute stages increasing >= 1 km/h. Primary adult cohort uses "
            "speed > 8.04 km/h, HR >= 110 bpm, HR <= 0.85 * Tanaka HRmax, >= 3 stages, "
            "HR span >= 20 bpm, strictly increasing speeds, positive slope, age >= 18, "
            "and retrospective reference VO2max QC."
        ),
        "cohort_counts": {
            "n_total_running": len(records),
            "n_qc_valid_adult": n_qc_valid,
            "n_eligible_primary": len(res_a),
            "n_common_all_three_models": len(common_ids),
            "primary_age_mean": round(st.mean(ages_a), 2),
            "primary_age_min": round(min(ages_a), 2),
            "primary_age_max": round(max(ages_a), 2),
            "exclusion_breakdown_model_a": excl_a,
        },
        "models": {
            "model_a_tanaka_multistage": {
                "name": "Multi-stage ACSM linear extrapolation + Tanaka HRmax (208 - 0.7 * age)",
                "role": "primary",
                "metrics_own_cohort": summarize(res_a),
                "metrics_common_cohort": summarize(res_a, common_ids),
            },
            "model_b_fox_multistage": {
                "name": "Multi-stage ACSM linear extrapolation + Fox HRmax (220 - age)",
                "role": "comparison",
                "exclusions_own_cohort": excl_b,
                "metrics_own_cohort": summarize(res_b_own),
                "metrics_common_cohort": summarize(res_b_own, common_ids),
            },
            "model_c_swain_singlestage": {
                "name": "Single-stage ACSM + Swain et al. (1994) using Tanaka HRmax at highest eligible submax stage",
                "role": "comparison",
                "formula": "%VO2max = (%HRmax - 37.182) / 0.6463; VO2max = stage_VO2 / (%VO2max / 100)",
                "exclusions_own_cohort": excl_c,
                "metrics_own_cohort": summarize(res_c_own),
                "metrics_common_cohort": summarize(res_c_own, common_ids),
            },
        },
        "hrmax_formula_check": hrmax_validation,
        "subject_grouped_model_a": subject_grouped,
        "ablations_model_a": ablations,
        "stratification_age_model_a": age_bands,
        "stratification_fitness_tertiles_model_a": fitness_tertiles,
    }


# ---------------------------------------------------------------------------
# Experimental Lactate Threshold evaluation
# ---------------------------------------------------------------------------


def run_lactate_threshold_suite(records: list[dict[str, Any]]) -> dict[str, Any]:
    def evaluate_subset(adult_only: bool, hrdp_mode: str) -> dict[str, Any]:
        counts: collections.Counter[str] = collections.Counter()
        paired: dict[str, tuple[list[float], list[float], list[float], list[float]]] = (
            collections.defaultdict(lambda: ([], [], [], []))
        )

        for rec in records:
            age = rec["age"]
            if adult_only and (age is None or age < 18.0):
                counts["excluded_minor_or_age"] += 1
                continue

            active = [
                (s, h, b)
                for s, h, _, b in rec["samples"]
                if s is not None
                and 0.0 < s < 35.0
                and h is not None
                and 40.0 < h < 230.0
                and b is not None
                and b > 0.0
            ]
            sh_only = [(s, h) for s, h, _ in active]
            if len(sh_only) < 5 or any(b <= a for (a, _), (b, _) in zip(sh_only, sh_only[1:])):
                counts["ineligible_lt5_or_non_monotonic"] += 1
                continue
            counts["eligible_ge5_stages"] += 1

            obla = obla_4_reference(active)
            dmax = modified_dmax_reference(active)
            tlac = (
                (rec["tlac_speed_kmh"], rec["tlac_hr_bpm"])
                if (rec["tlac_speed_kmh"] is not None and rec["tlac_hr_bpm"] is not None)
                else None
            )
            if obla is not None:
                counts["ref_obla_4_0"] += 1
            if dmax is not None:
                counts["ref_modified_dmax"] += 1
            if tlac is not None:
                counts["ref_lab_tlac"] += 1

            hrdp = fit_hr_speed_deflection(sh_only, mode=hrdp_mode)
            if hrdp is not None:
                counts["hrdp_detected"] += 1
            p85 = proxy_85_tanaka(sh_only, age) if (age is not None and 10.0 < age < 90.0) else None
            if p85 is not None:
                counts["proxy_85_tanaka_detected"] += 1

            for ref_name, ref_pair in (("obla_4_0", obla), ("modified_dmax", dmax), ("lab_tlac", tlac)):
                if ref_pair is None:
                    continue
                if hrdp is not None:
                    ps, rs, ph, rh = paired[f"hrdp_vs_{ref_name}"]
                    ps.append(hrdp["knot_speed_kmh"])
                    rs.append(ref_pair[0])
                    ph.append(hrdp["knot_hr_bpm"])
                    rh.append(ref_pair[1])
                if p85 is not None:
                    ps, rs, ph, rh = paired[f"proxy_85_tanaka_vs_{ref_name}"]
                    ps.append(p85[0])
                    rs.append(ref_pair[0])
                    ph.append(p85[1])
                    rh.append(ref_pair[1])

        n_elig = counts["eligible_ge5_stages"]
        return {
            "eligible_tests": n_elig,
            "counts": dict(counts),
            "hrdp_detection_rate_percent": round(counts["hrdp_detected"] / n_elig * 100.0, 2) if n_elig else 0.0,
            "proxy_85_tanaka_detection_rate_percent": round(counts["proxy_85_tanaka_detected"] / n_elig * 100.0, 2) if n_elig else 0.0,
            "comparisons": {
                k: paired_threshold_summary(*vals) for k, vals in sorted(paired.items())
            },
        }

    return {
        "blood_lactate_present": True,
        "assay_details": (
            "Sheet2 column 'Bla' contains stage-by-stage capillary fingertip blood "
            "lactate in mmol/L (resting row plus active 3-minute incremental stages)."
        ),
        "reference_definitions": {
            "obla_4_0": "Fixed 4.0 mmol/L blood lactate accumulation linearly interpolated between bracketing stages.",
            "modified_dmax": (
                "Bishop et al. (1998) modified Dmax: 3rd-order polynomial Bla(speed), chord "
                "from stage preceding first >= 0.4 mmol/L rise to final stage."
            ),
            "lab_tlac": (
                "Trinity College Dublin Sheet3 segmental regression breakpoint 'Tlac' "
                "(Raleigh et al. 2018), QC-filtered to speed 5–30 km/h and HR 80–220 bpm."
            ),
        },
        "hr_only_estimators": {
            "hrdp_knots": (
                "Continuous piecewise 2-segment linear OLS (hinge regression at interior "
                "observed stage speeds) requiring >= 5 strictly increasing stages, "
                "slope1 > 0, and downward deflection slope2 < slope1. Zero lactate input."
            ),
            "proxy_85_tanaka": (
                "Linearly interpolated treadmill speed at 85% of Tanaka HRmax "
                "(208 - 0.7 * age). Zero lactate input."
            ),
        },
        "all_eligible_knots": evaluate_subset(adult_only=False, hrdp_mode="knots"),
        "adult_only_knots": evaluate_subset(adult_only=True, hrdp_mode="knots"),
        "all_eligible_grid_sensitivity": evaluate_subset(adult_only=False, hrdp_mode="grid"),
        "scientific_verdict": (
            "NON-VALIDATED / EXPERIMENTAL ONLY. Both HR-only estimators correlate "
            "strongly with lactate threshold speed across athletes of differing fitness "
            "(Pearson r = 0.80–0.88), reflecting shared aerobic pace scaling, but neither "
            "provides accurate individual threshold prescription. HRDP (knots) "
            "systematically underestimates OBLA 4.0 (~2.2 km/h, ~12 bpm), modified Dmax "
            "(~1.6 km/h, ~9 bpm), and lab Tlac (~1.2 km/h, ~6 bpm), and fails to detect "
            "a downward deflection in ~9% of tests. The 85% Tanaka HRmax proxy "
            "systematically underestimates OBLA 4.0 by ~3.5 km/h (~23 bpm) because "
            "well-trained runners sustain threshold near ~93% of observed HRmax. "
            "RunLab must label HRDP strictly as an Experimental Estimate and never use "
            "it for coaching or training zones."
        ),
    }


# ---------------------------------------------------------------------------
# Synthetic mathematical parity vectors (STRICTLY synthetic — zero raw data!)
# ---------------------------------------------------------------------------


def build_parity_vectors() -> dict[str, Any]:
    vo2_specs: list[dict[str, Any]] = [
        {
            "id": "vo2_adult_3stage_flat",
            "description": "Adult (30y), 3 flat 0% stages, clean linear HR-speed relationship.",
            "age_years": 30.0,
            "stages": [(9.0, 0.0, 128.0, 180.0), (11.0, 0.0, 142.0, 180.0), (13.0, 0.0, 156.0, 180.0)],
        },
        {
            "id": "vo2_adult_4stage_incline_1pct",
            "description": "Adult (25y), 4 stages at 1% incline (tests ACSM grade term 0.9*v*g).",
            "age_years": 25.0,
            "stages": [
                (8.5, 1.0, 122.0, 180.0),
                (10.0, 1.0, 134.0, 180.0),
                (11.5, 1.0, 146.0, 180.0),
                (13.0, 1.0, 158.0, 180.0),
            ],
        },
        {
            "id": "vo2_adult_mixed_grades_5stage",
            "description": "Adult (42y), 5 stages with varying grades (0%, 1%, 2%, 2.5%, 3%).",
            "age_years": 42.0,
            "stages": [
                (8.5, 0.0, 115.0, 180.0),
                (9.5, 1.0, 124.0, 180.0),
                (10.5, 2.0, 135.0, 180.0),
                (11.0, 2.5, 142.0, 180.0),
                (11.5, 3.0, 149.0, 180.0),
            ],
        },
        {
            "id": "vo2_older_adult_ceiling_truncation",
            "description": "Adult (55y), Tanaka HRmax=169.5, 85% ceiling=144.075 truncates 4th stage at 150 bpm.",
            "age_years": 55.0,
            "stages": [
                (8.5, 0.0, 112.0, 180.0),
                (9.5, 0.0, 124.0, 180.0),
                (10.5, 0.0, 137.0, 180.0),
                (12.0, 0.0, 150.0, 180.0),
            ],
        },
        {
            "id": "vo2_teen_16_exploratory",
            "description": "Minor (16y), valid submax progression flagged as teen exploratory.",
            "age_years": 16.0,
            "stages": [
                (9.0, 0.0, 126.0, 180.0),
                (10.5, 0.0, 138.0, 180.0),
                (12.0, 0.0, 150.0, 180.0),
                (13.5, 0.0, 162.0, 180.0),
            ],
        },
        {
            "id": "vo2_adult_noisy_4stage",
            "description": "Adult (35y), 4 stages with realistic mild HR jitter (r^2 < 1.0).",
            "age_years": 35.0,
            "stages": [
                (9.0, 0.5, 124.0, 180.0),
                (10.5, 0.5, 136.5, 180.0),
                (12.0, 0.5, 144.0, 180.0),
                (13.5, 0.5, 154.5, 180.0),
            ],
        },
        {
            "id": "vo2_reject_insufficient_hr_span",
            "description": "Adult (28y), 3 valid stages but HR span is 14 bpm (< 20 bpm minimum).",
            "age_years": 28.0,
            "stages": [
                (9.5, 0.0, 130.0, 180.0),
                (10.5, 0.0, 137.0, 180.0),
                (11.5, 0.0, 144.0, 180.0),
            ],
        },
        {
            "id": "vo2_reject_insufficient_stages",
            "description": "Adult (30y), only 2 stages below 85% ceiling (needs >= 3).",
            "age_years": 30.0,
            "stages": [
                (9.0, 0.0, 125.0, 180.0),
                (11.0, 0.0, 146.0, 180.0),
                (13.0, 0.0, 165.0, 180.0),
            ],
        },
        {
            "id": "vo2_reject_negative_slope",
            "description": "Adult (32y), decreasing HR with increasing workload yields negative slope.",
            "age_years": 32.0,
            "stages": [
                (9.0, 0.0, 150.0, 180.0),
                (10.5, 0.0, 138.0, 180.0),
                (12.0, 0.0, 125.0, 180.0),
            ],
        },
        {
            "id": "vo2_reject_walk_speed_filter",
            "description": "Adult (29y), first stage is walking (7.5 km/h <= 8.04 km/h), leaving only 2 running stages.",
            "age_years": 29.0,
            "stages": [
                (7.5, 0.0, 118.0, 180.0),
                (9.5, 0.0, 132.0, 180.0),
                (11.5, 0.0, 146.0, 180.0),
            ],
        },
    ]

    vo2_vectors: list[dict[str, Any]] = []
    for spec in vo2_specs:
        age = spec["age_years"]
        target_hrmax = tanaka_hrmax(age)
        hr_limit = target_hrmax * PRIMARY_HR_CEILING
        stage_objs = []
        eligible: list[tuple[float, float, float]] = []
        truncated = False
        for sp, inc, hr, dur in spec["stages"]:
            stage_vo2 = acsm_running_vo2(sp, inc)
            stage_objs.append(
                {
                    "speed_kmh": sp,
                    "incline_percent": inc,
                    "mean_hr_bpm": hr,
                    "duration_seconds": dur,
                    "expected_stage_vo2_ml_kg_min": round(stage_vo2, 10),
                }
            )
            if not truncated:
                if hr > hr_limit:
                    truncated = True
                elif sp > ACSM_MIN_SPEED_KMH and hr >= MIN_STAGE_HR_BPM:
                    eligible.append((sp, inc, hr))

        base: dict[str, Any] = {
            "id": spec["id"],
            "description": spec["description"],
            "age_years": age,
            "assumed_max_hr_bpm": round(target_hrmax, 10),
            "hr_ceiling_fraction": PRIMARY_HR_CEILING,
            "min_hr_span_bpm": PRIMARY_HR_SPAN_BPM,
            "min_stages": PRIMARY_MIN_STAGES,
            "is_teen_exploratory": age < 18.0,
            "stages": stage_objs,
            "eligible_stage_count": len(eligible),
        }

        if len(eligible) < PRIMARY_MIN_STAGES:
            base.update(
                {
                    "expected_status": "insufficient_data",
                    "expected_rejection_reason": "insufficient_stages",
                    "heart_rate_span_bpm": (
                        round(max(h for _, _, h in eligible) - min(h for _, _, h in eligible), 10)
                        if eligible
                        else 0.0
                    ),
                    "slope": None,
                    "intercept": None,
                    "r_squared": None,
                    "vo2_estimate": None,
                }
            )
        else:
            xs = [h for _, _, h in eligible]
            ys = [acsm_running_vo2(sp, inc) for sp, inc, _ in eligible]
            span = max(xs) - min(xs)
            slope, intercept, r_sq = ols_simple(xs, ys)
            if span < PRIMARY_HR_SPAN_BPM:
                base.update(
                    {
                        "expected_status": "insufficient_data",
                        "expected_rejection_reason": "hr_span_below_min",
                        "heart_rate_span_bpm": round(span, 10),
                        "slope": round(slope, 10),
                        "intercept": round(intercept, 10),
                        "r_squared": round(r_sq, 10),
                        "vo2_estimate": None,
                    }
                )
            elif slope <= 0.0:
                base.update(
                    {
                        "expected_status": "insufficient_data",
                        "expected_rejection_reason": "non_positive_slope",
                        "heart_rate_span_bpm": round(span, 10),
                        "slope": round(slope, 10),
                        "intercept": round(intercept, 10),
                        "r_squared": round(r_sq, 10),
                        "vo2_estimate": None,
                    }
                )
            else:
                vo2_est = slope * target_hrmax + intercept
                base.update(
                    {
                        "expected_status": "available",
                        "expected_rejection_reason": None,
                        "heart_rate_span_bpm": round(span, 10),
                        "slope": round(slope, 10),
                        "intercept": round(intercept, 10),
                        "r_squared": round(r_sq, 10),
                        "vo2_estimate": round(vo2_est, 10),
                    }
                )
        vo2_vectors.append(base)

    # 3 synthetic HR-speed deflection vectors (strictly constructed, zero raw data)
    lt_specs: list[dict[str, Any]] = [
        {
            "id": "lt_exact_hinge_deflection_8stage",
            "description": "Exact noiseless downward hinge at 15.0 km/h (slope1=6.0, slope2=2.5 bpm/(km/h)).",
            "stages": [
                (11.0, 140.0),
                (12.0, 146.0),
                (13.0, 152.0),
                (14.0, 158.0),
                (15.0, 164.0),
                (16.0, 166.5),
                (17.0, 169.0),
                (18.0, 171.5),
            ],
        },
        {
            "id": "lt_noisy_hinge_deflection_7stage",
            "description": "Realistic 7-stage incremental curve with mild HR noise and downward deflection near 14.0 km/h.",
            "stages": [
                (10.0, 132.5),
                (11.0, 139.0),
                (12.0, 147.0),
                (13.0, 154.0),
                (14.0, 161.5),
                (15.0, 165.0),
                (16.0, 167.5),
            ],
        },
        {
            "id": "lt_reject_no_downward_deflection",
            "description": "Strictly linear/upward-curving 6-stage HR response; no downward deflection exists.",
            "stages": [
                (10.0, 130.0),
                (11.0, 136.0),
                (12.0, 142.0),
                (13.0, 149.0),
                (14.0, 157.0),
                (15.0, 166.0),
            ],
        },
    ]

    lt_vectors: list[dict[str, Any]] = []
    for spec in lt_specs:
        fit = fit_hr_speed_deflection(spec["stages"], mode="knots")
        stage_objs = [
            {
                "speed_kmh": sp,
                "speed_mps": round(sp / 3.6, 10),
                "mean_hr_bpm": hr,
            }
            for sp, hr in spec["stages"]
        ]
        if fit is None:
            lt_vectors.append(
                {
                    "id": spec["id"],
                    "description": spec["description"],
                    "method": "continuous_piecewise_2segment_ols_interior_knots",
                    "stages": stage_objs,
                    "expected_status": "insufficient_data",
                    "expected_rejection_reason": "no_downward_deflection",
                    "lt_speed_kmh": None,
                    "lt_speed_mps": None,
                    "lt_hr_bpm": None,
                    "slope1_bpm_per_kmh": None,
                    "slope2_bpm_per_kmh": None,
                    "deflection_confidence": None,
                }
            )
        else:
            lt_vectors.append(
                {
                    "id": spec["id"],
                    "description": spec["description"],
                    "method": "continuous_piecewise_2segment_ols_interior_knots",
                    "stages": stage_objs,
                    "expected_status": "available",
                    "expected_rejection_reason": None,
                    "lt_speed_kmh": round(fit["knot_speed_kmh"], 10),
                    "lt_speed_mps": round(fit["knot_speed_mps"], 10),
                    "lt_hr_bpm": round(fit["knot_hr_bpm"], 10),
                    "slope1_bpm_per_kmh": round(fit["slope1_bpm_per_kmh"], 10),
                    "slope2_bpm_per_kmh": round(fit["slope2_bpm_per_kmh"], 10),
                    "sse_single": round(fit["sse_single"], 10),
                    "sse_piecewise": round(fit["sse_piecewise"], 10),
                    "deflection_confidence": round(fit["deflection_confidence"], 10),
                }
            )

    return {
        "schema_version": "1.0.0",
        "provenance": "STRICTLY synthetic/constructed mathematical verification vectors (zero raw participant data).",
        "parity_tolerance": 1e-6,
        "formulas": {
            "acsm_running_vo2_ml_kg_min": "3.5 + 0.2 * (speed_kmh * 1000 / 60) + 0.9 * (speed_kmh * 1000 / 60) * (incline_percent / 100)",
            "tanaka_hrmax_bpm": "208.0 - 0.7 * age_years",
            "hrdp_hinge_model": "HR(s) = intercept + slope1 * s + (slope2 - slope1) * max(0, s - c), searching c over interior observed stage speeds, requiring slope1 > 0 and slope2 < slope1",
            "hrdp_deflection_confidence": "clamp((sse_single - sse_piecewise) / sse_single, 0, 1)",
        },
        "vo2_vectors": vo2_vectors,
        "lactate_deflection_vectors": lt_vectors,
    }


def main() -> int:
    zip_path, meta, actual_md5 = fetch_and_verify_zenodo(CACHE_DIR)
    print(f"Verified archive: {zip_path.name} (MD5: {actual_md5})")

    schema, records = load_dublin_dataset(zip_path)
    vo2_suite = run_vo2_suite(records)
    lt_suite = run_lactate_threshold_suite(records)

    summary: dict[str, Any] = {
        "schema_version": "1.0.0",
        "generated_utc": datetime.datetime.now(datetime.timezone.utc).strftime(
            "%Y-%m-%dT%H:%M:%SZ"
        ),
        "dataset": {
            "title": meta["metadata"]["title"],
            "doi": ZENODO_DOI,
            "license": meta["metadata"]["license"]["id"],
            "publication_date": meta["metadata"]["publication_date"],
            "archive_filename": meta["files"][0]["key"],
            "archive_size_bytes": meta["files"][0]["size"],
            "archive_md5": actual_md5,
            "creators": [c["name"] for c in meta["metadata"]["creators"]],
            "data_governance": (
                "Aggregate metrics only. Zero raw participant records, identifiers, "
                "or individual test rows are stored in this file."
            ),
        },
        "dataset_schema": schema,
        "vo2_max_evaluation": vo2_suite,
        "lactate_threshold_evaluation": lt_suite,
    }

    SUMMARY_JSON_PATH.parent.mkdir(parents=True, exist_ok=True)
    SUMMARY_JSON_PATH.write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")

    parity = build_parity_vectors()
    PARITY_FIXTURE_PATH.parent.mkdir(parents=True, exist_ok=True)
    PARITY_FIXTURE_PATH.write_text(json.dumps(parity, indent=2) + "\n", encoding="utf-8")

    # Concise stdout verification summary
    cc = vo2_suite["cohort_counts"]
    ma = vo2_suite["models"]["model_a_tanaka_multistage"]["metrics_common_cohort"]
    mb = vo2_suite["models"]["model_b_fox_multistage"]["metrics_common_cohort"]
    mc = vo2_suite["models"]["model_c_swain_singlestage"]["metrics_common_cohort"]
    print(f"\nRunning tests: total={cc['n_total_running']}, qc_valid_adult={cc['n_qc_valid_adult']}, eligible_primary={cc['n_eligible_primary']}")
    print(f"Model A (Tanaka Multi, n={ma['n']}): bias={ma['mean_bias']:+.3f}, MAE={ma['mae']:.3f}, MAPE={ma['mape_percent']:.2f}%, RMSE={ma['rmse']:.3f}, LoA=[{ma['bland_altman_loa_lower']:.2f}, {ma['bland_altman_loa_upper']:.2f}], w5={ma['within_5_count']}/{ma['n']} ({ma['within_5_percent']:.1f}%), over={ma['overestimated_percent']:.1f}%, r={ma['pearson_r']:.4f}")
    print(f"Model B (Fox Multi,    n={mb['n']}): bias={mb['mean_bias']:+.3f}, MAE={mb['mae']:.3f}, MAPE={mb['mape_percent']:.2f}%, RMSE={mb['rmse']:.3f}, LoA=[{mb['bland_altman_loa_lower']:.2f}, {mb['bland_altman_loa_upper']:.2f}], w5={mb['within_5_count']}/{mb['n']} ({mb['within_5_percent']:.1f}%), over={mb['overestimated_percent']:.1f}%, r={mb['pearson_r']:.4f}")
    print(f"Model C (Swain Single, n={mc['n']}): bias={mc['mean_bias']:+.3f}, MAE={mc['mae']:.3f}, MAPE={mc['mape_percent']:.2f}%, RMSE={mc['rmse']:.3f}, LoA=[{mc['bland_altman_loa_lower']:.2f}, {mc['bland_altman_loa_upper']:.2f}], w5={mc['within_5_count']}/{mc['n']} ({mc['within_5_percent']:.1f}%), over={mc['overestimated_percent']:.1f}%, r={mc['pearson_r']:.4f}")

    lt_all = lt_suite["all_eligible_knots"]
    print(f"\nLactate Threshold (all eligible >=5 stages, n={lt_all['eligible_tests']}): HRDP detected={lt_all['counts']['hrdp_detected']} ({lt_all['hrdp_detection_rate_percent']:.1f}%)")
    for k in ("hrdp_vs_obla_4_0", "hrdp_vs_modified_dmax", "hrdp_vs_lab_tlac", "proxy_85_tanaka_vs_obla_4_0", "proxy_85_tanaka_vs_modified_dmax", "proxy_85_tanaka_vs_lab_tlac"):
        c = lt_all["comparisons"][k]
        print(f"  {k} (n={c['n']}): sp_bias={c['speed_bias_kmh']:+.2f}, sp_MAE={c['speed_mae_kmh']:.2f} km/h, hr_bias={c['hr_bias_bpm']:+.1f}, hr_MAE={c['hr_mae_bpm']:.1f} bpm, r_sp={c['speed_pearson_r']:.3f}")

    print(f"\nWrote {SUMMARY_JSON_PATH}")
    print(f"Wrote {PARITY_FIXTURE_PATH}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
