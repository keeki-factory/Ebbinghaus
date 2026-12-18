//
//  ResultView.swift
//  Ebbinghaus
//

import SwiftUI
import Charts
import UIKit
import UserNotifications

private enum ResultAlert: Identifiable {
    case shareHelp
    case sendFailure(String)

    var id: String {
        switch self {
        case .shareHelp:
            "shareHelp"
        case .sendFailure:
            "sendFailure"
        }
    }
}

struct ResultView: View {
    @Binding var path: NavigationPath
    let resultViewData: ResultViewData

    @State private var expandedProblems: Set<UUID> = []
    @State private var activeAlert: ResultAlert?
    @State private var isSending = false
    @State private var didAttemptSend = false
    @State private var didSendResult = false
    @State private var didRevealDetails = false
    @State private var chartProgress = 0.0
    @State private var accuracyHistory: [CorrectRateRecord] = []

    private let repository = SupaProblemRepository()

    private var nextDateText: String? {
        guard let next = resultViewData.next else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = String(localized: "result.feedback4.dateFormatter")
        return formatter.string(from: next)
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: didRevealDetails ? 28 : 0) {
                        header
                            .frame(maxWidth: .infinity)
                            .frame(
                                minHeight: didRevealDetails
                                    ? 0
                                    : max(geometry.size.height - 120, 0),
                                alignment: didRevealDetails ? .top : .center
                            )

                        if didRevealDetails {
                            VStack(spacing: 28) {
                                summaryCards
                                accuracyTrend
                                incorrectProblems
                            }
                            .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, didRevealDetails ? 36 : 0)
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)

                footer
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeInOut(duration: 0.8), value: didRevealDetails)
        }
        .background(Color(red: 0.91, green: 0.95, blue: 1).ignoresSafeArea())
        .navigationBarBackButtonHidden(true)
        .overlay {
            if isSending {
                Rectangle()
                    .fill(.black.opacity(0.25))
                    .ignoresSafeArea()
                ProgressView()
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .alert(item: $activeAlert) { alert in
            switch alert {
            case .shareHelp:
                Alert(
                    title: Text(String(localized: "result.shareHelpTitle")),
                    message: Text(String(localized: "result.shareHelpMessage")),
                    dismissButton: .default(Text("OK"))
                )
            case .sendFailure(let message):
                Alert(
                    title: Text(String(localized: "result.sendErrorTitle")),
                    message: Text(message),
                    primaryButton: .default(Text(String(localized: "result.retry"))) {
                        Task { await sendResult() }
                    },
                    secondaryButton: .cancel(Text("OK"))
                )
            }
        }
        .task {
            guard !didAttemptSend else { return }
            didAttemptSend = true
            await sendResult()
        }
        .task {
            await revealDetailsAfterDelay()
        }
    }

    private var header: some View {
        VStack(spacing: 0) {
            Text(String(localized: "result.finish"))
                .font(.system(size: 48, weight: .regular, design: .serif))
            Text(String(localized: "result.text"))
                .font(.system(size: 16, weight: .regular, design: .serif))

            HStack(spacing: 14) {
                ForEach(1...5, id: \.self) { index in
                    Circle()
                        .fill(phaseColor(for: index))
                        .frame(width: 42, height: 42)
                        .shadow(color: .black.opacity(0.2), radius: 3, y: 3)
                }
            }
            .padding(.top, 36)

            if let nextDateText {
                Text("Next : \(nextDateText)")
                    .font(.system(size: 16, weight: .regular, design: .serif))
                    .foregroundStyle(.secondary)
                    .padding(.top, 14)
            } else {
                Text(String(localized: "result.completedReviews"))
                    .font(.system(size: 16, weight: .regular, design: .serif))
                    .foregroundStyle(.secondary)
                    .padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var summaryCards: some View {
        HStack(spacing: 14) {
            summaryCard(
                title: String(localized: "result.reviewCount"),
                value: String(
                    format: String(localized: "result.reviewCountValue"),
                    resultViewData.reviewCount
                ),
                footnote: String(localized: "result.reviewCountFootnote")
            )
            summaryCard(
                title: String(localized: "result.feedback2.title1"),
                value: "\(resultViewData.accuracy)%",
                footnote: nil
            )
        }
    }

    private var accuracyTrend: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(String(localized: "result.accuracyTrend"))
                .font(.system(size: 24, weight: .bold, design: .serif))

            Chart {
                ForEach(accuracyHistory) { result in
                    let animatedRate = Double(result.rate) * chartProgress
                    LineMark(
                        x: .value(String(localized: "result.reviewCount"), result.count),
                        y: .value(String(localized: "result.feedback2.title1"), animatedRate)
                    )
                    .interpolationMethod(.linear)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
                    .foregroundStyle(.blue)

                    PointMark(
                        x: .value(String(localized: "result.reviewCount"), result.count),
                        y: .value(String(localized: "result.feedback2.title1"), animatedRate)
                    )
                    .symbolSize(48)
                    .foregroundStyle(.blue)
                }
            }
            .chartXScale(domain: 1...max(5, accuracyHistory.map(\.count).max() ?? 1))
            .chartYScale(domain: 0.0...100.0)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) {
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel()
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: [0.0, 25.0, 50.0, 75.0, 100.0]) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let rate = value.as(Double.self) {
                            Text("\(Int(rate))%")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 150)
            .animation(.easeOut(duration: 0.8), value: chartProgress)

            Text(String(localized: "result.chartEncouragement"))
                .font(.system(size: 13, weight: .regular, design: .serif))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .resultCardStyle()
    }

    private var incorrectProblems: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(String(localized: "result.feedback3.title"))
                .font(.system(size: 24, weight: .bold, design: .serif))

            if resultViewData.incorrectProblems.isEmpty {
                Text(String(localized: "result.noMiss"))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
            } else {
                ForEach(resultViewData.incorrectProblems) { problem in
                    incorrectProblemCard(problem)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .resultCardStyle()
    }

    private var footer: some View {
        VStack(spacing: 18) {
            HStack(spacing: 14) {
                Button(action: shareOnX) {
                    Text(String(localized: "result.shareX"))
                        .underline()
                        .font(.system(size: 18, weight: .medium, design: .serif))
                        .foregroundStyle(.primary)
                }

                Button {
                    activeAlert = .shareHelp
                } label: {
                    Image(systemName: "questionmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 30, height: 30)
                        .background(Color.gray.opacity(0.28), in: Circle())
                }
                .accessibilityLabel(String(localized: "result.shareHelpTitle"))
            }

            Button(action: returnHome) {
                Text(String(localized: "button.toHome"))
                    .font(.system(size: 16, weight: .semibold, design: .serif))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(
                        Color(red: 0.31, green: 0.29, blue: 0.9),
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                    .shadow(color: .blue.opacity(0.45), radius: 10, y: 4)
            }
            .disabled(isSending)
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(Color(red: 0.91, green: 0.95, blue: 1))
    }

    private func summaryCard(title: String, value: String, footnote: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 22, weight: .bold, design: .serif))

            Spacer(minLength: 18)

            Text(value)
                .font(.system(size: 24, weight: .semibold, design: .serif))
                .frame(maxWidth: .infinity)

            if let footnote {
                Text(footnote)
                    .font(.system(size: 12, weight: .regular, design: .serif))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 14)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 155, alignment: .leading)
        .resultCardStyle()
    }

    private func incorrectProblemCard(_ problem: IncorrectProblem) -> some View {
        let isExpanded = expandedProblems.contains(problem.id)

        return Button {
            if isExpanded {
                expandedProblems.remove(problem.id)
            } else {
                expandedProblems.insert(problem.id)
            }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                Text(
                    String(
                        format: String(localized: "result.problemAccuracy"),
                        problem.accuracy
                    )
                )
                .font(.system(size: 11, weight: .regular, design: .serif))
                .foregroundStyle(.secondary)

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(localized: "result.feedback3.problem"))
                            .font(.system(size: 15, weight: .semibold, design: .serif))
                        Text(problem.problem)
                            .font(.system(size: 16, weight: .regular, design: .serif))
                            .multilineTextAlignment(.leading)
                            .lineLimit(isExpanded ? nil : 1)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: isExpanded ? "arrow.up" : "arrow.down")
                        .font(.system(size: 14, weight: .medium))
                }

                if isExpanded {
                    VStack(alignment: .leading, spacing: 12) {
                        resultDetail(
                            title: String(localized: "result.yourAnswer"),
                            value: problem.answer
                        )
                        resultDetail(
                            title: String(localized: "result.feedback3.correctAnswer"),
                            value: problem.correctAnswer
                        )
                        if !problem.explanation.isEmpty {
                            resultDetail(
                                title: String(localized: "result.explanation"),
                                value: problem.explanation
                            )
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .foregroundStyle(.primary)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 12))
            .shadow(color: .black.opacity(0.2), radius: 3, y: 3)
        }
        .buttonStyle(.plain)
    }

    private func resultDetail(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 14, weight: .semibold, design: .serif))
            Text(value.isEmpty ? "—" : value)
                .font(.system(size: 15, weight: .regular, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func phaseColor(for index: Int) -> Color {
        if resultViewData.reviewCount > index {
            .green
        } else if resultViewData.reviewCount == index {
            .yellow
        } else {
            .gray.opacity(0.3)
        }
    }

    @MainActor
    private func sendResult() async {
        guard !isSending, !didSendResult else { return }
        isSending = true
        defer { isSending = false }

        do {
            let history = try await repository.sendResult(
                problemSet: resultViewData.problemSet,
                problem: resultViewData.problems,
                reviewCount: resultViewData.reviewCount
            )
            accuracyHistory = history
            didSendResult = true
            if resultViewData.shouldScheduleNextReview {
                scheduleNextReview()
            }
            if didRevealDetails {
                withAnimation(.easeOut(duration: 0.8)) {
                    chartProgress = 1
                }
            }
        } catch {
            activeAlert = .sendFailure(error.localizedDescription)
        }
    }

    @MainActor
    private func revealDetailsAfterDelay() async {
        do {
            try await Task.sleep(nanoseconds: 1_000_000_000)
        } catch {
            return
        }

        withAnimation(.easeInOut(duration: 0.8)) {
            didRevealDetails = true
            if didSendResult {
                chartProgress = 1
            }
        }
    }

    private func scheduleNextReview() {
        guard let next = resultViewData.next else { return }
        let interval = next.timeIntervalSinceNow
        guard interval > 0 else { return }

        let content = UNMutableNotificationContent()
        content.title = "Ebbinghaus"
        content.body = "\(resultViewData.problemSet.name) | 復習をしましょう！"
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: trigger
        )

        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                print("Notification scheduling failed: \(error.localizedDescription)")
            }
        }
    }

    private func shareOnX() {
        let text = String(
            format: String(localized: "result.xPost"),
            resultViewData.reviewCount,
            resultViewData.problemSet.name
        )
        var components = URLComponents(string: "https://x.com/compose/post")
        components?.queryItems = [URLQueryItem(name: "text", value: text)]
        guard let url = components?.url else { return }
        UIApplication.shared.open(url)
    }

    private func returnHome() {
        guard path.count > 0 else { return }
        path.removeLast(path.count)
    }
}

private extension View {
    func resultCardStyle() -> some View {
        background(Color.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.blue.opacity(0.75), lineWidth: 1)
            }
    }
}
