import SwiftUI

/// Three sets of stumps. Lost wickets are knocked over and turn red.
struct WicketIndicator: View {
    let lost: Int
    let total: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<total, id: \.self) { index in
                StumpsShape()
                    .fill(index < lost ? Theme.leather : Theme.chalk)
                    .frame(width: 14, height: 20)
                    .rotationEffect(.degrees(index < lost ? 28 : 0), anchor: .bottom)
                    .opacity(index < lost ? 0.85 : 1)
                    .animation(.spring(response: 0.35, dampingFraction: 0.5), value: lost)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(lost) of \(total) wickets lost")
    }
}

/// Three stumps with bails on top.
struct StumpsShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let stumpWidth = rect.width * 0.18
        let gap = (rect.width - stumpWidth * 3) / 2
        let bailHeight = rect.height * 0.08
        for index in 0..<3 {
            let x = rect.minX + CGFloat(index) * (stumpWidth + gap)
            path.addRoundedRect(
                in: CGRect(x: x, y: rect.minY + bailHeight * 1.6, width: stumpWidth, height: rect.height - bailHeight * 1.6),
                cornerSize: CGSize(width: stumpWidth / 2, height: stumpWidth / 2)
            )
        }
        path.addRoundedRect(
            in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: bailHeight),
            cornerSize: CGSize(width: bailHeight / 2, height: bailHeight / 2)
        )
        return path
    }
}

#Preview {
    VStack(spacing: 20) {
        WicketIndicator(lost: 0, total: 3)
        WicketIndicator(lost: 2, total: 3)
    }
    .padding()
    .background(Theme.pitch)
}
