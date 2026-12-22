import Foundation
import UIKit

/// Resolves a workout movement reference (canonical exercise ID, legacy ID,
/// display name, alias, or saved step title) to the designed catalogue
/// illustration bundled for that exact exercise.
///
/// Resolution is exact after the catalogue's bounded normalization. A reference
/// that does not identify exactly one catalogue exercise with bundled media
/// returns nil, so an unmatched movement never borrows another exercise's art.
enum WorkoutIllustrationLibrary {
    struct Illustration: Equatable, Sendable {
        let exerciseID: String
        let assetName: String
        let displayName: String
    }

    private struct CatalogFile: Decodable {
        struct Exercise: Decodable {
            struct Media: Decodable {
                let key: String
                let role: String
            }

            let id: String
            let displayName: String
            let aliases: [String]?
            let legacyNames: [String]?
            let legacyIDs: [String]?
            let media: [Media]?
        }

        let exercises: [Exercise]
    }

    private struct MediaIndexFile: Decodable {
        struct Entry: Decodable {
            let key: String
            let assetName: String
        }

        let media: [Entry]
    }

    private struct Index: Sendable {
        var byID: [String: Illustration] = [:]
        var byLegacyID: [String: Set<String>] = [:]
        var byName: [String: Set<String>] = [:]
    }

    private static let index: Index = loadIndex()

    /// Returns the designed illustration for the reference, or nil when the
    /// reference is unknown, ambiguous, or its exercise has no bundled art.
    static func illustration(for reference: String?) -> Illustration? {
        guard let reference else { return nil }
        let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let exact = index.byID[trimmed] {
            return exact
        }
        if let legacy = index.byLegacyID[trimmed], legacy.count == 1, let id = legacy.first {
            return index.byID[id]
        }
        guard let normalized = ExerciseReferenceNormalization.normalized(trimmed),
              let claims = index.byName[normalized],
              claims.count == 1,
              let id = claims.first else {
            return nil
        }
        return index.byID[id]
    }

    /// First reference, in order, that has a designed illustration.
    static func firstIllustration(in references: [String]) -> Illustration? {
        for reference in references {
            if let illustration = illustration(for: reference) {
                return illustration
            }
        }
        return nil
    }

    private static func loadIndex(bundle: Bundle = .main) -> Index {
        var index = Index()
        guard let catalogURL = bundle.url(forResource: "catalog", withExtension: "json"),
              let catalogData = try? Data(contentsOf: catalogURL),
              let catalog = try? JSONDecoder().decode(CatalogFile.self, from: catalogData) else {
            return index
        }

        var assetNamesByKey: [String: String] = [:]
        if let indexURL = bundle.url(forResource: "media-index", withExtension: "json"),
           let indexData = try? Data(contentsOf: indexURL),
           let mediaIndex = try? JSONDecoder().decode(MediaIndexFile.self, from: indexData) {
            for entry in mediaIndex.media where assetNamesByKey[entry.key] == nil {
                assetNamesByKey[entry.key] = entry.assetName
            }
        }

        for exercise in catalog.exercises {
            let media = exercise.media ?? []
            guard let chosen = media.first(where: { $0.role == "composite" }) ?? media.first else {
                continue
            }
            let assetName = assetNamesByKey[chosen.key] ?? chosen.key
            guard UIImage(named: assetName, in: bundle, compatibleWith: nil) != nil else {
                continue
            }
            index.byID[exercise.id] = Illustration(
                exerciseID: exercise.id,
                assetName: assetName,
                displayName: exercise.displayName
            )
            for legacyID in exercise.legacyIDs ?? [] {
                index.byLegacyID[legacyID, default: []].insert(exercise.id)
            }
            let names = [exercise.displayName] + (exercise.aliases ?? []) + (exercise.legacyNames ?? [])
            for name in names {
                guard let normalized = ExerciseReferenceNormalization.normalized(name) else { continue }
                index.byName[normalized, default: []].insert(exercise.id)
            }
        }
        return index
    }
}

extension UIImage {
    private static let workoutIllustrationCropCache = NSCache<NSString, UIImage>()

    /// The designed composites sit on a large transparent square. Cropping to the
    /// visible artwork keeps the figure legible in small thumbnails and rings.
    func workoutIllustrationCroppedToContent(cacheKey: String) -> UIImage {
        if let cached = Self.workoutIllustrationCropCache.object(forKey: cacheKey as NSString) {
            return cached
        }
        guard let source = cgImage, imageOrientation == .up else { return self }
        let width = source.width
        let height = source.height
        guard width > 0, height > 0 else { return self }

        var pixels = [UInt8](repeating: 0, count: width * height)
        let drew = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
            ) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drew else { return self }

        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            let row = y * width
            for x in 0..<width where pixels[row + x] > 16 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= minX, maxY >= minY else { return self }

        let padding = Int(Double(max(maxX - minX, maxY - minY)) * 0.04)
        let cropX = max(0, minX - padding)
        let cropY = max(0, minY - padding)
        let cropMaxX = min(width - 1, maxX + padding)
        let cropMaxY = min(height - 1, maxY + padding)
        let rect = CGRect(
            x: cropX,
            y: cropY,
            width: cropMaxX - cropX + 1,
            height: cropMaxY - cropY + 1
        )
        guard let cropped = source.cropping(to: rect) else { return self }
        let result = UIImage(cgImage: cropped, scale: scale, orientation: .up)
        Self.workoutIllustrationCropCache.setObject(result, forKey: cacheKey as NSString)
        return result
    }
}

/// Ordered illustration candidates for a saved plan thumbnail: each step's
/// stable catalogue ID before its title, in plan order.
extension WorkoutPlan {
    var illustrationReferences: [String] {
        orderedSteps.flatMap { step -> [String] in
            [step.exerciseIDSnapshot, step.title].compactMap { $0 }
        }
    }
}

/// Illustration candidates for the session's current step, then the remaining
/// steps in order, so a current warm-up or rest without designed art still
/// shows a designed exercise from the same workout rather than a drawn figure.
extension ActiveWorkoutSession {
    var currentStepIllustrationReferences: [String] {
        let steps = orderedSteps
        let start = min(max(currentStepIndex, 0), steps.count)
        let ordered = Array(steps[start...]) + Array(steps[..<start])
        var references = ordered.flatMap { step -> [String] in
            [step.exerciseIDSnapshot, step.title].compactMap { $0 }
        }
        if references.isEmpty {
            references = [titleSnapshot]
        }
        return references
    }
}
