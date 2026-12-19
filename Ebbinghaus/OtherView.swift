//
//  OtherView.swift
//  Ebbinghaus
//
//  Created by keeki-fami on 2026/09/08
//

import SwiftUI

enum OtherViewType: Hashable {
    case willDo
    case haveToDo
}

struct ToOtherViewData {
    var vietType: OtherViewType
    var problemData: ProblemSet
}

struct CardColor {
    var light: Color
    var dark: Color
}

struct OtherView: View {
    @Binding var path: NavigationPath
//    @State private var problemSets: [ProblemSet] = []
    @State private var supaProblemSets: [SupaProblemSet] = []
    @State private var alert = false
    @State private var problem: SupaProblemSet? = nil
    @State private var isLoading = true
    @State private var isRepositoryErrorPresented = false
    @State private var repositoryErrorMessage = ""
    private let repository = SupaProblemRepository()

    var viewType: OtherViewType
    let overlayColor: Color
    let backgroundColor: Color
    let title: String
    let description: String

    init(viewType: OtherViewType, path: Binding<NavigationPath>) {
        self.viewType = viewType
        self._path = path
        if viewType == .willDo {
            overlayColor = Color(red: 119 / 255, green: 192 / 255, blue: 255 / 255)
            backgroundColor = Color(red: 218 / 255, green: 237 / 255, blue: 255 / 255)
            title = String(localized: "others.beforeNotify.title")
            description = String(localized: "others.beforeNotify.text")
        } else {
            overlayColor = Color(red: 172 / 255, green: 31 / 255, blue: 33 / 255)
            backgroundColor = Color(red: 255 / 255, green: 218 / 255, blue: 228 / 255)
            title = String(localized: "others.expired.title")
            description = String(localized: "others.expired.text")
        }
    }

    private var problemSetType: ProblemSetType {
        viewType == .willDo ? .upcoming : .overdue
    }

    var body: some View {
        ZStack {
            ScrollView {
                Rectangle()
                    .fill(.clear)
                    .frame(height: 150)
                
                if isLoading {
                    ProgressView()
                        .frame(height: 300)
                } else if supaProblemSets.isEmpty {
                    VStack {
                        Text(String(localized: "others.nothing"))
                    }
                    .frame(height: 300)
                } else {
                    ForEach(supaProblemSets) { supaProblemSet in
                        Button(action: {
                            if viewType == .haveToDo {
                                // Overdue sets count as a review.
                                UserDefaults.standard.set(true, forKey: "isUpdateStatus")
                                path.append(supaProblemSet)
                            } else {
                                problem = supaProblemSet
                                alert = true
                            }
                        }, label: {
//                            DemoCardView(
//                                setName: supaProblemSet.name,
//                            )
                            CardView(
                                setName: supaProblemSet.name,
                                nextDate: supaProblemSet.next,
                                viewType: problemSetType,
                                phase: supaProblemSet.phase
                            )
                        })
                        .contextMenu {
                            ProblemSetContextMenu(
                                onList: { path.append(ProblemSetRoute.list(supaProblemSet)) },
                                onEdit: { path.append(ProblemSetRoute.edit(supaProblemSet)) },
                                onDelete: { delete(supaProblemSet) }
                            )
                        }
                    }
                }
            }
            .task {
                await loadProblemSets()
            }
            .refreshable {
                await loadProblemSets()
            }
            .background(backgroundColor.ignoresSafeArea())
            .overlay(alignment: .top) {
                ZStack {
                    Triangle()
                        .fill(overlayColor)
                        .frame(height: 250)
                        .ignoresSafeArea()
                        .shadow(color: .black.opacity(0.25), radius: 10, x: 0, y: 0)
                        .overlay(alignment: .topLeading) {
                            VStack(alignment: .leading) {
                                Text(title)
                                    .font(.title.bold())
                                Text(description)
                            }
                            .padding(.leading)
                            .foregroundStyle(.white)
                        }
                }
            }
            .alert(String(localized: "button.caution"), isPresented: $alert) {
                Button(String(localized: "button.cancel")) {}
                Button(String(localized: "button.start")) {
                    UserDefaults.standard.set(false, forKey: "isUpdateStatus")
                    if let problem {
                        path.append(problem)
                    }
                }
            } message: {
                Text(String(localized: "alert.notUpdate"))
            }
            .alert("処理できませんでした", isPresented: $isRepositoryErrorPresented) {
                Button("OK") {}
            } message: {
                Text(repositoryErrorMessage)
            }
            
            if isLoading {
                Rectangle()
                    .fill(.black.opacity(0.5))
                ProgressView()
            }
        }
       
    }

    @MainActor
    private func loadProblemSets() async {
        isLoading = true
        defer { isLoading = false }
        do {
            supaProblemSets = try await repository.fetchProblemSet(type: problemSetType)
//            supaProblemSets = try remoteProblemSets.map { try $0.appModel() }
        } catch {
            repositoryErrorMessage = error.localizedDescription
            isRepositoryErrorPresented = true
        }
    }

    private func delete(_ problemSet: SupaProblemSet) {
        Task {
            isLoading = true
            defer { isLoading = false }
            do {
                try await repository.deleteProblemSet(problemSet: problemSet)
                withAnimation {
                    supaProblemSets.removeAll { $0.id == problemSet.id }
                }
            } catch {
                repositoryErrorMessage = error.localizedDescription
                isRepositoryErrorPresented = true
            }
        }
    }

//    @MainActor
//    private func delete(_ problemSet: ProblemSet) async {
//        do {
//            guard let userID = problemSet.userID else {
//                throw ProblemsRepositoryError.notAuthorized
//            }
//            let remoteProblemSet = try problemSet.supaModel(userID: userID)
//            try await repository.deleteProblemSet(problemSet: remoteProblemSet)
//            withAnimation {
//                problemSets.removeAll { $0.id == problemSet.id }
//            }
//        } catch {
//            repositoryErrorMessage = error.localizedDescription
//            isRepositoryErrorPresented = true
//        }
//    }
}

struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        let point = CGPoint(x: rect.maxX, y: rect.minY)
        var path = Path()

        path.move(to: point)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + 200))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + 250))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}
