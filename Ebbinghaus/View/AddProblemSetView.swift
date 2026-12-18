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
    @State private var isProgress = false
    
    enum Screen: Hashable {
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

            Task {
                isProgress = true
                defer { isProgress = false }
                do {
                    let problemSet = SupaProblemSet(
                        id: problemCreatingViewModel.problemSetId,
                        user_id: try repository.authenticatedUserID(),
                        name: problemCreatingViewModel.problemSetName.trimmingCharacters(in: .whitespacesAndNewlines),
                        phase: 0,
                        correctRate: 0,
                        next: Date(),
                        shared_id: nil,
                        visibility: "private"
                    )

                    try await supaProblemRepository.addProblems(
                        problemSet: problemSet,
                        problems: problemCreatingViewModel.supaProblems
                    )
                    path.append(Screen.complete)
                } catch {
                    repositoryErrorMessage = error.localizedDescription
                    isRepositoryErrorPresented = true
                }
            }
        }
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
                    Text(nowPhase == .phase1 ? "次へ" : "この名前で登録")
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
            .navigationDestination(for: Screen.self) { _ in
                completionView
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
            .alert("保存できませんでした", isPresented: $isRepositoryErrorPresented) {
                Button("OK") {}
            } message: {
                Text(repositoryErrorMessage)
            }

            if isProgress {
                Rectangle()
                    .fill(.black.opacity(0.5))
                    .ignoresSafeArea()
                ProgressView()
            }
        }
        .onAppear {
            if nowPhase == .phase2 {
                focus = .setName
            }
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
            Text("問題が追加されました\n5回に渡る復習で確実に覚えましょう！")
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

    private func problemTypeLabel(_ type: String) -> String {
        switch type {
        case ProblemTypes.short.rawValue:
            "一問一答"
        case ProblemTypes.essay.rawValue:
            "記述問題"
        case ProblemTypes.multi.rawValue:
            "選択問題"
        default:
            "問題"
        }
    }

}

#Preview {
    @Previewable @State var path = NavigationPath()
    AddProblemSetView(path: $path, pushedDate: Date())
}
