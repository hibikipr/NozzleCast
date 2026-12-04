import AppIntents
import CoreVideo
import Foundation
import Vision
import os

#if canImport(VisualIntelligence)
import VisualIntelligence
#endif

// MARK: - Pure Spool Matching Logic

enum SpoolVisualMatcher {
    struct Candidate: Sendable, Equatable {
        let spoolID: String
        let brand: String
        let material: String
        let subtype: String?
        let colorName: String
        let effectType: String?
        let materialNumber: String?
        let location: String
    }

    static func rank(
        candidates: [Candidate],
        labels: [String],
        ocrText: String,
        barcodes: [String],
        limit: Int = 8
    ) -> [String] {
        let combinedSegments = labels + ocrText.components(separatedBy: .newlines) + barcodes
        let cleanedSegments = combinedSegments
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleanedSegments.isEmpty, !candidates.isEmpty, limit > 0 else { return [] }

        let searchableText = cleanedSegments.joined(separator: " ")
        let normalizedCodes = Set(barcodes.map { normalizedCode($0) }.filter { !$0.isEmpty })
        let tokens = Set(
            searchableText
                .lowercased()
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" })
                .map(String.init)
                .filter { $0.count >= 2 }
        )

        var scored: [(id: String, score: Int, index: Int)] = []
        scored.reserveCapacity(candidates.count)

        for (index, candidate) in candidates.enumerated() {
            var score = 0

            if let materialNumber = candidate.materialNumber?.trimmingCharacters(in: .whitespacesAndNewlines),
               !materialNumber.isEmpty {
                let normMaterialNumber = normalizedCode(materialNumber)
                if normalizedCodes.contains(normMaterialNumber) {
                    score += 100
                } else if searchableText.localizedCaseInsensitiveContains(materialNumber) {
                    score += 80
                }
            }

            if !candidate.brand.isEmpty,
               candidate.brand.caseInsensitiveCompare("Unknown") != .orderedSame,
               searchableText.localizedCaseInsensitiveContains(candidate.brand) {
                score += 25
            }

            if !candidate.colorName.isEmpty {
                if searchableText.localizedCaseInsensitiveContains(candidate.colorName) {
                    score += 25
                } else {
                    let colorWords = candidate.colorName
                        .lowercased()
                        .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                        .map(String.init)
                        .filter { $0.count >= 3 }
                    let wordHits = colorWords.filter { tokens.contains($0) }.count
                    if wordHits > 0 {
                        score += min(20, wordHits * 12)
                    }
                }
            }

            if !candidate.material.isEmpty {
                if MaterialFamily.containsMaterialToken(candidate.material, in: searchableText) {
                    score += 20
                } else if let family = MaterialFamily.of(candidate.material),
                          MaterialFamily.containsMaterialToken(family, in: searchableText) {
                    score += 14
                }
            }

            if let subtype = candidate.subtype?.trimmingCharacters(in: .whitespacesAndNewlines),
               !subtype.isEmpty,
               searchableText.localizedCaseInsensitiveContains(subtype) {
                score += 15
            }

            if let effectType = candidate.effectType?.trimmingCharacters(in: .whitespacesAndNewlines),
               !effectType.isEmpty,
               searchableText.localizedCaseInsensitiveContains(effectType.replacingOccurrences(of: "-", with: " ")) {
                score += 10
            }

            if score >= 20 {
                scored.append((candidate.spoolID, score, index))
            }
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.index < rhs.index
            }
            .prefix(limit)
            .map(\.id)
    }

    private static func normalizedCode(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
    }
}

// MARK: - VisualIntelligence IntentValueQuery

#if canImport(VisualIntelligence)
struct SpoolVisualLookupQuery: IntentValueQuery {
    @Dependency
    var store: AppStore

    init() {}

    func values(for input: SemanticContentDescriptor) async throws -> [SpoolEntity] {
        let visionResult: (ocrText: String, barcodes: [String])
        if let pixelBuffer = input.pixelBuffer {
            visionResult = await Self.readTextAndBarcodes(from: pixelBuffer)
        } else {
            visionResult = ("", [])
        }

        await store.ensureLoadedForIntent()

        let labels = input.labels
        return await MainActor.run {
            let entities = SpoolEntityQuery.entities(in: store)
            let candidates = entities.map { entity in
                SpoolVisualMatcher.Candidate(
                    spoolID: entity.id,
                    brand: entity.brand,
                    material: entity.material,
                    subtype: entity.subtypeForVisualMatch,
                    colorName: entity.colorName,
                    effectType: entity.effectType,
                    materialNumber: entity.materialNumber,
                    location: entity.locationDescription
                )
            }

            let rankedIDs = SpoolVisualMatcher.rank(
                candidates: candidates,
                labels: labels,
                ocrText: visionResult.ocrText,
                barcodes: visionResult.barcodes
            )

            let byID = Dictionary(uniqueKeysWithValues: entities.map { ($0.id, $0) })
            return rankedIDs.compactMap { byID[$0] }
        }
    }

    private static func readTextAndBarcodes(
        from pixelBuffer: CVReadOnlyPixelBuffer
    ) async -> (ocrText: String, barcodes: [String]) {
        await Task.detached(priority: .userInitiated) {
            pixelBuffer.withUnsafeBuffer { cvBuffer in
                let textRequest = VNRecognizeTextRequest()
                textRequest.recognitionLevel = .accurate
                textRequest.usesLanguageCorrection = false
                let barcodeRequest = VNDetectBarcodesRequest()
                let handler = VNImageRequestHandler(cvPixelBuffer: cvBuffer, options: [:])
                do {
                    try handler.perform([textRequest, barcodeRequest])
                } catch {
                    AppLog.ai.error("VisualIntelligence Vision pass failed: \(error.localizedDescription, privacy: .private)")
                }
                let lines = (textRequest.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                let codes = (barcodeRequest.results ?? []).compactMap(\.payloadStringValue)
                return (lines.joined(separator: "\n"), codes)
            }
        }.value
    }
}

private extension SpoolEntity {
    nonisolated var subtypeForVisualMatch: String? {
        let prefix = material.trimmingCharacters(in: .whitespacesAndNewlines)
        let combined = materialWithSubtype.trimmingCharacters(in: .whitespacesAndNewlines)
        guard combined.count > prefix.count,
              combined.lowercased().hasPrefix(prefix.lowercased()) else {
            return combined == material ? nil : combined
        }
        let remainder = combined.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        return remainder.isEmpty ? nil : remainder
    }
}
#endif
