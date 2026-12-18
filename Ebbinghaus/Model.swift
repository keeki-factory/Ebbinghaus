//
//  Model.swift
//  Ebbinghaus
//
//  Created by keeki-fami on 2026/07/10.
//

import Foundation

struct ProblemData: Identifiable, Hashable {
    var problem: String
    var answer: String
    var keyword: [String]
    var id: String
    var missCount: Int
    var answerCount: Int
    var phase: Int
    var problemType: ProblemType

    init(
        problem: String,
        answer: String,
        keyword: [String],
        id: String = UUID().uuidString,
        missCount: Int = 0,
        answerCount: Int = 0,
        phase: Int = 1,
        problemType: ProblemType
    ) {
        self.problem = problem
        self.answer = answer
        self.keyword = keyword
        self.id = id
        self.missCount = missCount
        self.answerCount = answerCount
        self.phase = phase
        self.problemType = problemType
    }

    static func == (lhs: ProblemData, rhs: ProblemData) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

enum Phase: Int, Codable {
    case phase1 = 1
    case phase2 = 2
    case phase3 = 3
    case phase4 = 4
    case phase5 = 5
    case complete = 6
}

enum ProblemType: Int, Codable {
    case wordProblem = 1 // 文章題
    case oneOnOne = 2 // 例題
}

struct ProblemSet: Identifiable, Hashable {
    var setName: String
    var problem: [ProblemData]?
    var notifyDate: TimeInterval
    var status: Phase
    var id: String
    var counter: Int
    var userID: UUID?
    var correctRate: UUID
    var sharedID: UUID
    var visibility: String

    var rest: TimeInterval {
        notifyDate - Date().timeIntervalSince1970
    }

    init(
        setName: String,
        problem: [ProblemData],
        notifyDate: TimeInterval,
        status: Phase,
        id: String = UUID().uuidString,
        counter: Int = 0,
        userID: UUID? = nil,
        correctRate: UUID = UUID(),
        sharedID: UUID = UUID(),
        visibility: String = "private"
    ) {
        self.setName = setName
        self.problem = problem
        self.notifyDate = notifyDate
        self.status = status
        self.id = id
        self.counter = counter
        self.userID = userID
        self.correctRate = correctRate
        self.sharedID = sharedID
        self.visibility = visibility
    }

    static func == (lhs: ProblemSet, rhs: ProblemSet) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
