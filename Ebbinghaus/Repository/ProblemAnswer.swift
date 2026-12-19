//
//  ProblemAnswer.swift
//  Ebbinghaus
//
//  Decodes the answer payload stored in `Problem.answer`.
//  Shared by ProblemView (solving), ProblemSetListView (一覧) and the editor.
//

import Foundation

private struct AnswerEnvelope<Payload: Decodable>: Decodable {
    let type: String
    let data: Payload
}

enum DecodedProblemAnswer {
    case short(ShortData)
    case multi(MultiData)
    case essay(EssayData)

    init(problem: SupaProblem) throws {
        let decoder = JSONDecoder()
        switch problem.problemType {
        case ProblemTypes.short.rawValue:
            let payload = try decoder.decode(AnswerEnvelope<ShortData>.self, from: problem.answer)
            guard payload.type == ProblemTypes.short.rawValue else {
                throw ProblemsRepositoryError.invalidProblemPayload(problem.id)
            }
            self = .short(payload.data)
        case ProblemTypes.multi.rawValue:
            let payload = try decoder.decode(AnswerEnvelope<MultiData>.self, from: problem.answer)
            guard payload.type == ProblemTypes.multi.rawValue else {
                throw ProblemsRepositoryError.invalidProblemPayload(problem.id)
            }
            self = .multi(payload.data)
        case ProblemTypes.essay.rawValue:
            let payload = try decoder.decode(AnswerEnvelope<EssayData>.self, from: problem.answer)
            guard payload.type == ProblemTypes.essay.rawValue else {
                throw ProblemsRepositoryError.invalidProblemPayload(problem.id)
            }
            self = .essay(payload.data)
        default:
            throw ProblemsRepositoryError.invalidProblemPayload(problem.id)
        }
    }

    var explanation: String {
        switch self {
        case .short(let data): data.description
        case .multi(let data): data.description
        case .essay(let data): data.description
        }
    }

    var isAutoJudgement: Bool {
        switch self {
        case .short: false
        case .multi: false
        case .essay(let data): data.isAutoJudgement ?? false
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

func problemTypeLabel(_ type: String) -> String {
    switch type {
    case ProblemTypes.short.rawValue: "一問一答"
    case ProblemTypes.essay.rawValue: "記述問題"
    case ProblemTypes.multi.rawValue: "選択問題"
    default: "問題"
    }
}
