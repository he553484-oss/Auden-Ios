// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI

/// Smooth Apple Music-style horizontal marquee for long track titles and artists.
public struct MarqueeText: View {
    public let text: String
    public let style: AppTextStyle
    public let color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var textWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var animateOffset = false

    public init(_ text: String, style: AppTextStyle, color: Color) {
        self.text = text
        self.style = style
        self.color = color
    }

    private var needsScroll: Bool {
        !reduceMotion && textWidth > containerWidth + 4 && containerWidth > 0
    }

    public var body: some View {
        GeometryReader { geo in
            let avail = geo.size.width
            ZStack(alignment: .leading) {
                // Hidden probe to measure intrinsic single-line width
                Text(text)
                    .audenFont(style)
                    .fixedSize(horizontal: true, vertical: false)
                    .hidden()
                    .background(GeometryReader { proxy in
                        Color.clear
                            .onAppear { textWidth = proxy.size.width }
                            .onChange(of: text) { _ in
                                animateOffset = false
                                textWidth = proxy.size.width
                            }
                            .onChange(of: proxy.size.width) { newW in
                                textWidth = newW
                            }
                    })

                if needsScroll {
                    let gap: CGFloat = 44
                    let travel = textWidth + gap
                    HStack(spacing: gap) {
                        Text(text).audenFont(style).foregroundStyle(color).fixedSize(horizontal: true, vertical: false)
                        Text(text).audenFont(style).foregroundStyle(color).fixedSize(horizontal: true, vertical: false)
                    }
                    .offset(x: animateOffset ? -travel : 0)
                    .animation(
                        animateOffset
                            ? .linear(duration: Double(travel) / 28.0).delay(1.6).repeatForever(autoreverses: false)
                            : .default,
                        value: animateOffset
                    )
                    .onAppear {
                        containerWidth = avail
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            animateOffset = true
                        }
                    }
                    .onChange(of: text) { _ in
                        animateOffset = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            animateOffset = true
                        }
                    }
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: .black, location: 0.04),
                                .init(color: .black, location: 0.92),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                } else {
                    Text(text)
                        .audenFont(style)
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .onAppear { containerWidth = avail }
                        .onChange(of: avail) { containerWidth = $0 }
                }
            }
            .frame(width: avail, alignment: .leading)
            .clipped()
        }
        .frame(height: style.pointSize * 1.35)
    }
}
