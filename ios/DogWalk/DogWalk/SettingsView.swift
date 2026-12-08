import SwiftUI
import SwiftData

// 設定分頁：狗狗資料（移植自 web/app/components/DogProfileSheet.vue）、登出、刪除帳號。
struct SettingsView: View {
    let userID: UUID

    @Environment(\.modelContext) private var context
    @Environment(AuthModel.self) private var auth
    @Environment(WalkStore.self) private var store

    // 狗狗資料表單
    @State private var name = ""
    @State private var gender: DogGender?
    @State private var birthYear: Int?
    @State private var savingDog = false
    @State private var dogMessage: (text: String, isError: Bool)?
    /// 表單只在第一次載入到資料時預填，之後以使用者輸入為準
    @State private var didPrefill = false

    // 帳號
    @State private var confirmDelete = false
    @State private var deleting = false
    @State private var accountError: String?

    var body: some View {
        NavigationStack {
            Form {
                dogSection
                accountSection
                dangerSection
            }
            .scrollContentBackground(.hidden)
            .background(Color.cream)
            .navigationTitle("設定")
            .disabled(deleting)
        }
        .task {
            await store.dog.load(userID: userID)
            prefill()
        }
        // 散步分頁可能先載入完成，這裡也要接得到
        .onChange(of: store.dog.loaded) { _, _ in prefill() }
        .confirmationDialog("永久刪除帳號？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("刪除帳號與所有資料", role: .destructive) { Task { await deleteAccount() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("所有散步、便便、狗狗資料與 AI 週報都會從雲端和這支手機上永久刪除，無法復原。")
        }
    }

    // MARK: - 狗狗資料

    private var dogSection: some View {
        Section {
            TextField("名字", text: $name)
                .foregroundStyle(Color.ink)

            Picker("性別", selection: $gender) {
                Text("未填").tag(DogGender?.none)
                ForEach(DogGender.allCases, id: \.self) { g in
                    Text(g.label).tag(DogGender?.some(g))
                }
            }
            .pickerStyle(.segmented)

            Picker("出生年", selection: $birthYear) {
                Text("未填").tag(Int?.none)
                ForEach(DogProfile.birthYearRange.reversed(), id: \.self) { year in
                    // 年份不加千分位逗號
                    Text(String(year)).tag(Int?.some(year))
                }
            }
            if let age = DogProfile.ageLabel(birthYear: birthYear) {
                LabeledContent("年齡", value: age)
            }

            Button {
                Task { await saveDog() }
            } label: {
                HStack {
                    Text(savingDog ? "儲存中…" : "儲存狗狗資料")
                    Spacer()
                    if savingDog { ProgressView() }
                }
            }
            .disabled(savingDog || !store.dog.loaded || name.trimmingCharacters(in: .whitespaces).isEmpty)
            .tint(Color.walk)

            if let dogMessage {
                Text(dogMessage.text)
                    .font(.footnote)
                    .foregroundStyle(dogMessage.isError ? Color.alertRed : Color.walk)
            }
        } header: {
            Text("狗狗資料")
        } footer: {
            Text(store.dog.loaded
                 ? "名字會帶入每次散步記錄與 AI 週報。儲存需要網路。"
                 : "需要網路才能載入與編輯狗狗資料。")
        }
    }

    // MARK: - 帳號

    private var accountSection: some View {
        Section("帳號") {
            if let email = auth.userEmail {
                LabeledContent("Email", value: email)
            }
            Button("登出") { Task { try? await auth.signOut() } }
                .tint(Color.ink)
        }
    }

    private var dangerSection: some View {
        Section {
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                HStack {
                    Text(deleting ? "刪除中…" : "刪除帳號")
                    Spacer()
                    if deleting { ProgressView() }
                }
            }
            if let accountError {
                Text(accountError).font(.footnote).foregroundStyle(Color.alertRed)
            }
        } footer: {
            Text("永久刪除帳號與所有雲端、手機上的資料。需要網路。")
        }
    }

    // MARK: - 動作

    private func prefill() {
        // 只用雲端載入成功的完整資料預填：離線時只有快取的名字，
        // 若用它預填再儲存，會把雲端的性別、出生年蓋成空白
        guard !didPrefill, store.dog.loaded else { return }
        didPrefill = true
        name = store.dog.name ?? ""
        gender = store.dog.gender
        birthYear = store.dog.birthYear
    }

    private func saveDog() async {
        savingDog = true
        dogMessage = nil
        defer { savingDog = false }
        do {
            try await store.dog.save(userID: userID, name: name, gender: gender, birthYear: birthYear)
            dogMessage = ("已儲存", false)
        } catch {
            dogMessage = ("儲存失敗：\(error.localizedDescription)", true)
        }
    }

    /// 順序很重要：先刪雲端帳號 → 再清手機資料 → 最後登出。
    /// 雲端刪除失敗就停在這裡，手機資料原封不動（使用者可以重試）。
    private func deleteAccount() async {
        deleting = true
        accountError = nil
        do {
            try await auth.deleteAccount()
        } catch {
            deleting = false
            accountError = "刪除失敗，請確認網路後再試一次（\(error.localizedDescription)）"
            return
        }
        store.wipeLocalData(userID: userID, in: context)
        await auth.signOutLocally()
    }
}
