import Foundation
import Supabase

// 狗狗基本資料。移植自 web/app/composables/useDog.ts + utils/dog.ts。
//
// dogs 表跟散步不同：一人一隻、很少改、也不會有「兩邊同時開始」那種重疊問題，
// 所以不走 local-first 的 outbox，儲存時直接寫 Supabase（需要網路）。
// 但開始散步要能離線完成，所以名字另外存一份在 UserDefaults：
// 先用快取立刻有值，再背景向 Supabase 更新。

nonisolated enum DogGender: String, Codable, CaseIterable {
    case male, female

    var label: String {
        switch self {
        case .male: String(localized: "Male")
        case .female: String(localized: "Female")
        }
    }
}

@MainActor
@Observable
final class DogProfile {
    /// 沒設定過狗狗資料、或從未成功載入過時為 nil
    private(set) var name: String?
    private(set) var gender: DogGender?
    private(set) var birthYear: Int?
    /// 至少成功向 Supabase 問過一次（用來區分「沒有資料」和「還沒載入」）
    private(set) var loaded = false

    /// 狗狗最老約 40 歲 → 出生年下限（對應 utils/dog.ts 的 OLDEST_DOG_YEARS）
    static var birthYearRange: ClosedRange<Int> {
        let year = Calendar.current.component(.year, from: Date())
        return (year - 40)...year
    }

    /// 由出生年換算歲數：當年出生為「未滿 1 歲」，其餘「X 歲」（隨年份自動增長）
    static func ageLabel(birthYear: Int?) -> String? {
        guard let birthYear else { return nil }
        let age = Calendar.current.component(.year, from: Date()) - birthYear
        return age <= 0 ? String(localized: "Under 1 year old") : String(localized: "\(age) years old")
    }

    nonisolated private struct Row: Codable {
        var userID: UUID
        var name: String
        var gender: DogGender?
        var birthYear: Int?

        enum CodingKeys: String, CodingKey {
            case userID = "user_id"
            case name, gender
            case birthYear = "birth_year"
        }
    }

    func load(userID: UUID) async {
        name = UserDefaults.standard.string(forKey: cacheKey(userID))
        do {
            let rows: [Row] = try await supabase
                .from("dogs")
                .select("user_id,name,gender,birth_year")
                .eq("user_id", value: userID.uuidString)
                .limit(1)
                .execute()
                .value
            apply(rows.first, userID: userID)
            loaded = true
        } catch {
            // 離線或 dogs 表不存在：沿用快取，不打擾使用者
        }
    }

    /// 新增或更新（依 user_id 唯一性 upsert，對應 useDog.ts 的 saveDog）。失敗會丟出錯誤給畫面顯示。
    func save(userID: UUID, name: String, gender: DogGender?, birthYear: Int?) async throws {
        let row = Row(
            userID: userID,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            gender: gender,
            birthYear: birthYear.map { min(max($0, Self.birthYearRange.lowerBound), Self.birthYearRange.upperBound) }
        )
        let saved: Row = try await supabase
            .from("dogs")
            .upsert(row, onConflict: "user_id")
            .select("user_id,name,gender,birth_year")
            .single()
            .execute()
            .value
        apply(saved, userID: userID)
        loaded = true
    }

    /// 刪除帳號時清掉這個帳號的快取
    func clearCache(userID: UUID) {
        UserDefaults.standard.removeObject(forKey: cacheKey(userID))
        name = nil
        gender = nil
        birthYear = nil
        loaded = false
    }

    // MARK: - 內部

    /// 依帳號分開存，換帳號登入不會帶到別人的狗名
    private func cacheKey(_ userID: UUID) -> String { "dogName.\(userID.uuidString)" }

    private func apply(_ row: Row?, userID: UUID) {
        name = row?.name.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        gender = row?.gender
        birthYear = row?.birthYear
        UserDefaults.standard.set(name, forKey: cacheKey(userID))
    }
}
