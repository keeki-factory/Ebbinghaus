//
//  Repository.swift
//  Ebbinghaus
//
//  Created by keeki-fami on 2026/11/25
//
//  All reads and writes go through the `api` Edge Function (see APIClient).
//  The review schedule (phase / next) is decided on the server.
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

/// Whether one problem was answered correctly in a session.
struct ProblemResult: Codable, Hashable {
    let problemId: UUID
    let correct: Bool
}

struct SubmitResultResponse: Decodable, Hashable {
    /// nil when the set finished its last review and was deleted.
    let problemSet: SupaProblemSet?
    let completed: Bool
    let countedAsReview: Bool
    let reviewCount: Int
    let history: [CorrectRateRecord]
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
    func createProblemSet(name: String, problems: [SupaProblem]) async throws -> SupaProblemSet
    func updateProblemSet(_ problemSet: SupaProblemSet, name: String, problems: [SupaProblem]) async throws -> SupaProblemSet
    func deleteProblemSet(problemSet: SupaProblemSet) async throws
    func submitResult(
        problemSet: SupaProblemSet,
        results: [ProblemResult],
        countsAsReview: Bool
    ) async throws -> SubmitResultResponse
    func registerDeviceToken(_ token: String, environment: String) async throws
    func unregisterDeviceToken(_ token: String) async throws
}

final class SupaProblemRepository: ProblemsRepository {
    private struct ProblemInput: Encodable {
        let id: UUID
        let problem: String
        let answer: Data
        let problemType: String

        init(_ problem: SupaProblem) {
            id = problem.id
            self.problem = problem.problem
            answer = problem.answer
            problemType = problem.problemType
        }
    }

    private struct ProblemSetsResponse: Decodable { let problemSets: [SupaProblemSet] }
    private struct ProblemsResponse: Decodable { let problems: [SupaProblem] }
    private struct ProblemSetResponse: Decodable { let problemSet: SupaProblemSet }
    private struct OKResponse: Decodable { let ok: Bool }

    private let api = APIClient.shared

    func fetchProblemSet(type: ProblemSetType) async throws -> [SupaProblemSet] {
        let response: ProblemSetsResponse = try await api.call(
            "problemSets.list",
            payload: ["type": type.rawValue]
        )
        return response.problemSets
    }

    func fetch(problem_set_id: UUID) async throws -> [SupaProblem] {
        let response: ProblemsResponse = try await api.call(
            "problems.list",
            payload: ["problemSetId": problem_set_id.uuidString]
        )
        return response.problems
    }

    func createProblemSet(name: String, problems: [SupaProblem]) async throws -> SupaProblemSet {
        struct Payload: Encodable { let name: String; let problems: [ProblemInput] }
        let response: ProblemSetResponse = try await api.call(
            "problemSets.create",
            payload: Payload(name: name, problems: problems.map(ProblemInput.init))
        )
        return response.problemSet
    }

    func updateProblemSet(
        _ problemSet: SupaProblemSet,
        name: String,
        problems: [SupaProblem]
    ) async throws -> SupaProblemSet {
        struct Payload: Encodable { let problemSetId: UUID; let name: String; let problems: [ProblemInput] }
        let response: ProblemSetResponse = try await api.call(
            "problemSets.update",
            payload: Payload(problemSetId: problemSet.id, name: name, problems: problems.map(ProblemInput.init))
        )
        return response.problemSet
    }

    func deleteProblemSet(problemSet: SupaProblemSet) async throws {
        let _: OKResponse = try await api.call(
            "problemSets.delete",
            payload: ["problemSetId": problemSet.id.uuidString]
        )
    }

    func submitResult(
        problemSet: SupaProblemSet,
        results: [ProblemResult],
        countsAsReview: Bool
    ) async throws -> SubmitResultResponse {
        struct Payload: Encodable { let problemSetId: UUID; let results: [ProblemResult]; let countsAsReview: Bool }
        return try await api.call(
            "results.submit",
            payload: Payload(problemSetId: problemSet.id, results: results, countsAsReview: countsAsReview)
        )
    }

    func registerDeviceToken(_ token: String, environment: String) async throws {
        let _: OKResponse = try await api.call(
            "deviceTokens.register",
            payload: ["token": token, "environment": environment]
        )
    }

    func unregisterDeviceToken(_ token: String) async throws {
        let _: OKResponse = try await api.call("deviceTokens.unregister", payload: ["token": token])
    }

    func authenticatedUserID() throws -> UUID {
        guard let client = SupabaseConfiguration.client else {
            throw ProblemsRepositoryError.supabaseNotConfigured
        }
        guard let session = client.auth.currentSession else {
            throw ProblemsRepositoryError.notAuthenticated
        }
        return session.user.id
    }
}
