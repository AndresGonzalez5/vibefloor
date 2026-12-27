// ABOUTME: Portrait of an agent that hasn't started yet: full color inside a dashed ring.
// ABOUTME: The same in the new-workstream sheet, in its flight to the sidebar and in the new row.

import SwiftUI

struct LiveRowPortrait: View {
    let harness: CodingHarness
    let size: CGFloat

    var body: some View {
        Self.sprite(for: harness)
            .padding(size / 19)
            .overlay {
                Circle()
                    .inset(by: size / 64)
                    .stroke(
                        harness.brandColor.opacity(0.7),
                        style: StrokeStyle(lineWidth: size / 32, dash: [size / 13, size / 18])
                    )
            }
            .frame(width: size, height: size)
    }

    static func sprite(for harness: CodingHarness) -> some View {
        Group {
            if let image = AgentSpriteStore.shared.avatar(name: harness.portraitName, palette: 0, variant: 0) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFill()
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .scaledToFill()
            }
        }
        .clipShape(Circle())
    }
}
