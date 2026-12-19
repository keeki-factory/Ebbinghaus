//
//  ProblemSetListView.swift
//  Ebbinghaus
//
//  Phase4 / Phase7: 問題・解答・解説の一覧。解答と解説は隠せる。
//

import SwiftUI

/// Navigation routes opened from the long-press menu of a problem set card.
enum ProblemSetRoute: Hashable {
    case list(SupaProblemSet)
    case edit(SupaProblemSet)
}

/// Long-press menu shared by ContentView and OtherView.
struct ProblemSetContextMenu: View {
    let onList: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        Button(action: onList) {
            Label("一覧を見る", systemImage: "list.bullet.rectangle")
        }
        Button(action: onEdit) {
            Label("編集", systemImage: "pencil")
        }
        Button(role: .destructive, action: onDelete) {
            Label(String(localized: "button.delete"), systemImage: "trash")
        }
    }
}

struct ProblemSetListView: View {
    let problemSet: SupaProblemSet

    @State private var problems: [SupaProblem] = []
    @State private var answers: [UUID: DecodedProblemAnswer] = [:]
    @State private var revealed: Set<UUID> = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    private let repository = SupaProblemRepository()

    private var isAllRevealed: Bool {
        !problems.isEmpty && revealed.count == problems.count
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                ForEach(Array(problems.enumerated()), id: \.element.id) { index, problem in
                    problemCard(index: index, problem: problem)
                }
            }
            .padding()
        }
        .overlay {
            if isLoading {
                ProgressView()
            } else if problems.isEmpty && errorMessage == nil {
                Text("問題がありません")
                    .foregroundStyle(.secondary)
            }
        }
        .background(Color.blue.opacity(0.1).ignoresSafeArea())
        .navigationTitle(problemSet.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(isAllRevealed ? "すべて隠す" : "すべて表示") {
                    withAnimation {
                        revealed = isAllRevealed ? [] : Set(problems.map(\.id))
                    }
                }
                .disabled(problems.isEmpty)
            }
        }
        .task { await load() }
        .alert("処理できませんでした", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func problemCard(index: Int, problem: SupaProblem) -> some View {
        let isRevealed = revealed.contains(problem.id)
        let answer = answers[problem.id]

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Q\(index + 1)")
                    .font(.headline)
                    .foregroundStyle(.blue)
                Text(problemTypeLabel(problem.problemType))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if problem.answercount > 0 {
                    Text("正答率 \((problem.answercount - problem.misscount) * 100 / problem.answercount)%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text(problem.problem)

            if case .multi(let data) = answer {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(data.answer.indices.filter {
                        !data.answer[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    }, id: \.self) { optionIndex in
                        Text("・\(data.answer[optionIndex])")
                            .font(.subheadline)
                    }
                }
            }

            Button {
                withAnimation {
                    if isRevealed {
                        revealed.remove(problem.id)
                    } else {
                        revealed.insert(problem.id)
                    }
                }
            } label: {
                Label(
                    isRevealed ? "解答・解説を隠す" : "解答・解説を表示",
                    systemImage: isRevealed ? "eye.slash" : "eye"
                )
                .font(.subheadline)
            }

            if isRevealed, let answer {
                VStack(alignment: .leading, spacing: 8) {
                    Text("解答")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(answer.correctAnswerText.isEmpty ? "—" : answer.correctAnswerText)

                    if !answer.explanation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("解説")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                        Text(answer.explanation)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(red: 0.95, green: 0.96, blue: 0.96), in: RoundedRectangle(cornerRadius: 8))
                .transition(.opacity)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
    }

    @MainActor
    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let loaded = try await repository.fetch(problem_set_id: problemSet.id)
            var decoded: [UUID: DecodedProblemAnswer] = [:]
            for problem in loaded {
                decoded[problem.id] = try? DecodedProblemAnswer(problem: problem)
            }
            problems = loaded
            answers = decoded
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
