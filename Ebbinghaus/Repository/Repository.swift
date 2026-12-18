//
//  Repository.swift
//  Ebbinghaus
//
//  Created by keeki-fami on 2026/11/25
//

import Foundation
import Supabase

struct SupaProblemSet: Identifiable, Codable, Hashable {
    var id: UUID
    var user_id: UUID
    var name: String
    var phase: Int
    var correctRate: Int
    var next: Date
    var shared_id: UUID?
    var visibility: String
}

struct SupaProblem: Identifiable, Codable, Hashable {
    var id: UUID
    var user_id: UUID
    var problem_set_id: UUID
    var problem: String
    var answer: Data
    var misscount: Int
    var answercount: Int
    var problemType: String
}

struct CorrectRateRecord: Identifiable, Codable, Hashable {
    let count: Int
    let user_id: UUID
    let problem_set_id: UUID
    let rate: Int

    var id: String {
        "\(user_id)-\(problem_set_id)-\(count)"
    }
}

private struct SupaAnswerPayload: Codable {
    var answer: String
    var keyword: [String]
    var problemType: Int
}

enum ProblemSetType: String {
    case today
    case upcoming
    case overdue
}

enum ProblemsRepositoryError: LocalizedError {
    case supabaseNotConfigured
    case notAuthenticated
    case notAuthorized
    case dateRangeUnavailable
    case problemSetNotFound
    case problemNotFound(UUID)
    case problemDoesNotBelongToSet(UUID)
    case invalidIdentifier(String)
    case invalidProblemPhase(Int)
    case invalidProblemType(Int)
    case invalidProblemPayload(UUID)
    case correctRateNotFound(Int)

    var errorDescription: String? {
        switch self {
        case .supabaseNotConfigured:
            return "Supabase is not configured."
        case .notAuthenticated:
            return "A signed-in user is required."
        case .notAuthorized:
            return "The signed-in user does not own this problem set."
        case .dateRangeUnavailable:
            return "The date range for the problem sets could not be calculated."
        case .problemSetNotFound:
            return "The problem set was not found."
        case .problemNotFound(let id):
            return "Problem \(id) was not found."
        case .problemDoesNotBelongToSet(let id):
            return "Problem \(id) does not belong to the supplied problem set."
        case .invalidIdentifier(let id):
            return "Invalid UUID identifier: \(id)."
        case .invalidProblemPhase(let phase):
            return "Unsupported problem phase: \(phase)."
        case .invalidProblemType(let type):
            return "Unsupported problem type: \(type)."
        case .invalidProblemPayload(let id):
            return "The answer payload for problem \(id) is invalid."
        case .correctRateNotFound(let count):
            return "The accuracy result for review \(count) could not be loaded."
        }
    }
}

protocol ProblemsRepository {
    func fetchProblemSet(type: ProblemSetType) async throws -> [SupaProblemSet]
    func fetch(problem_set_id: UUID) async throws -> [SupaProblem]
    func addProblems(problemSet: SupaProblemSet, problem: SupaProblem) async throws
    func addProblems(problemSet: SupaProblemSet, problems: [SupaProblem]) async throws
    func sendResult(
        problemSet: SupaProblemSet,
        problem: [SupaProblem],
        reviewCount: Int
    ) async throws -> [CorrectRateRecord]
    func updateProblems(problemSet: SupaProblemSet, problem: [SupaProblem]) async throws
    func deleteProblemSet(problemSet: SupaProblemSet) async throws
}

final class SupaProblemRepository: ProblemsRepository {
    func fetchProblemSet(type: ProblemSetType) async throws -> [SupaProblemSet] {
        let client = try configuredClient()
        let userID = try authenticatedUserID(using: client)
        let now = Date()
        let overdue = now.addingTimeInterval(24 * 60 * 60)
//        let formatter = ISO8601DateFormatter()
//        let nowValue = formatter.string(from: now)
//        let overdueValue = formatter.string(from: overdueBoundary)

        let query = client
            .from("ProblemSet")
            .select()
            .eq("user_id", value: userID.uuidString)
            .lt("phase", value: 6)

        let problemSets: [SupaProblemSet]
        switch type {
        case .today:
            problemSets = try await query
                .lte("next", value: overdue)
                .gte("next", value: now)
                .execute()
                .value
        case .overdue:
            problemSets = try await query
                .lt("next", value: now)
                .execute()
                .value
        case .upcoming:
//            let calendar = Calendar.current
//            let startOfToday = calendar.startOfDay(for: now)
//            guard let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday) else {
//                throw ProblemsRepositoryError.dateRangeUnavailable
//            }
            problemSets = try await query
                .gt("next", value: overdue)
                .execute()
                .value
        }

        guard problemSets.allSatisfy({ $0.user_id == userID }) else {
            throw ProblemsRepositoryError.notAuthorized
        }
        return problemSets
    }

    func fetch(problem_set_id: UUID) async throws -> [SupaProblem] {
        let client = try configuredClient()
        let userID = try authenticatedUserID(using: client)

        let problemSets: [SupaProblemSet] = try await client
            .from("ProblemSet")
            .select()
            .eq("id", value: problem_set_id.uuidString)
            .eq("user_id", value: userID.uuidString)
            .execute()
            .value
        guard problemSets.contains(where: { $0.id == problem_set_id && $0.user_id == userID }) else {
            throw ProblemsRepositoryError.notAuthorized
        }

        let problems: [SupaProblem] = try await client
            .from("Problem")
            .select()
            .eq("problem_set_id", value: problem_set_id.uuidString)
            .execute()
            .value
        guard problems.allSatisfy({ $0.problem_set_id == problem_set_id }) else {
            throw ProblemsRepositoryError.notAuthorized
        }
        return problems
    }

    func addProblems(problemSet: SupaProblemSet, problem: SupaProblem) async throws {
        try await addProblems(problemSet: problemSet, problems: [problem])
    }

    func addProblems(problemSet: SupaProblemSet, problems: [SupaProblem]) async throws {
        let client = try configuredClient()
        let userID = try authenticatedUserID(using: client)
        guard problemSet.user_id == userID else {
            throw ProblemsRepositoryError.notAuthorized
        }
        try problems.forEach {
            guard $0.problem_set_id == problemSet.id else {
                throw ProblemsRepositoryError.problemDoesNotBelongToSet($0.id)
            }
        }

        try await client
            .from("ProblemSet")
            .insert(problemSet)
            .execute()

        
        for problem in problems {
            try await client
                .from("Problem")
                .insert(problem)
                .execute()
        }
//        if !problem.isEmpty {
//            problem.forEach {
//               
//            }
//        }
    }

    func sendResult(
        problemSet: SupaProblemSet,
        problem: [SupaProblem],
        reviewCount: Int
    ) async throws -> [CorrectRateRecord] {
        try await update(problemSet: problemSet, problems: problem)

        let client = try configuredClient()
        let userID = try authenticatedUserID(using: client)
        guard problemSet.user_id == userID else {
            throw ProblemsRepositoryError.notAuthorized
        }

        let result = CorrectRateRecord(
            count: reviewCount,
            user_id: userID,
            problem_set_id: problemSet.id,
            rate: problemSet.correctRate
        )
        try await client
            .from("correctRate")
            .upsert(result, onConflict: "count,user_id,problem_set_id")
            .execute()

        let history: [CorrectRateRecord] = try await client
            .from("correctRate")
            .select()
            .eq("user_id", value: userID.uuidString)
            .eq("problem_set_id", value: problemSet.id.uuidString)
            .order("count", ascending: true)
            .execute()
            .value

        guard history.contains(where: { $0.id == result.id }) else {
            throw ProblemsRepositoryError.correctRateNotFound(reviewCount)
        }
        return history
    }

    func updateProblems(problemSet: SupaProblemSet, problem: [SupaProblem]) async throws {
        try await update(problemSet: problemSet, problems: problem)
    }

    func deleteProblemSet(problemSet: SupaProblemSet) async throws {
        let client = try configuredClient()
        let userID = try authenticatedUserID(using: client)
        guard problemSet.user_id == userID else {
            throw ProblemsRepositoryError.notAuthorized
        }

        try await client
            .rpc("delete_problem_set", params: ["_problem_set_id": problemSet.id.uuidString])
            .execute()
    }

    func authenticatedUserID() throws -> UUID {
        try authenticatedUserID(using: configuredClient())
    }

    private func update(problemSet: SupaProblemSet, problems: [SupaProblem]) async throws {
        let client = try configuredClient()
        let userID = try authenticatedUserID(using: client)
        guard problemSet.user_id == userID else {
            throw ProblemsRepositoryError.notAuthorized
        }
        try problems.forEach {
            guard $0.problem_set_id == problemSet.id else {
                throw ProblemsRepositoryError.problemDoesNotBelongToSet($0.id)
            }
        }

        let updatedSets: [SupaProblemSet] = try await client
            .from("ProblemSet")
            .update(problemSet)
            .eq("id", value: problemSet.id.uuidString)
            .eq("user_id", value: userID.uuidString)
            .select()
            .execute()
            .value
        guard !updatedSets.isEmpty else {
            throw ProblemsRepositoryError.problemSetNotFound
        }

        for item in problems {
            let updatedProblems: [SupaProblem] = try await client
                .from("Problem")
                .update(item)
                .eq("id", value: item.id.uuidString)
                .eq("problem_set_id", value: problemSet.id.uuidString)
                .select()
                .execute()
                .value
            guard !updatedProblems.isEmpty else {
                throw ProblemsRepositoryError.problemNotFound(item.id)
            }
        }
    }

    private func configuredClient() throws -> SupabaseClient {
        guard let client = SupabaseConfiguration.client else {
            throw ProblemsRepositoryError.supabaseNotConfigured
        }
        return client
    }

    private func authenticatedUserID(using client: SupabaseClient) throws -> UUID {
        guard let session = client.auth.currentSession else {
            throw ProblemsRepositoryError.notAuthenticated
        }
        return session.user.id
    }
}
