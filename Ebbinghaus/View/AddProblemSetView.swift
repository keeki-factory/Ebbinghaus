//
//  AddProblemSetView.swift
//  Ebbinghaus
//
//  Created by keeki-fami on 2026/07/20.
//
import SwiftUI
import ConfettiSwiftUI
import WidgetKit
import Auth
@_spi(Experimental) import Supabase

struct AddProblemSetView: View {
    
    enum Field: Hashable {
        case setName
    }
    
    enum AddMethod {
        case manual
        case capture
    }
    @State private var createdAppear = false
    @State private var nowPhase: ProblemSetPhase = ProblemSetPhase.phase1
    @Environment(\.dismiss) var dismiss
    @FocusState private var focus: Field?
    @State var problemCreatingViewModel = ProblemCreatingViewModel()
    @Binding var path: NavigationPath
    private let repository = SupaProblemRepository()
    
    @State private var isAlert = false
    @State private var isRepositoryErrorPresented = false
    @State private var repositoryErrorMessage = ""
    private let supaProblemRepository = SupaProblemRepository()
    let pushedDate: Date
    /// Resume the draft saved on this device (2026/12/18.md Q9).
    var resumeDraft = false
    @State private var isProgress = false
    @State private var didRestoreDraft = false
    @State private var trialResult: TrialResult?

    enum Screen: Hashable {
        case trial
        case trialResult
        case complete
    }
    
    func buttonhandle() {
        if nowPhase == .phase1 {
            if problemCreatingViewModel.supaProblems.isEmpty {
                isAlert = true
            } else {
                nowPhase = .phase2
            }
        } else if nowPhase == .phase2 {
            guard focus == nil else {
                focus = nil
                return
            }
            // Phase10: solve every problem once before saving. Not counted as a review.
            trialResult = nil
            path.append(Screen.trial)
        }
    }

    /// Saves the set after the trial run. The first review is notified one day later (server side).
    private func register() {
        Task {
            isProgress = true
            defer { isProgress = false }
            do {
                _ = try await supaProblemRepository.createProblemSet(
                    name: problemCreatingViewModel.problemSetName.trimmingCharacters(in: .whitespacesAndNewlines),
                    problems: problemCreatingViewModel.supaProblems
                )
                ProblemSetDraftStore.clear()
                path.append(Screen.complete)
            } catch {
                repositoryErrorMessage = error.localizedDescription
                isRepositoryErrorPresented = true
            }
        }
    }

    /// Back to the problem list to fix problems after the trial run.
    private func editAfterTrial() {
        let screensToRemove = min(2, path.count)
        path.removeLast(screensToRemove)
        nowPhase = .phase1
    }

    private func restoreDraftIfNeeded() {
        guard resumeDraft, !didRestoreDraft else { return }
        didRestoreDraft = true
        guard
            let userID = try? repository.authenticatedUserID(),
            let draft = ProblemSetDraftStore.load(for: userID)
        else { return }
        problemCreatingViewModel.problemSetId = draft.problemSetID
        problemCreatingViewModel.problemSetName = draft.name
        problemCreatingViewModel.supaProblems = draft.problems
    }

    private func saveDraft() {
        guard
            !problemCreatingViewModel.supaProblems.isEmpty,
            let userID = try? repository.authenticatedUserID()
        else { return }
        ProblemSetDraftStore.save(ProblemSetDraft(
            userID: userID,
            name: problemCreatingViewModel.problemSetName,
            problemSetID: problemCreatingViewModel.problemSetId,
            problems: problemCreatingViewModel.supaProblems,
            updatedAt: Date()
        ))
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                if nowPhase == .phase1 {
                    Text("問題の追加をしてください")
                        .font(.headline)
                        .padding(.top, 28)
                        .padding(.bottom, 16)

                    ScrollView {
                        LazyVStack(spacing: 14) {
                            ForEach(problemCreatingViewModel.supaProblems) { supaProblem in
                                NavigationLink {
                                    ProblemCreatingView(
                                        data: supaProblem,
                                        problemCreatingViewModel: $problemCreatingViewModel
                                    )
                                } label: {
                                    ProblemCardView(
                                        problem: supaProblem.problem,
                                        answer: problemTypeLabel(supaProblem.problemType)
                                    )
                                }
                                .buttonStyle(.plain)
                            }

                            NavigationLink {
                                ProblemCreatingView(problemCreatingViewModel: $problemCreatingViewModel)
                            } label: {
                                Image(systemName: "plus")
                                    .font(.title)
                                    .foregroundStyle(.white)
                                    .frame(width: 78, height: 78)
                                    .background(Color.blue)
                                    .clipShape(Circle())
                                    .shadow(color: .blue.opacity(0.4), radius: 10)
                                    .padding(.vertical, 16)
                            }
                            .accessibilityLabel("問題を追加")
                        }
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    Spacer()
                    Text("問題集の名前を追加してください")
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                    Spacer()
                    TextField("名前を入力", text: $problemCreatingViewModel.problemSetName)
                        .font(.title2)
                        .textFieldStyle(.plain)
                        .focused($focus, equals: .setName)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                    Spacer()
                    Spacer()
                }

                Button(action: buttonhandle) {
                    Text(nowPhase == .phase1 ? "次へ" : "解いてみる")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(isCurrentStepValid ? Color.indigo : Color.gray.opacity(0.45))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .shadow(color: isCurrentStepValid ? .indigo.opacity(0.45) : .clear, radius: 8)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                }
                .disabled(!isCurrentStepValid || isProgress)
            }
            .background(Color.blue.opacity(0.1).ignoresSafeArea())
            .navigationDestination(for: Screen.self) { screen in
                switch screen {
                case .trial:
                    ProblemView(
                        trialProblems: problemCreatingViewModel.supaProblems,
                        path: $path
                    ) { result in
                        trialResult = result
                        path.append(Screen.trialResult)
                    }
                case .trialResult:
                    trialResultView
                case .complete:
                    completionView
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                focus = nil
            }
            .onChange(of: nowPhase) { _, phase in
                if phase == .phase2 {
                    focus = .setName
                }
            }
            .alert(String(localized: "addProblem.step1.error.title"), isPresented: $isAlert) {
                Button("OK") {}
            } message: {
                Text(String(localized: "addProblem.step1.error.descriptionSetEmpty"))
            }
            if isProgress {
                Rectangle()
                    .fill(.black.opacity(0.5))
                    .ignoresSafeArea()
                ProgressView()
            }
        }
        .onAppear {
            restoreDraftIfNeeded()
            if nowPhase == .phase2 {
                focus = .setName
            }
        }
        .onChange(of: problemCreatingViewModel.supaProblems) { _, _ in saveDraft() }
        .onChange(of: problemCreatingViewModel.problemSetName) { _, _ in saveDraft() }
    }

    private var trialResultView: some View {
        VStack(spacing: 18) {
            Spacer()
            Text("おつかれさまでした")
                .font(.largeTitle.bold())
            if let trialResult {
                Text("\(trialResult.total)問中 \(trialResult.correct)問 正解")
                    .font(.title2)
            }
            Text("この結果は復習回数には含まれません。\n問題を直す場合は「問題を修正する」を選んでください。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)

            if let incorrect = trialResult?.incorrectProblems, !incorrect.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(incorrect) { problem in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(problem.problem)
                                    .font(.subheadline.weight(.semibold))
                                Text("正解: \(problem.correctAnswer)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Color.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(.horizontal, 22)
                }
                .frame(maxHeight: 240)
            }
            Spacer()

            Button(action: editAfterTrial) {
                Text("問題を修正する")
                    .font(.title3)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 22)
            }
            .disabled(isProgress)

            Button(action: register) {
                Text("このまま登録")
                    .font(.title3)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.indigo, in: RoundedRectangle(cornerRadius: 10))
                    .shadow(color: .indigo.opacity(0.45), radius: 8)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 12)
            }
            .disabled(isProgress)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.blue.opacity(0.1).ignoresSafeArea())
        .navigationBarBackButtonHidden(true)
        .overlay {
            if isProgress {
                Rectangle()
                    .fill(.black.opacity(0.5))
                    .ignoresSafeArea()
                ProgressView()
            }
        }
        .alert("保存できませんでした", isPresented: $isRepositoryErrorPresented) {
            Button("OK") {}
        } message: {
            Text(repositoryErrorMessage)
        }
    }

    private var isCurrentStepValid: Bool {
        if nowPhase == .phase1 {
            return !problemCreatingViewModel.supaProblems.isEmpty
        }
        return !problemCreatingViewModel.problemSetName
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var completionView: some View {
        VStack(spacing: 18) {
            Spacer()
            MiniCardView(setName: problemCreatingViewModel.problemSetName)
                .padding(20)
            Text(String(localized: "addProblem.added.congratulaltion"))
                .font(.largeTitle.bold())
                .padding(.top, 28)
            Text("問題が追加されました\n明日から5回に渡る復習で確実に覚えましょう！")
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            Spacer()
            Button(String(localized: "button.toHome")) {
                path = NavigationPath()
            }
            .font(.title3)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Color.indigo)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .shadow(color: .indigo.opacity(0.45), radius: 8)
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.blue.opacity(0.1).ignoresSafeArea())
        .fontWeight(.medium)
        .navigationBarBackButtonHidden(true)
        .confettiCannon(trigger: $createdAppear)
        .onAppear {
            createdAppear = true
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

}

#Preview {
    @Previewable @State var path = NavigationPath()
    AddProblemSetView(path: $path, pushedDate: Date())
}
