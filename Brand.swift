import SwiftUI

let pine = Color(.sRGB, red: 0.12, green: 0.54, blue: 0.43, opacity: 1)
let brandFont = Font.system(size: 20, weight: .bold)

struct BrandLeaf: View {
    var body: some View {
        Image(systemName: "leaf.fill")
            .font(brandFont)
            .foregroundStyle(pine)
    }
}
