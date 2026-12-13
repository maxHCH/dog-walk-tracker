import SwiftUI
import SwiftData

@main
struct DogWalkApp: App {
    // App 存活期間唯一的登入狀態來源。@State 在這裡是「擁有」這個物件的意思，
    // 再用 .environment 往下傳給所有子畫面（對照 Nuxt 的 useState 全域共享）。
    @State private var auth = AuthModel()
    @State private var store = WalkStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(auth)
                .environment(store)
                // 色彩目前是寫死的淺色系（見 Theme.swift）。不鎖定的話，手機開深色模式時
                // 沒指定顏色的文字（例如輸入框）會變成白字，壓在淺色底上看不見。
                // 之後要支援深色模式時，改用 Color Set 再拿掉這行。
                .preferredColorScheme(.light)
                // 在最外層啟動監聽，App 活著就一直聽
                .task { await auth.observeAuthChanges() }
        }
        // 本機資料庫。SwiftData 會自動建檔與做 schema migration，
        // 我們只要宣告有哪些 @Model。
        .modelContainer(for: [Walk.self, Poop.self, JournalEntry.self, Photo.self, PendingDeletion.self, PendingRemoval.self])
    }
}
