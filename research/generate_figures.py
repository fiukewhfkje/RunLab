"""Regenerate the four vector figures from the two published aggregate summaries."""

import json
from html import escape
from pathlib import Path

ROOT = Path(__file__).resolve().parent
OUT = ROOT / "figures"
INK, MUTED, GRID = "#152c40", "#415971", "#d6e0e8"
BLUE, ORANGE, GREEN = "#006da8", "#b74700", "#007660"
CREDIT = "Trinity College Dublin Dataset (doi:10.5281/zenodo.10841412, CC BY 4.0)"


class Figure:
    def __init__(self, title, summary):
        self.elements = [
            '<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="700" '
            'viewBox="0 0 1200 700" role="img" aria-labelledby="title desc">',
            f'<title id="title">{escape(title)}</title><desc id="desc">{escape(summary)}</desc>',
            '<rect width="1200" height="700" fill="white"/>',
            '<g font-family="Helvetica Neue,Arial,sans-serif" style="font-variant-numeric:tabular-nums">',
        ]
        self.text(42, 54, title, 33, bold=True)
        self.text(42, 90, summary, 20, MUTED)

    def text(self, x, y, label, size=18, color=INK, anchor="start", bold=False):
        self.elements.append(
            f'<text x="{x:g}" y="{y:g}" fill="{color}" font-size="{size}" '
            f'text-anchor="{anchor}" font-weight="{700 if bold else 400}">{escape(str(label))}</text>'
        )

    def line(self, x, y, x2, y2, color=GRID, width=1):
        self.elements.append(
            f'<path d="M{x:g} {y:g}L{x2:g} {y2:g}" stroke="{color}" stroke-width="{width}"/>'
        )

    def bar(self, x, y, width, color, height=20):
        self.elements.append(
            f'<rect x="{min(x, x + width):g}" y="{y - height / 2:g}" '
            f'width="{abs(width):g}" height="{height}" fill="{color}"/>'
        )

    def legend(self, x, y, label, color):
        self.bar(x, y - 6, 16, color, 16)
        self.text(x + 26, y, label, 19, bold=True)

    def scale(self, origin, unit, ticks, top=176, bottom=540):
        for tick in ticks:
            x = origin + tick * unit
            self.line(x, top, x, bottom, GRID if tick else MUTED, 1 if tick else 2)
            self.text(x, bottom + 27, str(tick).replace("-", "−"), 17, MUTED, "middle")

    def value(self, origin, y, unit, value, color, signed=False):
        self.bar(origin, y, unit * value, color)
        label = format(value, "+.2f" if signed else ".2f").replace("-", "−")
        x = origin + unit * value
        self.text(x + (9 if value >= 0 else -9), y + 6, label, 18, color,
                  "start" if value >= 0 else "end", True)

    def save(self, name, note, color=MUTED):
        self.text(42, 618, note, 18, color)
        self.line(42, 644, 1158, 644)
        self.text(42, 677, CREDIT, 16, MUTED)
        self.text(1158, 677, "RunLab   /   Biomedical engineering", 16, MUTED, "end")
        (OUT / f"{name}.svg").write_text("\n".join(self.elements + ["</g></svg>", ""]), encoding="utf-8")


def models(adult, exploration):
    results = exploration["models_primary_comparison"] | exploration["secondary_mechanistic_and_hybrid_combos"]
    metrics = {key.split("_")[0]: row["oof_test_level"] for key, row in results.items()}
    metrics["Model C"] = adult["models"]["model_c_swain_singlestage"]["metrics_common_cohort"]
    labels = {"M1": "ACSM + Tanaka", "M2a": "ACSM + Gellish", "S3": "Léger + Nes",
              "M3a": "Léger + Tanaka", "M5": "EB ACSM", "M7b": "Ridge *", "Model C": "Swain"}
    n = metrics["M1"]["n"]
    fig = Figure("Estimating VO₂ max from submaximal stages",
                 f"Same {n} adult tests   /   Shorter bars indicate smaller errors or narrower limits of agreement.")
    fig.legend(318, 143, "Mean absolute error (mL/kg/min)", BLUE)
    fig.legend(752, 143, "95% Bland–Altman width (mL/kg/min)", GREEN)
    fig.scale(318, 27, range(0, 13, 3))
    fig.scale(752, 11.5, range(0, 31, 5))
    for i, (key, name) in enumerate(labels.items()):
        row = metrics[key]
        if row["n"] != n:
            raise ValueError(f"{key} has a different cohort size")
        y = 201 + 52 * i
        fig.text(42, y + 6, f"{key}   {name}", 19, ORANGE if key == "M7b" else INK, bold=True)
        width = row.get("loa_width", row["bland_altman_loa_upper"] - row["bland_altman_loa_lower"])
        fig.value(318, y, 27, row["mae"], BLUE)
        fig.value(752, y, 11.5, width, GREEN)
    probes = exploration["domain_shift_audit_synthetic_probes"]["probes"]
    shifts = [p["m7b_inflation_vs_m1"] for p in probes if p["mechanistic_m1_vo2"] in (38, 45)]
    fig.save("vo2_model_comparison",
             f"* Ridge fails the domain shift check. Synthetic recreational profiles score +{min(shifts):.2f} to +{max(shifts):.2f} above M1.", ORANGE)


def noise(sim):
    fig = Figure("How sensitive is VO₂ max to optical heart-rate noise?",
                 f"Simulated stage errors   /   {sim['n_tests_per_trial']} tests per trial   /   Mean absolute error of valid estimates (mL/kg/min)")
    methods = [("M1_ols_acsm", "M1  OLS", BLUE), ("M4_huber_acsm", "M4  Huber IRLS", ORANGE),
               ("M5_eb_acsm", "M5 Stabilized slope", GREEN)]
    panels = [("gaussian_only", "Gaussian noise only"),
              ("gaussian_plus_10bpm_outlier", "Gaussian + ±10 bpm cadence-lock outlier")]
    for panel, (key, title) in enumerate(panels):
        left = 42 + panel * 580
        fig.text(left, 142, title, 22, bold=True)
        for tick in range(5, 9):
            y = 398 - 74 * (tick - 5)
            fig.line(left + 170, y, left + 514, y)
            fig.text(left + 150, y + 6, tick, 17, MUTED, "end")
        fig.text(left, 447, "Noise σ (bpm)", 17, MUTED)
        for i, (model, label, color) in enumerate(methods):
            points = []
            row = 490 + i * 36
            fig.text(left + 18, row, label, 16, color, bold=True)
            for sigma in sim["sigmas_bpm"]:
                x = left + 192 + sigma * 51
                val = sim["regimes"][key][f"sigma_{sigma:g}bpm"][model]["valid_mae_mean"]
                points.append((x, 398 - 74 * (val - 5)))
                if i == 0:
                    fig.text(x, 447, f"{sigma:g}", 18, MUTED, "middle")
                fig.text(x, row, f"{val:.2f}", 18, color, "middle", True)
            coords = " ".join(f"{x:g},{y:g}" for x, y in points)
            dash = ("none", "7 5", "2 4")[i]
            fig.elements.append(f'<polyline points="{coords}" stroke="{color}" stroke-width="3" '
                                f'stroke-dasharray="{dash}" fill="none"/>')
            for x, y in points + [(left + 6, row - 6)]:
                if i == 0:
                    fig.elements.append(f'<circle cx="{x:g}" cy="{y:g}" r="7" fill="none" stroke="{color}" stroke-width="3"/>')
                elif i == 1:
                    fig.bar(x - 4, y, 8, color, 8)
                else:
                    fig.elements.append(f'<path d="M{x:g} {y-4:g}l6 10h-12Z" fill="{color}"/>')
    fig.save("optical_hr_noise_robustness",
             f"One random stage shifts by ±10 bpm in the right panel. Each noisy condition averages {sim['n_trials']} trials. No Watch data were used.")


def thresholds(comparisons):
    fig = Figure("How early do heart-rate proxies place lactate threshold?",
                 "Speed error relative to three laboratory definitions   /   Negative bias means a slower estimated threshold.")
    fig.legend(42, 140, "HRDP (HR–speed deflection)", BLUE)
    fig.legend(445, 140, "85% Tanaka proxy", ORANGE)
    fig.text(326, 201, "Mean absolute error (km/h)", 20, bold=True)
    fig.text(770, 201, "Signed bias (km/h)", 20, bold=True)
    fig.scale(326, 84, range(5), 218)
    fig.scale(1140, 84, range(-4, 1), 218)
    refs = [("obla_4_0", "OBLA 4.0"), ("modified_dmax", "Modified Dmax"), ("lab_tlac", "Lab Tlac")]
    for i, (key, label) in enumerate(refs):
        y = 273 + i * 105
        fig.text(42, y + 6, label, 20, bold=True)
        for method, offset, color in [("hrdp", -16, BLUE), ("proxy_85_tanaka", 16, ORANGE)]:
            row = comparisons[f"{method}_vs_{key}"]
            fig.text(297, y + offset + 6, f"n = {row['n']}", 17, color, "end")
            fig.value(326, y + offset, 84, row["speed_mae_kmh"], color)
            fig.value(1140, y + offset, 84, row["speed_bias_kmh"], color, True)
    fig.save("lactate_threshold_benchmark",
             "Each bar uses tests with both a detected proxy and a valid reference. Counts differ between comparisons.")


def strata(adult):
    fig = Figure("Where does the baseline VO₂ max model miss?",
                 "M1   /   ACSM + Tanaka   /   Age groups show error magnitude. Adult fitness thirds show error direction.")
    fig.legend(42, 142, "Age band · MAE (mL/kg/min)", BLUE)
    fig.legend(620, 142, "Fitness tertile · signed bias (mL/kg/min)", GREEN)
    fig.scale(240, 29, range(0, 11, 2))
    fig.scale(918, 51, range(-2, 5))
    ages = adult["stratification_age_model_a"]
    thirds = adult["stratification_fitness_tertiles_model_a"]
    for i, key in enumerate(["18-29", "30-44", "<18_exploratory_excluded_from_primary"]):
        y = 235 + 122 * i
        row = ages[key] if i < 2 else ages[key]["eligible_if_adult_gate_removed"]
        color = ORANGE if i == 2 else BLUE
        fig.text(42, y, ["18–29", "30–44", "<18 · Exploratory"][i], 19, color, bold=True)
        fig.text(42, y + 24, f"n = {row['n']}", 17, MUTED)
        fig.value(240, y, 29, row["mae"], color)
        group = thirds[["tertile_1_lowest", "tertile_2_middle", "tertile_3_highest"][i]]
        bounds = group["range_ml_kg_min"].replace(">=", "≥")
        fig.text(620, y, f"T{i+1}   {bounds}", 18, bold=True)
        fig.text(620, y + 24, f"n = {group['n']}", 17, MUTED)
        fig.value(918, y, 51, group["mean_bias"], GREEN, True)
    fig.save("age_fitness_stratification",
             "Counts refer to tests. Under-18 tests are excluded from the adult benchmark. T1 to T3 follow increasing lab VO₂ peak.")


def main():
    benchmark = json.loads((ROOT / "dublin_benchmark_summary.json").read_text(encoding="utf-8"))
    exploration = json.loads((ROOT / "vo2_model_exploration_summary.json").read_text(encoding="utf-8"))
    OUT.mkdir(exist_ok=True)
    adult = benchmark["vo2_max_evaluation"]
    models(adult, exploration)
    noise(exploration["monte_carlo_optical_hr_robustness"])
    thresholds(benchmark["lactate_threshold_evaluation"]["all_eligible_knots"]["comparisons"])
    strata(adult)


if __name__ == "__main__":
    main()
