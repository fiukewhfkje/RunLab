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

/// Verified aggregate benchmark figures reproduced from `research/evaluate_dublin.py`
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
