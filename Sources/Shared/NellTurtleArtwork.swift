import SwiftUI
import UIKit

extension NellMascotPose {
    /// The supplied Nell turtle illustration for this pose, bundled in Assets.xcassets.
    var artworkName: String {
        switch self {
        case .thoughtful: return "NellMascotThoughtful"
        case .wave: return "NellMascotWave"
        case .nutrition: return "NellMascotNutrition"
        case .training: return "NellMascotTraining"
        case .recovery: return "NellMascotRecovery"
        case .progress: return "NellMascotProgress"
        case .balance: return "NellMascotBalance"
        case .success: return "NellMascotSuccess"
        case .guardian: return "NellMascotGuardian"
        }
    }
}

/// Shows Hugues's generated Nell turtle artwork for the requested pose.
/// Every place that used to draw the turtle in code goes through this view,
/// including `NellPortrait` and the centre Nell tab.
struct NellMascotView: View {
    let pose: NellMascotPose
    var contentMode: ContentMode = .fit

    var body: some View {
        Group {
            if let image = UIImage(named: pose.artworkName) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .aspectRatio(contentMode: contentMode)
            } else {
                NellShellBowlMark()
                    .padding(6)
            }
        }
        .aspectRatio(1, contentMode: contentMode)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(NellBrand.mascotAccessibilityLabel), \(pose.rawValue) pose")
    }
}

#Preview("Nell • Shell studies") {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110))]) {
        ForEach(NellMascotPose.allCases) { pose in
            NellPortrait(pose: pose, size: 110)
        }
    }
    .background(NellAtmosphere())
}
