import SwiftUI
import SwiftData
import PhotosUI
import UIKit

/// Sprint 2/3 – Saad: AI photo food recognition. The member takes or chooses a
/// photo of their meal, the AI names each food and estimates its portion and
/// nutrition, and the member corrects it on this same screen before saving.
struct AIPhotoFoodView: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject var session: AppSession

    @State private var mealType = AIFoodEntryView.suggestedMealType()
    @State private var date = Date()

    @State private var photo: UIImage?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showingCamera = false
    @State private var note = ""

    @State private var isAnalyzing = false
    @State private var isSaving = false
    @State private var errorMessage = ""

    @State private var items: [AIFoodItem] = []

    private var cameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    var body: some View {

        NavigationStack {

            Form {

                // MARK: Photo

                Section {
                    if let photo {
                        Image(uiImage: photo)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 260)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "camera.viewfinder")
                                .font(.system(size: 44))
                                .foregroundStyle(AresPalette.accent)
                            Text("Take a photo of your meal from above, with the whole plate in view.")
                                .font(.subheadline)
                                .foregroundStyle(AresPalette.secondaryLabel)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                    }

                    Button {
                        showingCamera = true
                    } label: {
                        Label(photo == nil ? "Take Photo" : "Retake Photo", systemImage: "camera.fill")
                    }
                    .disabled(!cameraAvailable)

                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label("Choose from Library", systemImage: "photo.on.rectangle")
                    }
                } header: {
                    Text("Meal Photo")
                } footer: {
                    if !cameraAvailable {
                        Text("The camera isn't available on this device (for example the Simulator). Choose a photo from the library instead.")
                    }
                }

                // MARK: Extra details

                Section {
                    TextField("e.g. cooked in olive oil, large portion", text: $note, axis: .vertical)
                        .lineLimit(1...3)
                } header: {
                    Text("Extra Details (Optional)")
                } footer: {
                    Text("Anything the photo can't show, like oil, sauce or a hidden filling.")
                }

                // MARK: Meal Details

                Section("Meal Details") {
                    Picker("Meal", selection: $mealType) {
                        ForEach(AIFoodEntryView.mealTypes, id: \.self) { meal in
                            Text(AresL10n.tr(meal)).tag(meal)
                        }
                    }

                    DatePicker("Date", selection: $date, displayedComponents: .date)
                }

                // MARK: Analyze

                Section {
                    Button {
                        analyze()
                    } label: {
                        HStack {
                            Spacer()
                            if isAnalyzing {
                                ProgressView()
                                Text("Recognising food…")
                                    .padding(.leading, 6)
                            } else {
                                Label(items.isEmpty ? "Recognise Food with AI" : "Recognise Again",
                                      systemImage: "sparkles")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(photo == nil || isAnalyzing)
                    .aresProLocked("AI food scan")
                }

                // MARK: Review (appears after recognition)

                if !items.isEmpty {
                    AIFoodItemsEditor(items: $items)
                }

                if !errorMessage.isEmpty {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(AresPalette.destructive)
                    }
                }

                if !items.isEmpty {
                    Section {
                        Button {
                            save()
                        } label: {
                            HStack {
                                Spacer()
                                Label("Save Meal", systemImage: "checkmark.circle.fill")
                                    .fontWeight(.semibold)
                                Spacer()
                            }
                        }
                        .disabled(isSaving)
                    }
                }
            }
            .navigationTitle("Scan Your Meal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }

                if !items.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { save() }
                            .fontWeight(.semibold)
                            .disabled(isSaving)
                    }
                }

                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { aresHideKeyboard() }
                }
            }
            .onChange(of: pickerItem) { _, item in
                loadPickedPhoto(item)
            }
            .fullScreenCover(isPresented: $showingCamera) {
                AresFoodCameraPicker(image: $photo)
                    .ignoresSafeArea()
            }
        }
        .tint(AresPalette.accent)
    }

    // MARK: - Photo Library

    private func loadPickedPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            do {
                if let data = try await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    photo = image
                    items = []
                    errorMessage = ""
                } else {
                    errorMessage = AresL10n.tr("That photo couldn't be used. Choose another one.")
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            pickerItem = nil
        }
    }

    // MARK: - AI

    private func analyze() {
        guard let photo else { return }

        aresHideKeyboard()
        errorMessage = ""
        isAnalyzing = true

        Task {
            do {
                let result = try await AIFoodService.estimate(photo: photo, note: note)
                isAnalyzing = false

                guard !result.isEmpty else {
                    errorMessage = AresL10n.tr("No food was recognised in this photo. Try a clearer photo, or describe the meal instead.")
                    return
                }
                items = result
            } catch {
                isAnalyzing = false
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Save

    private func save() {
        aresHideKeyboard()
        isSaving = true
        errorMessage = ""

        Task {
            // Give the number fields a moment to commit the last edit.
            try? await Task.sleep(for: .milliseconds(200))

            do {
                try AIFoodSaver.save(
                    items,
                    mealType: mealType,
                    date: date,
                    user: session.currentUser,
                    in: modelContext
                )
                isSaving = false
                dismiss()
            } catch {
                isSaving = false
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - Camera

/// Opens the iPhone camera and returns the photo taken.
struct AresFoodCameraPicker: UIViewControllerRepresentable {

    @Binding var image: UIImage?
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {

        let parent: AresFoodCameraPicker

        init(parent: AresFoodCameraPicker) {
            self.parent = parent
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                parent.image = image
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
