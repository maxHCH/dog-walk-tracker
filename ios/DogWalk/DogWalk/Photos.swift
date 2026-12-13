import PhotosUI
import SwiftData
import SwiftUI
import Supabase
import UIKit

// 照片：壓縮、挑選（拍照／相簿）、縮圖顯示、全螢幕檢視。
//
// 上傳前一律重新編碼成 JPEG：
//   - 長邊縮到 1600px、品質 0.7 → 一張約 200–400KB（Supabase 免費版 1GB 夠放幾千張）
//   - 重新編碼會丟掉 EXIF，順便把拍攝地點（家裡的 GPS）一起拿掉，不會跟著上傳

// MARK: - 壓縮

/// 已壓縮、可以直接存檔或上傳的照片
nonisolated struct PreparedPhoto: Identifiable, Sendable {
    let id = UUID()
    let data: Data
    let width: Int
    let height: Int

    static let maxDimension: CGFloat = 1600
    static let quality: CGFloat = 0.7

    /// 從相簿或相機拿到的原始影像轉成壓縮後的 JPEG。耗時，請在背景呼叫。
    static func make(from image: UIImage) -> PreparedPhoto? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, maxDimension / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        // draw(in:) 會套用 imageOrientation，輸出的像素就是正的，不必靠 EXIF 轉向
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let data = resized.jpegData(compressionQuality: quality) else { return nil }
        return PreparedPhoto(data: data, width: Int(target.width), height: Int(target.height))
    }

    static func make(from data: Data) -> PreparedPhoto? {
        UIImage(data: data).flatMap(make(from:))
    }
}

// MARK: - 新增照片的按鈕（拍照／相簿）

/// 「加照片」按鈕：點了選拍照或從相簿選。選好的照片壓縮後交給 onAdd。
/// remaining = 這筆紀錄還能再加幾張。
struct AddPhotoButton<Label: View>: View {
    let remaining: Int
    let onAdd: ([PreparedPhoto]) -> Void
    @ViewBuilder let label: () -> Label

    @State private var showingCamera = false
    @State private var showingLibrary = false
    @State private var selection: [PhotosPickerItem] = []
    @State private var processing = false

    var body: some View {
        Menu {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button { showingCamera = true } label: {
                    SwiftUI.Label("Take Photo", systemImage: "camera")
                }
            }
            Button { showingLibrary = true } label: {
                SwiftUI.Label("Choose from Library", systemImage: "photo.on.rectangle")
            }
        } label: {
            if processing {
                ProgressView().tint(Color.walk)
            } else {
                label()
            }
        }
        .disabled(remaining <= 0 || processing)
        .photosPicker(
            isPresented: $showingLibrary,
            selection: $selection,
            maxSelectionCount: max(1, remaining),
            matching: .images
        )
        .onChange(of: selection) { _, items in
            guard !items.isEmpty else { return }
            selection = []
            processing = true
            Task {
                var prepared: [PreparedPhoto] = []
                for item in items.prefix(remaining) {
                    guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
                    if let photo = await Task.detached(operation: { PreparedPhoto.make(from: data) }).value {
                        prepared.append(photo)
                    }
                }
                processing = false
                if !prepared.isEmpty { onAdd(prepared) }
            }
        }
        .fullScreenCover(isPresented: $showingCamera) {
            CameraPicker { image in
                processing = true
                Task {
                    let photo = await Task.detached(operation: { PreparedPhoto.make(from: image) }).value
                    processing = false
                    if let photo { onAdd([photo]) }
                }
            }
            .ignoresSafeArea()
        }
    }
}

/// 系統相機。SwiftUI 沒有原生的拍照元件，只能包 UIImagePickerController。
private struct CameraPicker: UIViewControllerRepresentable {
    let onCapture: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage { parent.onCapture(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

// MARK: - 新紀錄用：還沒存檔的照片列

/// 新增便便／結束散步／寫日記的畫面用：照片還沒存進資料庫，先放在畫面的 @State。
struct DraftPhotoRow: View {
    @Binding var photos: [PreparedPhoto]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Photos (optional)")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.muted)
            HStack(spacing: 10) {
                ForEach(photos) { photo in
                    PhotoTile(image: UIImage(data: photo.data)) {
                        photos.removeAll { $0.id == photo.id }
                    }
                }
                if photos.count < maxPhotosPerRecord {
                    AddPhotoButton(remaining: maxPhotosPerRecord - photos.count) { added in
                        photos.append(contentsOf: added.prefix(maxPhotosPerRecord - photos.count))
                    } label: {
                        AddPhotoTile()
                    }
                }
            }
        }
    }
}

// MARK: - 既有紀錄用：已存檔的照片

/// 散步詳情、日記等既有紀錄的照片列。可點開大圖；editable 時可加、可刪。
struct SavedPhotoRow: View {
    let photos: [Photo]
    var editable = false
    var onAdd: ([PreparedPhoto]) -> Void = { _ in }
    var onDelete: (Photo) -> Void = { _ in }

    @State private var viewing: Photo?
    @State private var deleting: Photo?

    private var sorted: [Photo] { photos.sorted { $0.takenAt < $1.takenAt } }

    var body: some View {
        HStack(spacing: 10) {
            ForEach(sorted) { photo in
                Button { viewing = photo } label: {
                    PhotoThumb(photo: photo)
                        .frame(width: PhotoTile.size, height: PhotoTile.size)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if editable {
                        Button(role: .destructive) { deleting = photo } label: {
                            Label("Delete Photo", systemImage: "trash")
                        }
                    }
                }
            }
            if editable && photos.count < maxPhotosPerRecord {
                AddPhotoButton(remaining: maxPhotosPerRecord - photos.count, onAdd: onAdd) {
                    AddPhotoTile()
                }
            }
        }
        .fullScreenCover(item: $viewing) { photo in
            PhotoViewer(photos: sorted, start: photo, editable: editable) { deleted in
                onDelete(deleted)
            }
        }
        .confirmationDialog(
            "Delete this photo?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible,
            presenting: deleting
        ) { photo in
            Button("Delete", role: .destructive) { onDelete(photo) }
            Button("Cancel", role: .cancel) {}
        }
    }
}

// MARK: - 縮圖

/// 正方形縮圖，右上角有移除鈕（還沒存檔的照片用）
private struct PhotoTile: View {
    static let size: CGFloat = 76
    let image: UIImage?
    let onRemove: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Color.surface
                }
            }
            .frame(width: Self.size, height: Self.size)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.55))
            }
            .padding(4)
            .accessibilityLabel("Remove photo")
        }
    }
}

private struct AddPhotoTile: View {
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "camera.fill").font(.title3)
            Text("Add").font(.caption.weight(.medium))
        }
        .foregroundStyle(Color.walk)
        .frame(width: PhotoTile.size, height: PhotoTile.size)
        .background(Color.walkBg)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.walk.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
    }
}

/// 已存檔照片的影像。本機沒有檔案（從雲端同步下來的）就第一次顯示時下載並存進本機。
struct PhotoThumb: View {
    let photo: Photo
    var contentMode: ContentMode = .fill

    @Environment(\.modelContext) private var context
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else {
                Color.surface
                if failed {
                    Image(systemName: "photo").foregroundStyle(Color.muted)
                } else {
                    ProgressView().tint(Color.muted)
                }
            }
        }
        .task(id: photo.id) { await load() }
    }

    private func load() async {
        if photo.isDeleted || photo.modelContext == nil { return }
        if let data = photo.imageData {
            image = await Task.detached { UIImage(data: data)?.preparingForDisplay() }.value
            return
        }
        do {
            let data = try await supabase.storage.from("photos").download(path: photo.storagePath)
            guard !photo.isDeleted, photo.modelContext != nil else { return }
            photo.imageData = data
            try? context.save()
            image = UIImage(data: data)
        } catch {
            failed = true
        }
    }
}

// MARK: - 全螢幕檢視

private struct PhotoViewer: View {
    let photos: [Photo]
    let start: Photo
    let editable: Bool
    let onDelete: (Photo) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var current: UUID?
    @State private var confirmingDelete = false

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            TabView(selection: $current) {
                ForEach(photos) { photo in
                    PhotoThumb(photo: photo, contentMode: .fit)
                        .background(Color.black)
                        .tag(Optional(photo.id))
                }
            }
            .tabViewStyle(.page(indexDisplayMode: photos.count > 1 ? .automatic : .never))
            .ignoresSafeArea()

            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.body.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Close")
                Spacer()
                if editable {
                    Button { confirmingDelete = true } label: {
                        Image(systemName: "trash").font(.body.weight(.semibold))
                            .frame(width: 40, height: 40)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .accessibilityLabel("Delete Photo")
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .onAppear { current = start.id }
        .confirmationDialog("Delete this photo?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let photo = photos.first(where: { $0.id == current }) {
                    dismiss()
                    onDelete(photo)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}
