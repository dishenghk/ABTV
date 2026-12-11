import SwiftUI

struct VideoDescriptionPanel: View {
    let detail: UGCVideoDetail

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("视频简介")
                .font(.system(size: 48, weight: .bold))
                .frame(maxWidth: .infinity)
                .padding(.top, 92)
                .padding(.bottom, 60)
            Text(detail.title)
                .font(.system(size: 40, weight: .bold))
            if let owner = detail.owner {
                HStack(spacing: 12) {
                    AsyncImage(url: URL(string: normalizeImageURL(owner.face))) { image in
                        image.resizable().scaledToFill()
                    } placeholder: { Color.white.opacity(0.12) }
                    .frame(width: 38, height: 38)
                    .clipShape(.circle)
                    .accessibilityHidden(true)
                    Text(owner.name).font(.system(size: 26))
                }
                .padding(.top, 30)
            }
            if let published = detail.pubdate, published > 0 {
                Text(Date(timeIntervalSince1970: Double(published)), format: .dateTime.year().month().day())
                    .font(.system(size: 24))
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.top, 24)
            }
            ScrollView {
                Text(detail.desc.flatMap { $0.isEmpty ? nil : $0 } ?? "暂无简介")
                    .font(.system(size: 28))
                    .lineSpacing(10)
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .focusable()
            .padding(.top, 36)
            .padding(.bottom, 90)
        }
        .padding(.horizontal, 60)
        .frame(width: 942)
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .background(Color(white: 33 / 255))
    }
}
