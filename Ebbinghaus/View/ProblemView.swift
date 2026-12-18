//
//  ProblemView.swift
//  Ebbinghaus
//
//  Created by keeki-fami on 2026/07/20.
//
import SwiftUI
import UIKit
import UserNotifications

private struct ShortAnswerData: Decodable {
    let answer: String
    let description: String
    let isAutoJudgement: Bool?
}

private struct MultiAnswerData: Decodable {
    let answer: [String]
    let correct_idx: [Int]
    let isMultipleAnswers: Bool
    let description: String
}

private struct EssayAnswerData: Decodable {
    let answer: [String]
    let description: String
    let isAutoJudgement: Bool?
}

private struct AnswerEnvelope<Payload: Decodable>: Decodable {
    let type: String
    let data: Payload
}

private enum DecodedProblemAnswer {
    case short(ShortAnswerData)
    case multi(MultiAnswerData)
    case essay(EssayAnswerData)

    var explanation: String {
        switch self {
        case .short(let data):
            data.description
        case .multi(let data):
            data.description
        case .essay(let data):
            data.description
        }
    }

    var isAutoJudgement: Bool {
        switch self {
        case .short(let data):
            false
        case .multi:
            false
        case .essay(let data):
            data.isAutoJudgement ?? false
        }
    }

    var correctAnswerText: String {
        switch self {
        case .short(let data):
            data.answer
        case .multi(let data):
            data.correct_idx
                .sorted()
                .compactMap { index in
                    guard data.answer.indices.contains(index) else { return nil }
                    return data.answer[index]
                }
                .joined(separator: "、")
        case .essay(let data):
            data.answer
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .joined(separator: "\n")
        }
    }
}

@Observable
private final class ProblemViewModel {
    var inputText = ""
    var progressVar = 0
    var isProgress = false
    var supaProblems: [SupaProblem] = []
    var decodedAnswers: [DecodedProblemAnswer] = []
    var selectedAnswerIndices: Set<Int> = []
}

struct ProblemView: View {
    private enum Focus: Hashable {
        case textEditor
    }

    var supaProblemSet: SupaProblemSet

    @FocusState private var focus: Focus?
    @State private var nowSolvePhase: SolvePhase = .solving
    @State private var nowProblem = 0
    @State private var problemViewModel = ProblemViewModel()
    @Binding var path: NavigationPath
    @State private var isSuccess = false
    @State private var correctCount = 0
    @State private var incorrectProblems: [IncorrectProblem] = []
    @State private var isLoading = true
    @State private var isRepositoryErrorPresented = false
    @State private var repositoryErrorMessage = ""

    private let repository = SupaProblemRepository()

    private var currentProblem: SupaProblem? {
        guard problemViewModel.supaProblems.indices.contains(nowProblem) else {
            return nil
        }
        return problemViewModel.supaProblems[nowProblem]
    }

    private var currentAnswer: DecodedProblemAnswer? {
        guard problemViewModel.decodedAnswers.indices.contains(nowProblem) else {
            return nil
        }
        return problemViewModel.decodedAnswers[nowProblem]
    }

    private var progressValue: Double {
        guard !problemViewModel.supaProblems.isEmpty else { return 0 }
        return min(
            Double(problemViewModel.progressVar) / Double(problemViewModel.supaProblems.count),
            1
        )
    }

    private var isTextJudgementPending: Bool {
        guard let currentAnswer else { return false }
        if case .multi = currentAnswer {
            return false
        }
        if case .short = currentAnswer  {
            return false
        }
        return true
    }

    var body: some View {
        GeometryReader { _ in
            ZStack {
                Color.blue.opacity(0.1)
                    .ignoresSafeArea()

                if isLoading {
                    ProgressView()
                } else if let problem = currentProblem, let answer = currentAnswer {
                    sessionContent(problem: problem, answer: answer)
                } else {
                    Text("問題がありません")
                        .foregroundStyle(.secondary)
                }

                if problemViewModel.isProgress {
                    Rectangle()
                        .fill(.black.opacity(0.5))
                        .ignoresSafeArea()
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task {
            await loadProblems()
        }
        .alert("処理できませんでした", isPresented: $isRepositoryErrorPresented) {
            Button("OK") {}
        } message: {
            Text(repositoryErrorMessage)
        }
    }

    private func sessionContent(
        problem: SupaProblem,
        answer: DecodedProblemAnswer
    ) -> some View {
        VStack {
            ProgressView(value: progressValue)
                .padding()

            Spacer()

            ScrollView {
                questionContent(problem: problem, answer: answer)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Spacer()

            Button(action: handleMainButton) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(.white)
                    .frame(width: 300, height: 50)
                    .shadow(color: .black.opacity(0.25), radius: 10)
                    .overlay {
                        if isTextJudgementPending && nowSolvePhase == .solving {
                            Text("採点機能は準備中です")
                        } else if nowSolvePhase == .solved {
                            Text(String(localized: "button.next"))
                        } else {
                            Text(focus == nil ? String(localized: "button.solve") : "OK")
                        }
                    }
                    .padding()
            }
            .disabled(
                problemViewModel.isProgress
                    || (isTextJudgementPending && nowSolvePhase == .solving)
            )
        }
    }

    @ViewBuilder
    private func questionContent(
        problem: SupaProblem,
        answer: DecodedProblemAnswer
    ) -> some View {
        VStack(spacing: 16) {
            Text(problem.problem)

            switch problem.problemType {
            case "short":
                Text(String(localized: "solving.oneOnOne"))
                    .fontWeight(.thin)
            case "essay":
                Text(String(localized: "solving.wordProblem"))
                    .fontWeight(.thin)
            case "multi":
                Text("選択問題")
                    .fontWeight(.thin)
            default:
                EmptyView()
            }

            if case .multi(let data) = answer {
                multiChoiceView(data)
            } else if !answer.isAutoJudgement {
                TextField(
                    String(localized: "solving.textField"),
                    text: $problemViewModel.inputText,
                    axis: .vertical
                )
                .textFieldStyle(textFields())
                .lineLimit(5...10)
                .focused($focus, equals: .textEditor)
                .padding()
                .disabled(nowSolvePhase == .solved)
            }

            if isTextJudgementPending {
                Text("一問一答・記述問題の採点機能は今後対応予定です。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if nowSolvePhase == .solved {
                answerFeedback(answer)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal)
    }

    private func multiChoiceView(_ data: MultiAnswerData) -> some View {
        VStack(spacing: 10) {
            ForEach(data.answer.indices.filter {
                !data.answer[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }, id: \.self) { index in
                let isSelected = problemViewModel.selectedAnswerIndices.contains(index)

                Button {
                    toggleAnswerSelection(index, allowsMultiple: data.isMultipleAnswers)
                } label: {
                    HStack {
                        Text(data.answer[index])
                            .multilineTextAlignment(.leading)
                        Spacer()
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.blue)
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.7))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(
                                isSelected ? Color.blue : Color.gray.opacity(0.3),
                                lineWidth: 1
                            )
                    }
                }
                .buttonStyle(.plain)
                .disabled(nowSolvePhase == .solved)
            }
        }
        .padding()
    }

    private func answerFeedback(_ answer: DecodedProblemAnswer) -> some View {
        VStack(spacing: 12) {
            Text(isSuccess
                 ? String(localized: "solving.correct")
                 : String(localized: "solving.incorrect"))
                .font(.largeTitle.bold())
                .foregroundStyle(isSuccess ? .green : .gray)
                .fontWeight(.bold)

            VStack {
                Text(String(localized: "solving.answerLabel"))
                    .foregroundStyle(.gray)
                    .fontWeight(.medium)
                Text(answer.correctAnswerText.isEmpty ? "—" : answer.correctAnswerText)
                    .padding()
            }
            .padding()
            .frame(maxWidth: 350)
            .background(Color(red: 0.95, green: 0.96, blue: 0.96))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(.blue, lineWidth: 1)
            }

            if !answer.explanation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("解説")
                        .foregroundStyle(.gray)
                        .fontWeight(.medium)
                    Text(answer.explanation)
                }
                .frame(maxWidth: 350, alignment: .leading)
                .padding()
                .background(Color.white.opacity(0.7))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(.blue, lineWidth: 1)
                }
            }
        }
        .padding()
    }

    @MainActor
    private func loadProblems() async {
        isLoading = true
        defer { isLoading = false }

        do {
            let authenticatedUserID = try repository.authenticatedUserID()
            guard supaProblemSet.user_id == authenticatedUserID else {
                throw ProblemsRepositoryError.notAuthorized
            }
            
            print("自身のuser_idと対応したsupaProblemSetを取得できている")

            let problems = try await repository.fetch(problem_set_id: supaProblemSet.id)
            let decodedAnswers = try problems.map(decodeAnswer(for:))
            problemViewModel.supaProblems = problems
            problemViewModel.decodedAnswers = decodedAnswers
        } catch {
            repositoryErrorMessage = error.localizedDescription
            isRepositoryErrorPresented = true
        }
    }

    private func decodeAnswer(for problem: SupaProblem) throws -> DecodedProblemAnswer {
        let decoder = JSONDecoder()

        switch problem.problemType {
        case "short":
            let payload = try decoder.decode(
                AnswerEnvelope<ShortAnswerData>.self,
                from: problem.answer
            )
            guard payload.type == "short" else {
                throw ProblemsRepositoryError.invalidProblemPayload(problem.id)
            }
            return .short(payload.data)
        case "multi":
            let payload = try decoder.decode(
                AnswerEnvelope<MultiAnswerData>.self,
                from: problem.answer
            )
            guard payload.type == "multi" else {
                throw ProblemsRepositoryError.invalidProblemPayload(problem.id)
            }
            return .multi(payload.data)
        case "essay":
            let payload = try decoder.decode(
                AnswerEnvelope<EssayAnswerData>.self,
                from: problem.answer
            )
            guard payload.type == "essay" else {
                throw ProblemsRepositoryError.invalidProblemPayload(problem.id)
            }
            return .essay(payload.data)
        default:
            throw ProblemsRepositoryError.invalidProblemPayload(problem.id)
        }
    }

    private func toggleAnswerSelection(_ index: Int, allowsMultiple: Bool) {
        if allowsMultiple {
            if problemViewModel.selectedAnswerIndices.contains(index) {
                problemViewModel.selectedAnswerIndices.remove(index)
            } else {
                problemViewModel.selectedAnswerIndices.insert(index)
            }
        } else {
            problemViewModel.selectedAnswerIndices = [index]
        }
    }

    private func handleMainButton() {
        if nowSolvePhase == .solved {
            guard nowProblem + 1 < problemViewModel.supaProblems.count else {
                Task {
                    await finishSession()
                }
                return
            }

            withAnimation {
                nowProblem += 1
                nowSolvePhase = .solving
            }
            problemViewModel.inputText = ""
            problemViewModel.selectedAnswerIndices = []
            return
        }

        if focus != nil {
            focus = nil
            return
        }

        guard
            let answer = currentAnswer,
            problemViewModel.supaProblems.indices.contains(nowProblem)
        else {
            return
        }

        isSuccess = evaluate(answer)
        var problem = problemViewModel.supaProblems[nowProblem]
        problem.answercount += 1
        if isSuccess {
            correctCount += 1
        } else {
            problem.misscount += 1
        }
        problemViewModel.supaProblems[nowProblem] = problem
        if !isSuccess {
            incorrectProblems.append(
                IncorrectProblem(
                    problem: problem.problem,
                    answer: submittedAnswer(for: answer),
                    correctAnswer: answer.correctAnswerText,
                    explanation: answer.explanation,
                    accuracy: problem.answercount == 0
                        ? 0
                        : (problem.answercount - problem.misscount) * 100 / problem.answercount
                )
            )
        }
        problemViewModel.progressVar += 1
        UINotificationFeedbackGenerator().notificationOccurred(isSuccess ? .success : .error)

        withAnimation {
            nowSolvePhase = .solved
        }
    }

    private func evaluate(_ answer: DecodedProblemAnswer) -> Bool {
        switch answer {
        case .short(let data):
            let expected = normalizedAnswer(data.answer)
            return !expected.isEmpty && expected == normalizedAnswer(problemViewModel.inputText)
        case .multi(let data):
            let correctIndices = Set(data.correct_idx)
            return !correctIndices.isEmpty
                && problemViewModel.selectedAnswerIndices == correctIndices
        case .essay(let data):
            let submittedAnswer = normalizedAnswer(problemViewModel.inputText)
            return !submittedAnswer.isEmpty && data.answer.contains {
                let expected = normalizedAnswer($0)
                return !expected.isEmpty && expected == submittedAnswer
            }
        }
    }

    @MainActor
    private func finishSession() async {
        guard !problemViewModel.supaProblems.isEmpty else { return }
        problemViewModel.isProgress = true
        defer { problemViewModel.isProgress = false }

        var updatedProblemSet = supaProblemSet
        let shouldUpdateStatus = UserDefaults.standard.bool(forKey: "isUpdateStatus")

        if shouldUpdateStatus {
            do {
                switch updatedProblemSet.phase {
                case 0:
                    updatedProblemSet.phase = 1
                    updatedProblemSet.next = try nextReviewDate(after: 3)
                case 1:
                    updatedProblemSet.phase = 2
                    updatedProblemSet.next = try nextReviewDate(after: 7)
                case 2:
                    updatedProblemSet.phase = 3
                    updatedProblemSet.next = try nextReviewDate(after: 14)
                case 3:
                    updatedProblemSet.phase = 4
                    updatedProblemSet.next = try nextReviewDate(after: 30)
                case 4:
                    updatedProblemSet.phase = 5
                    updatedProblemSet.next = try nextReviewDate(after: 30)
                case 5:
                    updatedProblemSet.phase = 6
                default:
                    break
                }
            } catch {
                repositoryErrorMessage = error.localizedDescription
                isRepositoryErrorPresented = true
                return
            }
        }

        updatedProblemSet.correctRate = correctCount * 100 / problemViewModel.supaProblems.count
        let resultViewData = ResultViewData(
            problemSet: updatedProblemSet,
            problems: problemViewModel.supaProblems,
            reviewCount: shouldUpdateStatus
                ? min(max(updatedProblemSet.phase, 1), 5)
                : min(max(supaProblemSet.phase + 1, 1), 5),
            correct: correctCount,
            incorrectProblems: incorrectProblems,
            shouldScheduleNextReview: shouldUpdateStatus && updatedProblemSet.phase < 6
        )
        path.append(resultViewData)
    }

    private func nextReviewDate(after dayCount: Int) throws -> Date {
        guard let date = Calendar.current.date(
            byAdding: .day,
            value: dayCount,
            to: Date()
        ) else {
            throw ProblemsRepositoryError.dateRangeUnavailable
        }
        return date
    }

    private func submittedAnswer(for answer: DecodedProblemAnswer) -> String {
        if case .multi(let data) = answer {
            return problemViewModel.selectedAnswerIndices
                .sorted()
                .compactMap { index in
                    guard data.answer.indices.contains(index) else { return nil }
                    return data.answer[index]
                }
                .joined(separator: "、")
        }
        return problemViewModel.inputText
    }
}

struct textFields: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .overlay {
                RoundedRectangle(cornerRadius: 5)
                    .stroke(.gray.opacity(0.5), lineWidth: 0.5)
                    .background(
                        .white.opacity(0.25)
                            .shadow(.inner(color: .black.opacity(0.25), radius: 5, x: 5, y: 5))
                    )
                    .allowsHitTesting(false)
            }
    }
}

/// Keep meaningful punctuation, accents and internal spaces when comparing answers.
func normalizedAnswer(_ text: String) -> String {
    text.folding(
        options: [.caseInsensitive, .widthInsensitive],
        locale: Locale(identifier: "en_US_POSIX")
    )
    .trimmingCharacters(in: .whitespacesAndNewlines)
    .precomposedStringWithCanonicalMapping
}
