//
//  ContentView.swift
//  Ebbinghaus
//
//  Created by keeki-fami on 2026/07/08.
//

import SwiftUI
import WidgetKit
import Supabase

enum SolvePhase {
    case solving
    case solved
}

enum Result: Hashable {
    case result
}

extension Date {
    static func - (lhs: Date, rhs: Date) -> TimeInterval {
        return lhs.timeIntervalSince1970 - rhs.timeIntervalSince1970
    }
}


struct IncorrectProblem: Identifiable, Hashable {
    let id = UUID()
    let problem: String
    let answer: String
    let correctAnswer: String
    let explanation: String
    let accuracy: Int
}

struct ResultViewData: Hashable {
    let problemSet: SupaProblemSet
    let results: [ProblemResult]
    /// The user started from 今日の問題 / 期限切れ. The server still checks that the set is due.
    let countsAsReview: Bool
    let reviewCount: Int
    let correct: Int
    let incorrectProblems: [IncorrectProblem]

    var incorrect: Int { incorrectProblems.count }
    var accuracy: Int {
        let total = correct + incorrect
        return total == 0 ? 0 : correct * 100 / total
    }
}

struct TitleView: View {
    let text: String
    var description: String?
    var textColor:Color = .black
    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(text)
                    .font(Font.title.bold())
                if let description = description {
                    Text(description)
                        .foregroundStyle(.gray)
                        .font(.caption)
                }
            }
            Spacer()
        }
        .padding()
    }
}

struct DescriptionView: View {
    let text: String
    var textColor: Color = .gray
    var body: some View {
        HStack {
            Text(text)
                .padding()
            Spacer()
        }
    }
}

struct NothingToDoTodayView: View {
    let count: Int
    var body: some View {
        //        if count == 0 {
        TitleView(text: String(localized: "home.todayProblem.title1"))
        
        Text(String(localized: "home.todayProblem.addDescription1"))
            .foregroundStyle(.gray)
            .font(.callout)
        Text(String(localized: "home.todayProblem.addDescription2"))
            .foregroundStyle(.gray)
            .font(.callout)
        //        } else {
        //            VStack {
        //                TitleView(text: String(localized: "home.todayProblem.title1"))
        //                Rectangle()
        //                    .fill(.clear)
        //                    .frame(height: 50)
        //                Text("🎉")
        //                    .font(.largeTitle)
        //                    .padding()
        //                Spacer()
        //                Group {
        //                    Text(String(localized: "home.todayProblem.completeTitle"))
        //                        .multilineTextAlignment(.center)
        //                }
        //                .padding([.leading, .trailing])
        //                .foregroundStyle(.black)
        //                .font(.title2)
        //                .fontWeight(.bold)
        //                Rectangle()
        //                    .fill(.clear)
        //                    .frame(height: 25)
        //                Group {
        //                    Text(String(localized: "home.todayProblem.completeText"))
        //                        .multilineTextAlignment(.center)
        //                }
        //                .fontWeight(.thin)
        //                .font(.body)
        //                .foregroundStyle(.black)
        //            }
        //        }
    }
}

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var isSheet = false
    @State private var isNavigation = false
    @State var path = NavigationPath()
    @State private var alert = false
    @AppStorage("isUpdateStatus") var isUpdateStatus: Bool = true
    @State private var refreshId = UUID()
    @State var date = Date().timeIntervalSince1970
    @State private var isRepositoryErrorPresented = false
    @State private var repositoryErrorMessage = ""
    @State private var supaProblemSet: [SupaProblemSet] = []
    @State private var isProgress = false
    @State private var draft: ProblemSetDraft?
    private let repository = SupaProblemRepository()
    
    
    init() {
        
    }
    
    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                VStack {
                    ScrollView {
                        Rectangle()
                            .fill(.clear)
                            .frame(height: 100)
                        Group {
                            if supaProblemSet.isEmpty {
                                NothingToDoTodayView(count: supaProblemSet.count)
                            } else {
                                VStack {
                                    TitleView(
                                        text: String(localized: "home.todayProblem.title1"),
                                        description: "通知から1日を過ぎた問題集は、「期限を過ぎたもの」に移動します。"
                                        
                                    )
                                    VStack {
                                        ForEach(supaProblemSet, id: \.id) { set in
                                            Button(action: {
                                                isUpdateStatus = true
                                                print("appending to path: \(set)")
                                                path.append(set)
                                            }, label: {
                                                CardView(
                                                    setName: set.name,
                                                    nextDate: set.next,
                                                    viewType: .today,
                                                    phase: set.phase
                                                )
//                                                DemoCardView(setName: set.name)
                                            })
                                            .contextMenu {
                                                ProblemSetContextMenu(
                                                    onList: { path.append(ProblemSetRoute.list(set)) },
                                                    onEdit: { path.append(ProblemSetRoute.edit(set)) },
                                                    onDelete: { delete(set) }
                                                )
                                            }
                                        }
                                    }
                                    .padding([.top, .bottom], 5)
                                }
                                .padding([.top, .bottom], 20)
                            }
//                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            
                        }
                        
                        if let draft {
                            draftCard(draft)
                        }

                        TitleView(text: String(localized: "home.others.title1"))
                        Button(action: {
                            let content = OtherViewType.willDo
                            path.append(content)
                        }, label: {
                            WillSolveCardView()
                        })
                        Button(action: {
                            let content = OtherViewType.haveToDo
                            path.append(content)
                        }, label: {
                            HaveToSolveCardView()
                        })
                        
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onAppear() {
                        date = Date().timeIntervalSince1970
                    }
                    Button("logout") {
                        Task {
                            do {
                                await PushTokenStore.shared.unregister()
                                try await SupabaseConfiguration.client?.auth.signOut()
                            } catch {
                                repositoryErrorMessage = error.localizedDescription
                                isRepositoryErrorPresented = true
                            }
                        }
                    }
                }
                if isProgress {
                    Rectangle()
                        .fill(.black.opacity(0.5))
                    ProgressView()
                }
            }
            .task {
                await reload()
                await PushTokenStore.shared.syncIfNeeded()
            }
            .background(
                Color.blue.opacity(0.1)
                    .ignoresSafeArea()
            )
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(.blue)
                    .frame(width: 500, height: 100)
                    .shadow(color: .black.opacity(0.25), radius: 4, x: 0, y: 4)
                    .overlay(alignment: .bottom) {
                        Text("EbbingHaus")
                            .foregroundStyle(.white)
                            .padding()
                    }
                    .ignoresSafeArea()
            }
            .overlay(alignment: .bottomTrailing) {
                Button(action: {
                    let date = Date()
                    path.append(date)
                    isSheet = true
                }, label: {
                    Circle()
                        .fill(.blue)
                        .frame(width: 75, height: 75)
                        .shadow(color: .black.opacity(0.5), radius: 15, x: 0, y: 0)
                        .overlay() {
                            Image(systemName: "plus")
                                .resizable()
                                .frame(width: 25, height: 25)
                                .foregroundStyle(.white)
                        }
                })
                .padding(30)
            }
            .onChange(of: scenePhase, {
                if scenePhase == .active {
                    date = Date().timeIntervalSince1970
                    Task { await reload() }
                }
            })
            .onChange(of: path.count) { _, count in
                guard count == 0 else { return }
                Task { await reload() }
            }
            .refreshable {
                await reload()
            }
            .alert("処理できませんでした", isPresented: $isRepositoryErrorPresented) {
                Button("OK") {}
            } message: {
                Text(repositoryErrorMessage)
            }
            .navigationDestination(for: SupaProblemSet.self) { set in
                ProblemView(supaProblemSet: set, path: $path)
            }
            .navigationDestination(for: ProblemSetRoute.self) { route in
                switch route {
                case .list(let set):
                    ProblemSetListView(problemSet: set)
                case .edit(let set):
                    ProblemSetEditView(problemSet: set, path: $path)
                }
            }
            .navigationDestination(for: DraftRoute.self) { _ in
                AddProblemSetView(path: $path, pushedDate: Date(), resumeDraft: true)
            }
            .navigationDestination(for: ResultViewData.self) { resultViewData in
                ResultView(path: $path, resultViewData: resultViewData)
            }
            .navigationDestination(for: OtherViewType.self) { content in
                OtherView(viewType: content, path: $path)
            }
            .navigationDestination(for: Date.self) { date in
                AddProblemSetView(path: $path, pushedDate: date)
            }
        }

    }

    @MainActor
    private func reload() async {
        draft = (try? repository.authenticatedUserID()).flatMap(ProblemSetDraftStore.load(for:))
        isProgress = true
        defer { isProgress = false }
        do {
            supaProblemSet = try await repository.fetchProblemSet(type: .today)
        } catch {
            repositoryErrorMessage = error.localizedDescription
            isRepositoryErrorPresented = true
        }
    }

    private func delete(_ set: SupaProblemSet) {
        Task {
            isProgress = true
            defer { isProgress = false }
            do {
                try await repository.deleteProblemSet(problemSet: set)
                supaProblemSet = try await repository.fetchProblemSet(type: .today)
            } catch {
                repositoryErrorMessage = error.localizedDescription
                isRepositoryErrorPresented = true
            }
        }
    }

    private func draftCard(_ draft: ProblemSetDraft) -> some View {
        VStack {
            TitleView(text: "作成中の問題集", description: "前回の続きから問題の追加を再開できます。")
            Button {
                path.append(DraftRoute.resume)
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "square.and.pencil")
                        .font(.title2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(draft.name.isEmpty ? "名前未設定" : draft.name)
                            .font(.headline)
                        Text("\(draft.problems.count)問 ・ 下書き")
                            .font(.caption)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .foregroundStyle(.white)
                .padding(20)
                .frame(width: 300)
                .background(Color.indigo.gradient, in: RoundedRectangle(cornerRadius: 20))
                .shadow(color: .black.opacity(0.25), radius: 5)
            }
            .contextMenu {
                Button(String(localized: "button.delete"), role: .destructive) {
                    ProblemSetDraftStore.clear()
                    self.draft = nil
                }
            }
        }
    }
}

enum DraftRoute: Hashable {
    case resume
}

//@MainActor
//private func loadTodayProblemSets() async {
//    date = Date().timeIntervalSince1970
//    do {
//        let remoteProblemSets = try await repository.fetchProblemSet(type: .today)
//        todayProblemSets = try remoteProblemSets.map { try $0.appModel() }
//    } catch {
//        repositoryErrorMessage = error.localizedDescription
//        isRepositoryErrorPresented = true
//    }
//}
//
//@MainActor
//private func delete(_ problemSet: ProblemSet) async {
//    do {
//        guard let userID = problemSet.userID else {
//            throw ProblemsRepositoryError.notAuthorized
//        }
//        let remoteProblemSet = try problemSet.supaModel(userID: userID)
//        try await repository.deleteProblemSet(problemSet: remoteProblemSet)
//        withAnimation {
//            todayProblemSets.removeAll { $0.id == problemSet.id }
//        }
//    } catch {
//        repositoryErrorMessage = error.localizedDescription
//        isRepositoryErrorPresented = true
//    }
//}
//}

enum ProblemSetPhase {
    case phase1
    case phase2
    case phase3
}

#Preview {
    ContentView()
    //        ProblemCardView()
    //    ProblemCreatingView()
}
