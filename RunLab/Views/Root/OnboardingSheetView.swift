import RunLabCore
import SwiftUI

struct OnboardingSheetView: View {
    let healthService: HealthKitService
    var isPreview = false
    let onAuthorized: () -> Void

    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 36
    @State private var isRequesting = false
    @State private var requestFailed = false
    @State private var showingSimulatedHealthPrompt = false

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: RunLabSpacing.lg) {
                    Image(systemName: "figure.run")
                        .font(.system(size: iconSize, weight: .semibold))
                        .foregroundStyle(RunLabTheme.tint)
                        .frame(width: 72, height: 72)
                        .background(RunLabTheme.tint.opacity(0.14), in: Circle())
                        .accessibilityHidden(true)
                    VStack(spacing: RunLabSpacing.sm) {
                        Text("RunLab")
                            .font(.largeTitle.bold())
                            .fontDesign(.rounded)
                            .accessibilityAddTraits(.isHeader)
                        Text("Treadmill analytics for Apple Watch.")
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
                        featureRow("Apple Watch Workouts", systemImage: "applewatch")
                        featureRow("Heart Rate & VO₂ Max", systemImage: "heart.fill")
                        featureRow("Syncs with Apple Health", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .padding(.vertical, RunLabSpacing.xl)
                    if requestFailed {
                        Text("Couldn't open Apple Health. Try again or check Health permissions.")
                            .font(.callout)
                            .foregroundStyle(RunLabTheme.warning)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
                .padding(RunLabSpacing.xl)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if isPreview {
                Button("Close", action: onAuthorized)
                    .frame(minWidth: 44, minHeight: 44)
                    .padding(.horizontal, RunLabSpacing.xl)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .background(RunLabTheme.canvasBackground)
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                if isPreview {
                    showingSimulatedHealthPrompt = true
                    return
                }
                isRequesting = true
                Task {
                    defer { isRequesting = false }
                    switch try? await healthService.requestReadAuthorization() {
                    case .requested, .notAvailableOnDevice:
                        onAuthorized()
                    default:
                        requestFailed = true
                    }
                }
            } label: {
                HStack(spacing: RunLabSpacing.sm) {
                    if isRequesting { ProgressView().tint(RunLabTheme.onTint) }
                    Text(requestFailed ? "Try Again" : "Connect Apple Health")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(RunLabPrimaryButtonStyle())
            .disabled(isRequesting)
            .padding(RunLabSpacing.xl)
            .background(RunLabTheme.canvasBackground)
        }
        .background(RunLabTheme.canvasBackground.ignoresSafeArea())
        .sheet(isPresented: $showingSimulatedHealthPrompt) {
            HealthAccessPreviewSheet {
                showingSimulatedHealthPrompt = false
                onAuthorized()
            }
        }
    }

    private func featureRow(_ title: String, systemImage: String) -> some View {
        HStack(spacing: RunLabSpacing.md) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(RunLabTheme.tint)
                .frame(width: 28, alignment: .center)
                .accessibilityHidden(true)

            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
        }
    }
}

private struct HealthAccessPreviewSheet: View {
    let onFinish: () -> Void
    private static let readNames = Set(HealthKitService.readGroups.flatMap { $0.topics.map(\.name) })
    private static let writeNames = Set(HealthKitService.writeTopics.map(\.name))
    @State private var reads = readNames
    @State private var writes = writeNames
    @State private var showingHistory = false
    @State private var allHistory = true

    var body: some View {
        NavigationStack {
            page(history: false)
                .navigationDestination(isPresented: $showingHistory) { page(history: true) }
        }
        .tint(.blue)
    }

    private func page(history: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 18) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 33))
                        .foregroundStyle(LinearGradient(colors: [.pink, .red], startPoint: .top, endPoint: .bottom))
                        .frame(width: 80, height: 80, alignment: .topTrailing)
                        .offset(x: -10, y: 10)
                        .background(.white, in: RoundedRectangle(cornerRadius: 18))
                    Image(systemName: "arrow.right").font(.title)
                    Image(uiImage: UIImage(named: "AppIcon60x60") ?? UIImage())
                        .resizable().frame(width: 80, height: 80)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                }
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
                .padding(.top, 18)
                .padding(.bottom, 40)

                VStack(alignment: .leading, spacing: 2) {
                    Text(history ? "How much data would you like to share with “RunLab”?" : "Allow “RunLab” to access your Health data?")
                        .bold().accessibilityAddTraits(.isHeader)
                    Text(history ? "Choose how much data you’d like to include for the Health topics you selected." : "Choose which Health data you’d like to share with this app.")
                        .foregroundStyle(.secondary)
                }
                .font(.title2)
                .padding(.horizontal, 16)
                .padding(.bottom, 20)

                if history {
                    historyChoice(false, "Past 30 Days and Future Data", "Recorded data from the past 30 days and future data will be shared.")
                    historyChoice(true, "All Recorded Data and Future Data", "All recorded data and future data will be shared.")
                        .padding(.top, 10)
                } else {
                    let count = reads.count + writes.count
                    Button {
                        reads = count == 0 ? Self.readNames : []
                        writes = count == 0 ? Self.writeNames : []
                    } label: {
                        Text(count == 0 ? "Select All Topics" : count == 1 ? "Deselect 1 Topic" : "Deselect \(count) Topics")
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .padding(.horizontal, 20)
                            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: Capsule())
                    }
                    explanation("Write Access", "NSHealthUpdateUsageDescription")
                    group("Heart and Lungs", HealthKitService.writeTopics, $writes)
                    explanation("Read Access", "NSHealthShareUsageDescription")
                    ForEach(HealthKitService.readGroups, id: \.name) { section in
                        group(section.name, section.topics, $reads)
                    }
                }
                VStack(spacing: 8) {
                    Button(history || reads.isEmpty ? "Allow" : "Continue") {
                        if history || reads.isEmpty { onFinish() } else { showingHistory = true }
                    }
                    .disabled(reads.isEmpty && writes.isEmpty)
                    .opacity(reads.isEmpty && writes.isEmpty ? 0.45 : 1)
                    .buttonStyle(AccessButton(primary: true))
                    Button("Don’t Allow", action: onFinish)
                        .buttonStyle(AccessButton(primary: false))
                }
                .padding(.horizontal, 16)
                .padding(.top, history ? 66 : 34)
                .padding(.bottom, 24)
            }
            .padding(.horizontal, 22)
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Health Access")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Text("Preview").font(.caption).foregroundStyle(.secondary)
                    .accessibilityLabel("Preview only. No permissions will change.")
            }
        }
    }

    private func explanation(_ title: String, _ key: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text("App Explanation: " + (Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 24)
    }

    private func group(_ name: String, _ topics: [HealthKitService.Topic], _ selection: Binding<Set<String>>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(name).bold().padding(.leading, 20).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(topics, id: \.name) { topic in
                    if topic.name != topics.first?.name { Divider().padding(.leading, 58) }
                    Toggle(isOn: Binding(
                        get: { selection.wrappedValue.contains(topic.name) },
                        set: { enabled in
                            if enabled { selection.wrappedValue.insert(topic.name) }
                            else { selection.wrappedValue.remove(topic.name) }
                        }
                    )) {
                        HStack(spacing: 14) {
                            Image(systemName: name == "Movement" ? "figure.run" : name == "Heart and Lungs" ? "lungs.fill" : "person.fill")
                                .font(.title3.bold())
                                .foregroundStyle(name == "Movement" ? Color.orange : name == "Heart and Lungs" ? .pink : .purple)
                                .frame(width: 26)
                                .accessibilityHidden(true)
                            Text(topic.name).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(.green)
                    .frame(minHeight: 52)
                    .padding(.horizontal, 18)
                }
            }
            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 26))
        }
        .padding(.top, 28)
    }

    private func historyChoice(_ all: Bool, _ title: String, _ detail: String) -> some View {
        Button { allHistory = all } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).bold()
                Text(detail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 26))
            .overlay {
                if allHistory == all { RoundedRectangle(cornerRadius: 26).strokeBorder(.blue, lineWidth: 2) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(allHistory == all ? .isSelected : [])
    }

    private struct AccessButton: ButtonStyle {
        let primary: Bool
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.font(.headline)
                .foregroundStyle(primary ? Color.white : .primary)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(primary ? Color.blue : Color(uiColor: .systemGray4), in: Capsule())
                .opacity(configuration.isPressed ? 0.65 : 1)
        }
    }
}
