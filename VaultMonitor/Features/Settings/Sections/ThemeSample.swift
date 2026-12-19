import SwiftUI

struct ThemeSample: View {
    var dark: Bool
    var body: some View {
        VStack(spacing: 0) {
            Color.gray.opacity(0.14).frame(height: 14)
            HStack(spacing: Spacing.small) {
                VStack {
                    RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0x2176FD)).frame(width: 28, height: 8).padding(.top, Spacing.small)
                    Spacer()
                }.frame(width: 36).background(Color.gray.opacity(0.17))
                VStack(spacing: 5) {
                    ForEach(0..<2, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 4).fill(Color.gray.opacity(0.18))
                    }
                }.padding(.vertical, Spacing.small).padding(.trailing, 7)
            }
        }.background(dark ? Color(hex: 0x202633) : .white)
    }
}
