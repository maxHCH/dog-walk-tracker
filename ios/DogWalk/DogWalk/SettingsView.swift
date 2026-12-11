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
            .navigationTitle("Settings")
            .disabled(deleting)
        }
        .task {
            await store.dog.load(userID: userID)
            prefill()
        }
        // 散步分頁可能先載入完成，這裡也要接得到
        .onChange(of: store.dog.loaded) { _, _ in prefill() }
        .confirmationDialog("Delete account permanently?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Account and All Data", role: .destructive) { Task { await deleteAccount() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All walks, poop logs, dog info, and AI monthly reports will be permanently deleted from the cloud and this phone. This can’t be undone.")
        }
    }

    // MARK: - 狗狗資料

    private var dogSection: some View {
        Section {
            TextField("Name", text: $name)
                .foregroundStyle(Color.ink)

            Picker("Sex", selection: $gender) {
                Text("Not set").tag(DogGender?.none)
                ForEach(DogGender.allCases, id: \.self) { g in
                    Text(g.label).tag(DogGender?.some(g))
                }
            }
            .pickerStyle(.segmented)

            Picker("Birth Year", selection: $birthYear) {
                Text("Not set").tag(Int?.none)
                ForEach(DogProfile.birthYearRange.reversed(), id: \.self) { year in
                    // 年份不加千分位逗號
                    Text(String(year)).tag(Int?.some(year))
                }
            }
            if let age = DogProfile.ageLabel(birthYear: birthYear) {
                LabeledContent("Age", value: age)
            }

            Button {
                Task { await saveDog() }
            } label: {
                HStack {
                    Text(savingDog ? String(localized: "Saving…") : String(localized: "Save Dog Info"))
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
            Text("Dog Info")
        } footer: {
            Text(store.dog.loaded
                 ? String(localized: "Your dog’s name appears on every walk and in AI monthly reports. Saving requires an internet connection.")
                 : String(localized: "An internet connection is needed to load and edit your dog’s info."))
        }
    }

    // MARK: - 帳號

    private var accountSection: some View {
        Section("Account") {
            if let email = auth.userEmail {
                LabeledContent("Email", value: email)
            }
            Button("Sign Out") { Task { try? await auth.signOut() } }
                .tint(Color.ink)
            Link("Privacy Policy", destination: AppLinks.privacyPolicy)
                .tint(Color.ink)
        }
    }

    private var dangerSection: some View {
        Section {
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                HStack {
                    Text(deleting ? String(localized: "Deleting…") : String(localized: "Delete Account"))
                    Spacer()
                    if deleting { ProgressView() }
                }
            }
            if let accountError {
                Text(accountError).font(.footnote).foregroundStyle(Color.alertRed)
            }
        } footer: {
            Text("Permanently delete your account and all data in the cloud and on this phone. Requires an internet connection.")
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
            dogMessage = (String(localized: "Saved"), false)
        } catch {
            dogMessage = (String(localized: "Couldn’t save: \(error.localizedDescription)"), true)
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
            accountError = String(localized: "Couldn’t delete your account. Check your connection and try again. (\(error.localizedDescription))")
            return
        }
        store.wipeLocalData(userID: userID, in: context)
        await auth.signOutLocally()
    }
}
