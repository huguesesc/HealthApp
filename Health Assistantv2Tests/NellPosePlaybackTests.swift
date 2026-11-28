import Testing
import UIKit
@testable import Health_Assistantv2

@MainActor
struct NellPosePlaybackTests {
    @Test func reviewedCompositePairsCropEqualDimensionsWithoutGuessing() throws {
        for key in NellPosePlaybackFrames.supportedKeys {
            let media = ExerciseMediaDefinition(key: key, role: .composite, sequence: nil, variant: nil, appearance: nil, accessibilityDescription: "Reviewed pair")
            let page = ExerciseMediaPage(definition: media, assetName: key)
            let frames = try #require(NellPosePlaybackFrames.composite(page: page, loader: { UIImage(named: $0) }))
            #expect(frames.count == 2)
            #expect(frames[0].image.size == frames[1].image.size)
            #expect(frames[0].image.cgImage != nil)
        }
    }

    @Test func unknownCompositeAndMissingImageDoNotAnimate() {
        let media = ExerciseMediaDefinition(key: "barbell.deadlift__composite", role: .composite, sequence: nil, variant: nil, appearance: nil, accessibilityDescription: "Static pair")
        #expect(NellPosePlaybackFrames.composite(page: ExerciseMediaPage(definition: media, assetName: media.key), loader: { UIImage(named: $0) }) == nil)
    }
}
