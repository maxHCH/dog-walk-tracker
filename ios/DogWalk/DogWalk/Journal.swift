import SwiftData
import SwiftUI

// 日記（今日狀況）：不依附散步的紀錄，可寫文字、附最多 3 張照片。
// 例如吐了、皮膚紅、看醫生、剪毛——沒出門的日子也能記。

// MARK: - 新增

struct JournalSheet: View {
    let onSave: (_ note: String?, _ photos: [PreparedPhoto], _ loggedAt: Date) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var photos: [PreparedPhoto] = []
    @State private var loggedAt = Date()

    private var canSave: Bool {
        !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !photos.isEmpty
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.cream.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        DatePicker("When", selection: $loggedAt, in: ...Date())
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.muted)
                            .tint(Color.walk)

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Notes")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.muted)
                            TextField("How's your dog doing? e.g. threw up, itchy skin, vet visit", text: $note, axis: .vertical)
                                .lineLimit(3...8)
                                .padding(14)
                                .background(Color.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        }

                        DraftPhotoRow(photos: $photos)
                    }
                    .padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    onSave(note.nilIfEmpty, photos, loggedAt)
                    dismiss()
                } label: {
                    Text("Save")
                        .font(.title3.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                        .background(canSave ? Color.walk : Color.walk.opacity(0.35))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                }
                .disabled(!canSave)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(Color.cream)
            }
            .navigationTitle("Daily Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Color.muted)
                }
            }
        }
    }
}

// MARK: - 列表卡片

struct JournalCard: View {
    let entry: JournalEntry

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "book.pages")
                    Text(entry.loggedAt, format: .dateTime.hour().minute())
                }
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.ai)
                if let note = entry.note {
                    Text(note)
                        .font(.subheadline)
                        .foregroundStyle(Color.ink)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 0)
            if let first = entry.photos.min(by: { $0.takenAt < $1.takenAt }) {
                PhotoThumb(photo: first)
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(alignment: .bottomTrailing) {
                        if entry.photos.count > 1 {
                            Text("+\(entry.photos.count - 1)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.55), in: Capsule())
                                .padding(4)
                        }
                    }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - 詳情（可改文字、加刪照片、刪除整則）

struct JournalDetailView: View {
    let entry: JournalEntry

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(WalkStore.self) private var store
    @State private var note = ""
    @State private var confirmingDelete = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.cream.ignoresSafeArea()
                if entry.isDeleted || entry.modelContext == nil {
                    EmptyView()
                } else {
                    content
                }
            }
            .navigationTitle(entry.loggedAt.formatted(.dateTime.month().day().hour().minute()))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .destructive) { confirmingDelete = true } label: {
                        Image(systemName: "trash")
                    }
                    .tint(Color.alertRed)
                    .accessibilityLabel("Delete note")
                    .confirmationDialog("Delete this note and its photos?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) {
                            dismiss()
                            store.deleteJournal(entry, in: context)
                        }
                        Button("Cancel", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                    .tint(Color.walk)
                }
            }
        }
        .onAppear { note = entry.note ?? "" }
        // 往下滑關掉也要存，所以存在 onDisappear（按完成、滑掉都會經過這裡）
        .onDisappear(perform: saveNote)
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Notes")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.muted)
                    TextField("How's your dog doing?", text: $note, axis: .vertical)
                        .lineLimit(3...10)
                        .padding(14)
                        .background(Color.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Photos")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.muted)
                    SavedPhotoRow(
                        photos: entry.photos,
                        editable: true,
                        onAdd: { store.addPhotos($0, to: .journal(entry), userID: entry.userID, in: context) },
                        onDelete: { store.deletePhoto($0, in: context) }
                    )
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func saveNote() {
        guard !entry.isDeleted, entry.modelContext != nil else { return }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != (entry.note ?? "") else { return }
        store.updateJournal(entry, note: trimmed, in: context)
    }
}
