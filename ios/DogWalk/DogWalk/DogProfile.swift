import Foundation
import Supabase

// 狗狗基本資料（目前只用到名字）。移植自 web/app/composables/useDog.ts 的讀取部分。
//
// 編輯仍在網頁版做：dogs 表跟散步不同，不會有「兩邊同時開始散步」那種衝突，
// 所以不違反 ADR 0002「手機是唯一寫入端」的精神（那條規則針對的是散步記錄）。
//
// 開始散步要能離線完成（local-first），所以名字另外存一份在 UserDefaults：
// 先用快取立刻有值，再背景向 Supabase 更新。
@MainActor
@Observable
final class DogProfile {
    /// 沒設定過狗狗資料、或從未成功載入過時為 nil
    private(set) var name: String?

    func load(userID: UUID) async {
        // 依帳號分開存，換帳號登入不會帶到別人的狗名
        let cacheKey = "dogName.\(userID.uuidString)"
        name = UserDefaults.standard.string(forKey: cacheKey)

        struct Row: Decodable { let name: String }
        do {
            let rows: [Row] = try await supabase
                .from("dogs")
                .select("name")
                .eq("user_id", value: userID.uuidString)
                .limit(1)
                .execute()
                .value
            let fetched = rows.first?.name.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            name = fetched
            UserDefaults.standard.set(fetched, forKey: cacheKey)
        } catch {
            // 離線或 dogs 表不存在：沿用快取，不打擾使用者
        }
    }
}
