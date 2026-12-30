import Foundation

public struct DublinModelBenchmark: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let sampleCount: Int
    public let biasMLKgMin: Double
    public let maeMLKgMin: Double
    public let mapePercent: Double
    public let loaLowerMLKgMin: Double
    public let loaUpperMLKgMin: Double
    public let within5Percent: Double
    public let pearsonR: Double

    public init(
        id: String,
        name: String,
        sampleCount: Int,
        biasMLKgMin: Double,
        maeMLKgMin: Double,
        mapePercent: Double,
        loaLowerMLKgMin: Double,
        loaUpperMLKgMin: Double,
        within5Percent: Double,
        pearsonR: Double
    ) {
        self.id = id
        self.name = name
        self.sampleCount = sampleCount
        self.biasMLKgMin = biasMLKgMin
        self.maeMLKgMin = maeMLKgMin
        self.mapePercent = mapePercent
        self.loaLowerMLKgMin = loaLowerMLKgMin
        self.loaUpperMLKgMin = loaUpperMLKgMin
        self.within5Percent = within5Percent
        self.pearsonR = pearsonR
    }
}

public struct DublinLactateBenchmark: Sendable, Equatable, Identifiable {
    public let id: String
    public let comparisonLabel: String
    public let sampleCount: Int
    public let speedBiasKmh: Double
    public let speedMAEKmh: Double
    public let hrBiasBPM: Double
    public let hrMAEBPM: Double
    public let speedR: Double

    public init(
        id: String,
        comparisonLabel: String,
        sampleCount: Int,
        speedBiasKmh: Double,
        speedMAEKmh: Double,
        hrBiasBPM: Double,
        hrMAEBPM: Double,
        speedR: Double
    ) {
        self.id = id
        self.comparisonLabel = comparisonLabel
        self.sampleCount = sampleCount
        self.speedBiasKmh = speedBiasKmh
        self.speedMAEKmh = speedMAEKmh
        self.hrBiasBPM = hrBiasBPM
        self.hrMAEBPM = hrMAEBPM
        self.speedR = speedR
    }
}

public struct OpticalHRNoisePoint: Sendable, Equatable, Identifiable {
    public let id: String
    public let noiseSigmaBPM: Double
    public let includesOutlier: Bool
    public let olsMAE: Double
    public let huberMAE: Double
    public let stabilizedMAE: Double
    public let olsRejectedPercent: Double
    public let stabilizedRejectedPercent: Double

    public init(
        id: String,
        noiseSigmaBPM: Double,
        includesOutlier: Bool,
        olsMAE: Double,
        huberMAE: Double,
        stabilizedMAE: Double,
        olsRejectedPercent: Double,
        stabilizedRejectedPercent: Double
    ) {
        self.id = id
        self.noiseSigmaBPM = noiseSigmaBPM
        self.includesOutlier = includesOutlier
        self.olsMAE = olsMAE
        self.huberMAE = huberMAE
        self.stabilizedMAE = stabilizedMAE
        self.olsRejectedPercent = olsRejectedPercent
        self.stabilizedRejectedPercent = stabilizedRejectedPercent
    }
}

public struct DomainShiftAuditItem: Sendable, Equatable, Identifiable {
    public let id: String
    public let modelName: String
    public let dublinOOFMAE: Double
    public let recreational38Prediction: Double
    public let recreational38Bias: Double
    public let verdict: String

    public init(
        id: String,
        modelName: String,
        dublinOOFMAE: Double,
        recreational38Prediction: Double,
        recreational38Bias: Double,
        verdict: String
    ) {
        self.id = id
        self.modelName = modelName
        self.dublinOOFMAE = dublinOOFMAE
        self.recreational38Prediction = recreational38Prediction
        self.recreational38Bias = recreational38Bias
        self.verdict = verdict
    }
}

/// Verified aggregate benchmark figures reproduced from `research/evaluate_dublin.py`
/// and `research/vo2_model_exploration_summary.json`
/// against Trinity College Dublin Human Performance Laboratory Graded Incremental Test Data
/// (doi:10.5281/zenodo.10841412, CC BY 4.0). Aggregate metrics only; zero participant data.
public enum DublinBenchmarkReference {
    public static let datasetDOI = "10.5281/zenodo.10841412"
    public static let license = "CC BY 4.0"
    public static let totalRunningTests = 284
    public static let eligiblePrimaryAdultTests = 141
    public static let uniquePrimarySubjects = 100
    public static let teenExploratoryEligibleTests = 10
    public static let teenExploratoryMAEMLKgMin = 8.82
    public static let teenExploratoryMAPEPercent = 13.45

    public static let vo2Models: [DublinModelBenchmark] = [
        DublinModelBenchmark(
            id: "model_a_tanaka",
            name: "Multi-Stage ACSM + Tanaka (Primary)",
            sampleCount: 141,
            biasMLKgMin: 1.47,
            maeMLKgMin: 5.33,
            mapePercent: 8.20,
            loaLowerMLKgMin: -11.99,
            loaUpperMLKgMin: 14.92,
            within5Percent: 55.3,
            pearsonR: 0.620
        ),
        DublinModelBenchmark(
            id: "model_b_fox",
            name: "Multi-Stage ACSM + Fox HRmax",
            sampleCount: 141,
            biasMLKgMin: 2.87,
            maeMLKgMin: 5.89,
            mapePercent: 9.12,
            loaLowerMLKgMin: -10.67,
            loaUpperMLKgMin: 16.42,
            within5Percent: 50.4,
            pearsonR: 0.627
        ),
        DublinModelBenchmark(
            id: "model_c_swain",
            name: "Single-Stage ACSM + Swain",
            sampleCount: 141,
            biasMLKgMin: 10.06,
            maeMLKgMin: 10.76,
            mapePercent: 16.97,
            loaLowerMLKgMin: -3.96,
            loaUpperMLKgMin: 24.07,
            within5Percent: 18.4,
            pearsonR: 0.613
        )
    ]

    public static let bestMechanisticFlatModel = DublinModelBenchmark(
        id: "s3_leger_mercier_nes",
        name: "S3: Léger–Mercier + Nes (Flat Only)",
        sampleCount: 141,
        biasMLKgMin: -1.18,
        maeMLKgMin: 5.22,
        mapePercent: 7.89,
        loaLowerMLKgMin: -14.60,
        loaUpperMLKgMin: 12.24,
        within5Percent: 59.6,
        pearsonR: 0.616
    )

    public static let opticalHRNoisePoints: [OpticalHRNoisePoint] = [
        OpticalHRNoisePoint(
            id: "gaussian_sigma_0",
            noiseSigmaBPM: 0,
            includesOutlier: false,
            olsMAE: 5.334,
            huberMAE: 5.342,
            stabilizedMAE: 5.267,
            olsRejectedPercent: 0.0,
            stabilizedRejectedPercent: 0.0
        ),
        OpticalHRNoisePoint(
            id: "gaussian_sigma_2",
            noiseSigmaBPM: 2,
            includesOutlier: false,
            olsMAE: 5.603,
            huberMAE: 5.607,
            stabilizedMAE: 5.307,
            olsRejectedPercent: 0.0,
            stabilizedRejectedPercent: 0.0
        ),
        OpticalHRNoisePoint(
            id: "gaussian_sigma_4",
            noiseSigmaBPM: 4,
            includesOutlier: false,
            olsMAE: 6.083,
            huberMAE: 6.079,
            stabilizedMAE: 5.295,
            olsRejectedPercent: 0.03,
            stabilizedRejectedPercent: 0.0
        ),
        OpticalHRNoisePoint(
            id: "gaussian_sigma_6",
            noiseSigmaBPM: 6,
            includesOutlier: false,
            olsMAE: 6.625,
            huberMAE: 6.634,
            stabilizedMAE: 5.339,
            olsRejectedPercent: 0.33,
            stabilizedRejectedPercent: 0.0
        ),
        OpticalHRNoisePoint(
            id: "outlier_sigma_0",
            noiseSigmaBPM: 0,
            includesOutlier: true,
            olsMAE: 6.566,
            huberMAE: 6.478,
            stabilizedMAE: 5.364,
            olsRejectedPercent: 0.0,
            stabilizedRejectedPercent: 0.0
        ),
        OpticalHRNoisePoint(
            id: "outlier_sigma_2",
            noiseSigmaBPM: 2,
            includesOutlier: true,
            olsMAE: 6.714,
            huberMAE: 6.675,
            stabilizedMAE: 5.383,
            olsRejectedPercent: 0.04,
            stabilizedRejectedPercent: 0.0
        ),
        OpticalHRNoisePoint(
            id: "outlier_sigma_4",
            noiseSigmaBPM: 4,
            includesOutlier: true,
            olsMAE: 6.927,
            huberMAE: 6.908,
            stabilizedMAE: 5.369,
            olsRejectedPercent: 0.37,
            stabilizedRejectedPercent: 0.0
        ),
        OpticalHRNoisePoint(
            id: "outlier_sigma_6",
            noiseSigmaBPM: 6,
            includesOutlier: true,
            olsMAE: 7.224,
            huberMAE: 7.266,
            stabilizedMAE: 5.420,
            olsRejectedPercent: 1.11,
            stabilizedRejectedPercent: 0.0
        )
    ]

    public static let domainShiftWarnings: [DomainShiftAuditItem] = [
        DomainShiftAuditItem(
            id: "m7_ctrl",
            modelName: "M7-ctrl: Ridge(M1 only)",
            dublinOOFMAE: 4.814,
            recreational38Prediction: 48.28,
            recreational38Bias: 10.28,
            verdict: "Rejected — elite-cohort mean shrinkage inflates VO₂ 38 by +10.28 mL/kg/min"
        ),
        DomainShiftAuditItem(
            id: "m7a_ridge_minimal",
            modelName: "M7a: Ridge minimal (watch + treadmill)",
            dublinOOFMAE: 4.928,
            recreational38Prediction: 50.32,
            recreational38Bias: 12.32,
            verdict: "Rejected — severe recreational domain-shift bias (+12.32 mL/kg/min)"
        ),
        DomainShiftAuditItem(
            id: "m7b_ridge_full",
            modelName: "M7b: Ridge full (Apple Health)",
            dublinOOFMAE: 4.569,
            recreational38Prediction: 47.29,
            recreational38Bias: 9.29,
            verdict: "Rejected — cohort shrinkage inflates VO₂ 38 by +9.29 mL/kg/min"
        )
    ]

    public static let lactateDetectionRatePercent = 91.1
    public static let lactateBenchmarks: [DublinLactateBenchmark] = [
        DublinLactateBenchmark(
            id: "hrdp_vs_obla",
            comparisonLabel: "HR Deflection vs. OBLA 4.0 mmol/L",
            sampleCount: 251,
            speedBiasKmh: -2.23,
            speedMAEKmh: 2.28,
            hrBiasBPM: -12.3,
            hrMAEBPM: 13.5,
            speedR: 0.824
        ),
        DublinLactateBenchmark(
            id: "hrdp_vs_dmax",
            comparisonLabel: "HR Deflection vs. Modified Dmax",
            sampleCount: 256,
            speedBiasKmh: -1.56,
            speedMAEKmh: 1.76,
            hrBiasBPM: -8.7,
            hrMAEBPM: 10.7,
            speedR: 0.820
        ),
        DublinLactateBenchmark(
            id: "hrdp_vs_tlac",
            comparisonLabel: "HR Deflection vs. Lab Tlac",
            sampleCount: 254,
            speedBiasKmh: -1.23,
            speedMAEKmh: 1.58,
            hrBiasBPM: -6.3,
            hrMAEBPM: 9.4,
            speedR: 0.815
        )
    ]
}
