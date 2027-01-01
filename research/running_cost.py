"""Research candidates only. Grades are fractions, speeds in m/s."""
import math

END = math.tan(math.radians(5))
STARTS = {"smooth": 0.0, "delayed": 0.03, "terrain": 0.03}


def predict(speed, grade, model):
    if speed < 1.8 or grade < 0:
        raise ValueError("Requires unambiguous uphill or level running")
    base = 3.5 + 12 * speed
    alternate = 2.209 + 3.1633 * speed * 3.6
    uphill = 54 * speed * min(grade, 0.25)
    if model == "current":
        return base + uphill
    if model == "leger":
        return alternate + uphill
    if model in ("acsm_ratio", "leger_ratio"):
        g = min(0.30, grade)
        ratio = (((((155.4*g - 30.4)*g - 43.3)*g + 46.3)*g + 19.5)*g + 3.6) / 3.6
        level = base if model == "acsm_ratio" else alternate
        return 3.5 + (level - 3.5) * ratio
    start = STARTS[model]
    t = min(1, max(0, (grade - start) / (END - start)))
    weight = t * t * (3 - 2 * t)
    low = alternate + uphill
    high = predict(speed, grade, "leger_ratio") if model == "terrain" else base + uphill
    return low + (high - low) * weight


def patch_estimator(path, model):
    source = path.read_text()
    formula = "return 3.5 + 0.2 * v + 0.9 * v * g"
    if source.count(formula) != 1:
        raise RuntimeError("Recheck running cost implementation before replay")
    replacement = "return 2.209 + 3.1633 * speed * 3.6 + 0.9 * v * g"
    if model in STARTS:
        start = STARTS[model]
        high = ("3.5 + (flat - 3.5) * FlatEquivalentPaceEngine.costRatio(inclinePercent: grade)"
                if model == "terrain" else "3.5 + 0.2 * v + 0.9 * v * g")
        replacement = f"""let flat = 2.209 + 3.1633 * speed * 3.6
            let t = min(1.0, max(0.0, (g - {start}) / {END - start}))
            let weight = t * t * (3.0 - 2.0 * t)
            let low = flat + 0.9 * v * g
            let high = {high}
            return low + (high - low) * weight"""
    elif model in ("acsm_ratio", "leger_ratio"):
        net = "0.2 * v" if model == "acsm_ratio" else "2.209 + 3.1633 * speed * 3.6 - 3.5"
        replacement = f"return 3.5 + ({net}) * FlatEquivalentPaceEngine.costRatio(inclinePercent: grade)"
        source = source.replace("            let g = min(25.0, grade) / 100.0\n            " + formula, "            " + formula)
    elif model != "leger":
        raise ValueError(model)
    path.write_text(source.replace(formula, replacement))
