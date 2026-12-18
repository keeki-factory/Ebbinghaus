//
//  ProblemCreatingView.swift
//  Ebbinghaus
//
//  Created by keeki-fami on 2026/07/20.
//
import SwiftUI
@_spi(Experimental) import Supabase

struct ShortData: Codable {
    var answer: String = ""
    var description: String = ""
    var isAutoJudgement: Bool? = nil
}

struct MultiData: Codable {
    var answer: [String] = .init()
    var correct_idx: [Int] = []
    var isMultipleAnswers: Bool = false
    var description: String = ""
}

struct EssayData: Codable {
    var answer: [String] = .init()
    var description: String = ""
    var isAutoJudgement: Bool? = nil
}

struct SupaShortProblem: Encodable {
    let type: String = "short"
    var data: ShortData = .init()
}

struct SupaMultiProblem: Encodable {
    let type: String = "multi"
    var data: MultiData = .init()
}
struct SupaEssayProblem: Encodable {
    let type: String = "essay"
    var data: EssayData = .init()
}

private struct ProblemAnswerEnvelope<Payload: Decodable>: Decodable {
    let type: String
    let data: Payload
}

@Observable
class ProblemCreatingViewModel {
    var supaProblems: [SupaProblem] = []
    var problemSetId = UUID()
    var problemSetName: String = ""
    
    var problem: String = ""
    var answer: String = ""
    var answersNumber: String = "3"
    var answers: [String] = .init(repeating: "", count: 10)
    
//    var correctidx: [Int] = []
    var correctIdxSet: Set<Int> = .init()
    var keywords: [String] = []
    
    var description = ""
    
    var encoder = JSONEncoder()
    
    var isMultipleAnswers = false
    var isAutoJudgement = true
    
    func addProblem(problem: SupaProblem) {
        supaProblems.append(problem)
    }

    func saveProblem(_ problem: SupaProblem, replacingID: UUID?) {
        if let replacingID,
           let index = supaProblems.firstIndex(where: { $0.id == replacingID }) {
            supaProblems[index] = problem
        } else {
            supaProblems.append(problem)
        }
    }

    func clearDraft() {
        problem = ""
        answer = ""
        answersNumber = "3"
        answers = .init(repeating: "", count: 10)
        correctIdxSet = []
        keywords = []
        description = ""
        isMultipleAnswers = false
        isAutoJudgement = true
    }
    
    
    // clear=========================
    // 新しい問題セット
    private func newProblemSet() {
        self.clear()
        self.problemSetId = UUID()
    }
    
    // 問題ごと
    func clear() {
        self.supaProblems = []
        clearDraft()
        self.isAutoJudgement = true
    }
    // clear=========================
    
    
    // encode========================
    func encodeAnswer(type: ProblemTypes) throws -> Data {
        switch type {
        case .short:
            try encodeShortAnswer()
        case .multi:
            try encodeMultiAnswer()
        case .essay:
            try encodeEssayAnswer()
        }
    }
    
    func encodeShortAnswer() throws -> Data {
        let shortData = ShortData(
            answer: self.answer,
            description: self.description,
            isAutoJudgement: self.isAutoJudgement
        )
        
        let shortAnswer = SupaShortProblem(data: shortData)
        return try encoder.encode(shortAnswer)
    }
    
    func encodeMultiAnswer() throws -> Data {
        let correctidx: [Int] = Array(self.correctIdxSet)
        let multiData = MultiData(
            answer: self.answers,
            correct_idx: correctidx,
            isMultipleAnswers: self.isMultipleAnswers,
            description: self.description,
        )
        
        let multiAnswer = SupaMultiProblem(data: multiData)
        return try encoder.encode(multiAnswer)
    }
    
    func encodeEssayAnswer() throws -> Data {
        let essayData = EssayData(
            answer: self.answers,
            description: self.description,
            isAutoJudgement: self.isAutoJudgement
        )
        
        let essayAnswer = SupaEssayProblem(data: essayData)
        return try encoder.encode(essayAnswer)
    }
    // encode========================
}

enum ProblemTypes: String {
    case short = "short"
    case multi = "multi"
    case essay = "essay"
}

struct KeyWordElement: Identifiable, Hashable {
    var id: String = UUID().uuidString
    var text: String = ""
}

struct ProblemCreatingView: View {
    @FocusState private var focus: Field?
    @Environment(\.dismiss) var dismiss
    @Binding var problemCreatingViewModel: ProblemCreatingViewModel
    @State private var problemTypes = ProblemTypes.short
    @State private var isAutoJudgementHelpPresented = false
    @State private var isAlert = false
    @State private var alertMessage = ""
    @State private var didLoadDraft = false
    private let problemToEdit: SupaProblem?
    private let repository = SupaProblemRepository()
    
    init(problemCreatingViewModel: Binding<ProblemCreatingViewModel>) {
        _problemCreatingViewModel = problemCreatingViewModel
        problemToEdit = nil
    }
    
    init(data: SupaProblem, problemCreatingViewModel: Binding<ProblemCreatingViewModel>) {
        self._problemCreatingViewModel = problemCreatingViewModel
        problemToEdit = data
    }
    
    enum Field: Hashable {
        case problem
        case answer
    }
    
    private var optionCount: Int {
        min(max(Int(problemCreatingViewModel.answersNumber) ?? 3, 2), 10)
    }

    private var canSave: Bool {
        guard !problemCreatingViewModel.problem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }

        switch problemTypes {
        case .short:
            return !problemCreatingViewModel.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .essay:
            return !problemCreatingViewModel.answers[0]
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .multi:
            let filledOptions = (0..<optionCount).filter {
                !problemCreatingViewModel.answers[$0]
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            return filledOptions.count == optionCount
                && problemCreatingViewModel.correctIdxSet.contains(where: { $0 < optionCount })
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("タイプ")
                            .font(.largeTitle)
                        Picker("問題の種類", selection: $problemTypes) {
                            Text("一問一答").tag(ProblemTypes.short)
                            Text("記述問題").tag(ProblemTypes.essay)
                            Text("選択問題").tag(ProblemTypes.multi)
                        }
                        .pickerStyle(.segmented)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("問題文")
                            .font(.largeTitle)
                        TextField("問題文を入力", text: $problemCreatingViewModel.problem, axis: .vertical)
                            .lineLimit(3...5)
                            .focused($focus, equals: .problem)
                            .textInputStyle()
                    }

                    answerSection
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 28)
            }
            .scrollDismissesKeyboard(.interactively)
            .contentShape(Rectangle())
            .onTapGesture {
                focus = nil
            }

            Button(action: saveProblem) {
                Text("追加")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(canSave ? Color.indigo : Color.gray.opacity(0.45))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .shadow(color: canSave ? .indigo.opacity(0.45) : .clear, radius: 8)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
            }
            .disabled(!canSave)
        }
        .background(Color.blue.opacity(0.1).ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: loadDraft)
        .alert("問題を追加できませんでした", isPresented: $isAlert) {
            Button("OK") {}
        } message: {
            Text(alertMessage)
        }
        .alert("自動判定について", isPresented: $isAutoJudgementHelpPresented) {
            Button("OK") {}
        } message: {
            Text("自動判定機能は有料プラン向けの機能として、今後対応予定です。")
        }
    }

    @ViewBuilder
    private var answerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("回答")
                .font(.largeTitle)

            switch problemTypes {
            case .short:
                autoJudgementToggle
                TextField("回答を入力", text: $problemCreatingViewModel.answer, axis: .vertical)
                    .lineLimit(3...5)
                    .focused($focus, equals: .answer)
                    .textInputStyle()
            case .essay:
                autoJudgementToggle
                TextField("回答例を入力", text: $problemCreatingViewModel.answers[0], axis: .vertical)
                    .lineLimit(3...5)
                    .focused($focus, equals: .answer)
                    .textInputStyle()
            case .multi:
                multiChoiceEditor
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("解説（オプション）")
                    .font(.title2)
                TextField("解説を入力", text: $problemCreatingViewModel.description, axis: .vertical)
                    .lineLimit(3...5)
                    .textInputStyle()
            }
            .padding(.top, 8)
        }
    }

    private var autoJudgementToggle: some View {
        HStack(spacing: 8) {
            Toggle("自動判定を使用する", isOn: $problemCreatingViewModel.isAutoJudgement)
                .tint(.green)
            Button {
                isAutoJudgementHelpPresented.toggle()
            } label: {
                Image(systemName: "questionmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .font(.subheadline)
    }

    private var multiChoiceEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("選択肢")
                Spacer()
                Stepper(
                    value: Binding(
                        get: { optionCount },
                        set: { newCount in
                            problemCreatingViewModel.answersNumber = String(newCount)
                            problemCreatingViewModel.correctIdxSet = Set(
                                problemCreatingViewModel.correctIdxSet.filter { $0 < newCount }
                            )
                        }
                    ),
                    in: 2...10
                ) {
                    Text("\(optionCount)")
                        .monospacedDigit()
                }
            }

            Toggle(
                "複数回答",
                isOn: Binding(
                    get: { problemCreatingViewModel.isMultipleAnswers },
                    set: { allowsMultiple in
                        problemCreatingViewModel.isMultipleAnswers = allowsMultiple
                        if !allowsMultiple,
                           let firstCorrectIndex = problemCreatingViewModel.correctIdxSet.sorted().first {
                            problemCreatingViewModel.correctIdxSet = [firstCorrectIndex]
                        }
                    }
                )
            )
                .tint(.green)

            ForEach(0..<optionCount, id: \.self) { index in
                HStack(spacing: 10) {
                    Button {
                        if problemCreatingViewModel.correctIdxSet.contains(index) {
                            problemCreatingViewModel.correctIdxSet.remove(index)
                        } else {
                            if !problemCreatingViewModel.isMultipleAnswers {
                                problemCreatingViewModel.correctIdxSet.removeAll()
                            }
                            problemCreatingViewModel.correctIdxSet.insert(index)
                        }
                    } label: {
                        Image(systemName: problemCreatingViewModel.correctIdxSet.contains(index)
                              ? "checkmark.circle.fill"
                              : "circle")
                            .font(.title2)
                            .foregroundStyle(problemCreatingViewModel.correctIdxSet.contains(index) ? .green : .secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("選択肢\(index + 1)を正解にする")

                    TextField("選択肢\(index + 1)", text: $problemCreatingViewModel.answers[index])
                        .textInputStyle()
                }
            }
        }
    }

    private func loadDraft() {
        guard !didLoadDraft else { return }
        didLoadDraft = true
        problemCreatingViewModel.clearDraft()

        guard let problemToEdit else {
            return
        }

        do {
            let decoder = JSONDecoder()
            problemCreatingViewModel.problem = problemToEdit.problem
            switch problemToEdit.problemType {
            case ProblemTypes.short.rawValue:
                let payload = try decoder.decode(
                    ProblemAnswerEnvelope<ShortData>.self,
                    from: problemToEdit.answer
                )
                guard payload.type == ProblemTypes.short.rawValue else {
                    throw ProblemsRepositoryError.invalidProblemPayload(problemToEdit.id)
                }
                problemTypes = .short
                problemCreatingViewModel.answer = payload.data.answer
                problemCreatingViewModel.description = payload.data.description
                problemCreatingViewModel.isAutoJudgement = payload.data.isAutoJudgement ?? false
            case ProblemTypes.essay.rawValue:
                let payload = try decoder.decode(
                    ProblemAnswerEnvelope<EssayData>.self,
                    from: problemToEdit.answer
                )
                guard payload.type == ProblemTypes.essay.rawValue else {
                    throw ProblemsRepositoryError.invalidProblemPayload(problemToEdit.id)
                }
                problemTypes = .essay
                problemCreatingViewModel.answers = Array(payload.data.answer.prefix(10))
                problemCreatingViewModel.answers += Array(
                    repeating: "",
                    count: max(0, 10 - problemCreatingViewModel.answers.count)
                )
                problemCreatingViewModel.description = payload.data.description
                problemCreatingViewModel.isAutoJudgement = payload.data.isAutoJudgement ?? false
            case ProblemTypes.multi.rawValue:
                let payload = try decoder.decode(
                    ProblemAnswerEnvelope<MultiData>.self,
                    from: problemToEdit.answer
                )
                guard payload.type == ProblemTypes.multi.rawValue else {
                    throw ProblemsRepositoryError.invalidProblemPayload(problemToEdit.id)
                }
                problemTypes = .multi
                problemCreatingViewModel.answers = Array(payload.data.answer.prefix(10))
                problemCreatingViewModel.answers += Array(
                    repeating: "",
                    count: max(0, 10 - problemCreatingViewModel.answers.count)
                )
                problemCreatingViewModel.answersNumber = String(
                    min(max(payload.data.answer.filter { !$0.isEmpty }.count, 2), 10)
                )
                problemCreatingViewModel.correctIdxSet = Set(
                    payload.data.correct_idx.filter { (0..<10).contains($0) }
                )
                problemCreatingViewModel.isMultipleAnswers = payload.data.isMultipleAnswers
                problemCreatingViewModel.description = payload.data.description
            default:
                throw ProblemsRepositoryError.invalidProblemPayload(problemToEdit.id)
            }
        } catch {
            alertMessage = error.localizedDescription
            isAlert = true
        }
    }

    private func saveProblem() {
        guard canSave else { return }
        guard focus == nil else {
            focus = nil
            return
        }

        do {
            let data = try problemCreatingViewModel.encodeAnswer(type: problemTypes)
            let problem = SupaProblem(
                id: problemToEdit?.id ?? UUID(),
                user_id: try repository.authenticatedUserID(),
                problem_set_id: problemToEdit?.problem_set_id ?? problemCreatingViewModel.problemSetId,
                problem: problemCreatingViewModel.problem.trimmingCharacters(in: .whitespacesAndNewlines),
                answer: data,
                misscount: problemToEdit?.misscount ?? 0,
                answercount: problemToEdit?.answercount ?? 0,
                problemType: problemTypes.rawValue
            )
            problemCreatingViewModel.saveProblem(problem, replacingID: problemToEdit?.id)
            dismiss()
        } catch {
            alertMessage = error.localizedDescription
            isAlert = true
        }
    }
}

private extension View {
    func textInputStyle() -> some View {
        self
            .padding(12)
            .frame(minHeight: 54, alignment: .topLeading)
            .background(.white)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(.gray.opacity(0.2), lineWidth: 1)
            }
    }
}

#Preview {
//    @Previewable @State var problemCreatingViewModel = ProblemCreatingViewModel()
//    ProblemCreatingView(problemCreatingViewModel: $problemCreatingViewModel)
}
