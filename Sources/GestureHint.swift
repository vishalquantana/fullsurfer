import SwiftUI

/// Shown once on first launch: with no toolbar, nobody finds the gestures by accident.
struct GestureHint: View {
    let dismiss: () -> Void

    private let rows: [(String, String, String)] = [
        ("hand.tap", "Two-finger tap", "Open the menu: address bar, tabs and tools"),
        ("hand.tap", "Double tap", "Quick actions: reader, private tab, blocking, zoom"),
        ("arrow.left.arrow.right", "Two-finger swipe left or right", "Switch tabs"),
        ("arrow.down", "Two-finger swipe down", "Reload the page"),
        ("arrow.down.right.and.arrow.up.left", "Pinch in", "See all your tabs"),
        ("arrow.uturn.backward", "Swipe from the left or right edge", "Go back or forward"),
    ]

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()

            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("The page gets the whole screen")
                        .font(.system(.title2, design: .serif).weight(.semibold))
                    Text("There is no toolbar. Everything lives behind a few gestures.")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.65))
                }

                ForEach(rows, id: \.1) { symbol, gesture, action in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: symbol)
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(Theme.rust)
                            .frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(gesture).font(.subheadline.weight(.semibold))
                            Text(action).font(.footnote).foregroundStyle(.white.opacity(0.65))
                        }
                    }
                }

                Text("The small dot in the bottom-right corner also opens the menu.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.5))

                Button(action: dismiss) {
                    Text("Got it")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(Theme.navy)
                }
            }
            .foregroundStyle(.white)
            .padding(24)
            .frame(maxWidth: 420)
            .background(Theme.navy, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 1))
            .padding(20)
        }
    }
}
