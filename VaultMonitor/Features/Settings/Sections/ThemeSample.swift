import SwiftUI

struct ThemeSample: View {
    var dark: Bool
    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { index in
                    HStack(spacing: 3) {
                        Circle().fill(Palette.accent).frame(width: 4, height: 4)
                        Capsule().fill(Palette.muted).frame(width: 15, height: 2)
                    }
                    .frame(width: 28, height: 9)
                    .background(index == 0 ? Palette.selection : .clear, in: .rect(cornerRadius: 3))
                }
                Spacer(minLength: 0)
            }.padding(.top, 16).frame(width: 36).background(Palette.sidebar)
            Divider()
            VStack(spacing: 5) {
                HStack {
                    Capsule().fill(Palette.muted).frame(width: 19, height: 3)
                    Spacer(minLength: 0)
                    Capsule().fill(Palette.chrome).frame(width: 20, height: 7)
                }
                ForEach(0..<2, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 4).fill(Palette.panel)
                }
            }
            .padding(Spacing.small)
        }
        .background(Palette.canvas)
        .environment(\.colorScheme, dark ? .dark : .light)
        .accessibilityHidden(true)
    }
}
