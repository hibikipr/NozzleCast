import NiimbotLabel
import os
import PhotosUI
import SwiftUI

/// Add, change or remove the label logo for one brand. A logo is saved once per brand and reused on
/// every label of that brand, so this shows "saved" for any spool of a brand that already has one.
struct BrandLogoRow: View {
    @Environment(AppStore.self) private var store
    let brand: String

    @State private var pickedPhoto: PhotosPickerItem?
    @State private var errorMessage: String?
    @State private var isImporting = false

    var body: some View {
        let logos = store.labelPrinter.brandLogos
        // Read here: the PhotosPicker label closure is nonisolated.
        let importing = isImporting
        let trimmedBrand = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        if BrandLogoKey.make(trimmedBrand) != nil {
            let hasLogo = logos.hasLogo(forBrand: trimmedBrand)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    PhotosPicker(selection: $pickedPhoto, matching: .images) {
                        HStack(spacing: 6) {
                            if importing { ProgressView() }
                            Label(
                                hasLogo
                                    ? String(localized: "Change \(trimmedBrand) Logo", comment: "Spool label: replace the saved brand logo; the argument is the brand")
                                    : String(localized: "Add \(trimmedBrand) Logo", comment: "Spool label: pick a brand logo; the argument is the brand"),
                                systemImage: "photo.badge.plus"
                            )
                        }
                    }
                    .ncFont(size: 13, weight: .semibold, relativeTo: .footnote)
                    .foregroundStyle(NCColor.accentLight)
                    .disabled(isImporting)

                    Spacer(minLength: 0)

                    if hasLogo {
                        Button(role: .destructive) {
                            logos.removeLogo(forBrand: trimmedBrand)
                        } label: {
                            Text("Remove", comment: "Spool label: remove the saved brand logo")
                        }
                        .ncFont(size: 13, weight: .medium, relativeTo: .footnote)
                        .foregroundStyle(NCColor.statusError)
                    }
                }
                Text(hasLogo
                     ? String(localized: "Printed on every \(trimmedBrand) label while QR Code is off.", comment: "Spool label: where a saved brand logo is used; the argument is the brand")
                     : String(localized: "Saved once and used on every \(trimmedBrand) label while QR Code is off. A black logo on a light background prints best.", comment: "Spool label: explains brand logos; the argument is the brand"))
                    .ncFont(size: 12, relativeTo: .caption)
                    .foregroundStyle(NCColor.textTertiary)
                if let errorMessage {
                    Text(errorMessage)
                        .ncFont(size: 12, relativeTo: .caption)
                        .foregroundStyle(NCColor.statusWarning)
                }
            }
            .onChange(of: pickedPhoto) { _, item in
                guard let item else { return }
                pickedPhoto = nil
                importLogo(item, brand: trimmedBrand)
            }
        }
    }

    private func importLogo(_ item: PhotosPickerItem, brand: String) {
        isImporting = true
        errorMessage = nil
        Task {
            defer { isImporting = false }
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let image = await ImageDownsampling.image(from: data, maxPixelSize: 2048) else {
                errorMessage = BrandLogoStore.ImportError.unreadable.errorDescription
                return
            }
            do {
                try store.labelPrinter.brandLogos.save(image, forBrand: brand)
            } catch {
                errorMessage = error.localizedDescription
                AppLog.labelPrinter.error("Brand logo import failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
