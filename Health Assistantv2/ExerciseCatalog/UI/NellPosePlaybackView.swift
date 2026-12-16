import SwiftUI
import UIKit

struct NellPoseFrame {
    let image: UIImage
    let label: String
}

/// Explicit visual-review allowlist. Do not split arbitrary composites at their
/// midpoint: several contain ambiguous movements, overlapping equipment or
/// different exercises. These rectangles were verified against the checksum-
/// matched 1254 × 1254 original illustrations, with equal scale and baseline.
enum NellPosePlaybackFrames {
    private struct Pair {
        let start: CGRect
        let end: CGRect
    }

    private static let pairs: [String: Pair] = [
        "bodyweight.squat__composite": Pair(start: CGRect(x: 197, y: 89, width: 365, height: 1028), end: CGRect(x: 668, y: 89, width: 365, height: 1028)),
        "dumbbell.goblet_squat__composite": Pair(start: CGRect(x: 208, y: 136, width: 349, height: 934), end: CGRect(x: 725, y: 136, width: 349, height: 934)),
        "dumbbell.biceps_curl__composite": Pair(start: CGRect(x: 205, y: 96, width: 391, height: 1056), end: CGRect(x: 689, y: 96, width: 391, height: 1056)),
        "dumbbell.overhead_press__composite": Pair(start: CGRect(x: 207, y: 83, width: 391, height: 1054), end: CGRect(x: 655, y: 83, width: 391, height: 1054)),
        "dumbbell.bent_over_row__composite": Pair(start: CGRect(x: 119, y: 225, width: 427, height: 837), end: CGRect(x: 694, y: 225, width: 427, height: 837)),
        "bodyweight.push_up__composite": Pair(start: CGRect(x: 32, y: 370, width: 601, height: 459), end: CGRect(x: 633, y: 370, width: 601, height: 459)),
        "bodyweight.glute_bridge__composite": Pair(start: CGRect(x: 38, y: 512, width: 581, height: 265), end: CGRect(x: 642, y: 512, width: 581, height: 265)),
    ]

    static var supportedKeys: Set<String> { Set(pairs.keys) }

    static func composite(page: ExerciseMediaPage, loader: (String) -> UIImage?) -> [NellPoseFrame]? {
        guard page.definition.role == .composite, page.definition.key == page.assetName,
              page.definition.variant == nil, page.definition.appearance == nil,
              let pair = pairs[page.definition.key],
              let image = loader(page.assetName), image.imageOrientation == .up,
              let source = image.cgImage, source.width == 1254, source.height == 1254,
              let start = source.cropping(to: pair.start), let end = source.cropping(to: pair.end) else { return nil }
        return [
            NellPoseFrame(image: UIImage(cgImage: start), label: "Start position"),
            NellPoseFrame(image: UIImage(cgImage: end), label: "Finish position")
        ]
    }

    /// Future authored, ordered frames do not require any composite cropping.
    static func sequence(pages: [ExerciseMediaPage], loader: (String) -> UIImage?) -> [NellPoseFrame]? {
        let frames = pages.filter { [.start, .mid, .end].contains($0.definition.role) }
            .sorted { ($0.definition.sequence ?? Int.max) < ($1.definition.sequence ?? Int.max) }
        guard frames.count >= 2, frames.first?.definition.role == .start,
              frames.last?.definition.role == .end,
              frames.dropFirst().dropLast().allSatisfy({ $0.definition.role == .mid }),
              frames.allSatisfy({ $0.definition.variant == nil }),
              frames.compactMap(\.definition.sequence) == Array(1...frames.count) else { return nil }
        let resolved = frames.compactMap { page -> NellPoseFrame? in
            guard let image = loader(page.assetName) else { return nil }
            return NellPoseFrame(image: image, label: page.definition.accessibilityDescription)
        }
        return resolved.count == frames.count ? resolved : nil
    }
}

struct NellPosePlaybackView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    let title: String
    let frames: [NellPoseFrame]
    @State private var playing = false
    @State private var index = 0
    @State private var forward = true

    private var mayPlay: Bool {
        playing && !reduceMotion && scenePhase == .active && frames.count > 1
    }

    var body: some View {
        NellScreen {
            NellSectionHeader(title: title, subtitle: "Review the illustrated positions at your own pace.")
            if frames.indices.contains(index) {
                NellCard {
                    VStack(spacing: Theme.Spacing.md) {
                        Image(uiImage: frames[index].image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity)
                            .frame(height: 280)
                            .accessibilityHidden(true)
                        Text(frames[index].label)
                            .font(Theme.FontToken.cardTitle)
                            .foregroundStyle(NellPalette.textPrimary)
                        Text("Position \(index + 1) of \(frames.count)")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                }
                HStack {
                    Button("Previous") { playing = false; index = max(index - 1, 0); forward = true }
                        .buttonStyle(.nellSecondary)
                        .disabled(index == 0)
                    Button("Next") { playing = false; index = min(index + 1, frames.count - 1); forward = true }
                        .buttonStyle(.nellSecondary)
                        .disabled(index == frames.count - 1)
                }
                if !reduceMotion {
                    Button {
                        playing.toggle()
                    } label: {
                        Label(playing ? "Pause preview" : "Play positions", systemImage: playing ? "pause.fill" : "play.fill")
                    }
                    .buttonStyle(.nellPrimary)
                    .accessibilityIdentifier("exercise.pose.toggle")
                }
            }
            Text("This is a sequence of illustrated positions, not a continuous technique video. Follow the written guidance and use a controlled pace.")
                .font(Theme.FontToken.secondaryBody)
                .foregroundStyle(NellPalette.textSecondary)
        }
        .navigationTitle("Movement preview")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .task(id: mayPlay) {
            guard mayPlay else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1.1)) } catch { return }
                guard !Task.isCancelled, mayPlay else { return }
                advance()
            }
        }
        .onChange(of: reduceMotion) { if reduceMotion { playing = false } }
        .onChange(of: scenePhase) { if scenePhase != .active { playing = false } }
    }

    private func advance() {
        guard frames.count > 1 else { return }
        if index == frames.count - 1 { forward = false }
        if index == 0 { forward = true }
        index += forward ? 1 : -1
    }
}
