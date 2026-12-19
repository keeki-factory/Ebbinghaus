//
//  ProblemSetDraftStore.swift
//  Ebbinghaus
//
//  Keeps the problem set being created on this device until it is registered,
//  so that it can be resumed from the home screen (2026/12/18.md Q9).
//

import Foundation

struct ProblemSetDraft: Codable, Hashable {
    var userID: UUID
    var name: String
    var problemSetID: UUID
    var problems: [SupaProblem]
    var updatedAt: Date
}

enum ProblemSetDraftStore {
    private static let key = "problemSetDraft"

    static func load(for userID: UUID) -> ProblemSetDraft? {
        guard
            let data = UserDefaults.standard.data(forKey: key),
            let draft = try? JSONDecoder().decode(ProblemSetDraft.self, from: data),
            draft.userID == userID,
            !draft.problems.isEmpty
        else { return nil }
        return draft
    }

    static func save(_ draft: ProblemSetDraft) {
        guard let data = try? JSONEncoder().encode(draft) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}
