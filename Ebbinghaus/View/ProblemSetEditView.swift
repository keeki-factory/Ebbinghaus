//
//  ProblemSetEditView.swift
//  Ebbinghaus
//
//  Phase4 / Phase7: 問題セットの編集（名前の変更、問題の編集・追加・削除）。
//  復習の進み具合（phase / next）は変わらない（2026/12/18.md Q6-2）。
//

import SwiftUI

struct ProblemSetEditView: View {
    let problemSet: SupaProblemSet
    @Binding var path: NavigationPath

    @State private var problemCreatingViewModel = ProblemCreatingViewModel()
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var errorMessage: String?
    private let repository = SupaProblemRepository()

    private var canSave: Bool {
        !isLoading && !isSaving
            && !problemCreatingViewModel.supaProblems.isEmpty
            && !problemCreatingViewModel.problemSetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("問題集の名前")
                        .font(.headline)
                    TextField("名前を入力", text: $problemCreatingViewModel.problemSetName)
                        .padding(12)
                        .background(.white, in: RoundedRectangle(cornerRadius: 8))

                    HStack {
                        Text("問題（\(problemCreatingViewModel.supaProblems.count)）")
                            .font(.headline)
                        Spacer()
                        Text("長押しで削除")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 8)

                    ForEach(problemCreatingViewModel.supaProblems) { problem in
                        NavigationLink {
                            ProblemCreatingView(
                                data: problem,
                                problemCreatingViewModel: $problemCreatingViewModel
                            )
                        } label: {
                            ProblemCardView(
                                problem: problem.problem,
                                answer: problemTypeLabel(problem.problemType)
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) {
                                withAnimation {
                                    problemCreatingViewModel.supaProblems.removeAll { $0.id == problem.id }
                                }
                            } label: {
                                Label(String(localized: "button.delete"), systemImage: "trash")
                            }
                            .disabled(problemCreatingViewModel.supaProblems.count <= 1)
                        }
                    }

                    NavigationLink {
                        ProblemCreatingView(problemCreatingViewModel: $problemCreatingViewModel)
                    } label: {
                        Label("問題を追加", systemImage: "plus")
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(isLoading)
                }
                .padding()
            }

            Button(action: save) {
                Text("保存")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(canSave ? Color.indigo : Color.gray.opacity(0.45))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
            }
            .disabled(!canSave)
        }
        .background(Color.blue.opacity(0.1).ignoresSafeArea())
        .navigationTitle("編集")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if isLoading || isSaving {
                ProgressView()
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

    @MainActor
    private func load() async {
        guard isLoading else { return }
        defer { isLoading = false }
        do {
            problemCreatingViewModel.problemSetId = problemSet.id
            problemCreatingViewModel.problemSetName = problemSet.name
            problemCreatingViewModel.supaProblems = try await repository.fetch(problem_set_id: problemSet.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save() {
        guard canSave else { return }
        Task {
            isSaving = true
            defer { isSaving = false }
            do {
                _ = try await repository.updateProblemSet(
                    problemSet,
                    name: problemCreatingViewModel.problemSetName.trimmingCharacters(in: .whitespacesAndNewlines),
                    problems: problemCreatingViewModel.supaProblems
                )
                if !path.isEmpty {
                    path.removeLast()
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
