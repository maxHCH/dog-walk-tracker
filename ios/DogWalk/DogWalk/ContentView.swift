import SwiftUI

// 根畫面：依登入狀態決定顯示什麼。
// 對照網頁版的 app.vue + @nuxtjs/supabase 的 redirectOptions。
struct ContentView: View {
    @Environment(AuthModel.self) private var auth
    @Environment(WalkStore.self) private var store
    @State private var tab = Tab.walk

    private enum Tab { case walk, history, insights, settings }

    var body: some View {
        Group {
            if auth.isRestoring {
                // 還在從 Keychain 還原登入狀態，先鋪底色避免閃白畫面
                // （對照網頁版在 html 上先鋪奶油色的處理）
                Color.cream.ignoresSafeArea()
            } else if let userID = auth.userID {
                // 底部分頁：對照網頁版的 BottomNav.vue
                TabView(selection: $tab) {
                    WalkView(userID: userID)
                        .tabItem { Label("Walk", systemImage: "figure.walk") }
                        .tag(Tab.walk)
                    HistoryView(userID: userID)
                        .tabItem { Label("History", systemImage: "calendar") }
                        .tag(Tab.history)
                    InsightsView(userID: userID)
                        .tabItem { Label("Insights", systemImage: "sparkles") }
                        .tag(Tab.insights)
                    SettingsView(userID: userID)
                        .tabItem { Label("Settings", systemImage: "gearshape") }
                        .tag(Tab.settings)
                }
                .tint(Color.walk)
                // 點了「回到家了嗎？」提醒：切回散步分頁，由 WalkView 打開結束畫面
                .onChange(of: store.endSheetRequested) { _, requested in
                    if requested { tab = .walk }
                }
            } else {
                LoginView()
            }
        }
    }
}

#Preview {
    ContentView()
        .environment(AuthModel())
        .environment(WalkStore())
}
