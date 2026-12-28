import SwiftUI

/// Tải toàn bộ lần đầu: vòng phần trăm, số đã tải, thời gian còn lại.
struct LoadingCard: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let kind: SourceKind
    let loaded: Int
    let total: Int
    let remaining: TimeInterval?
    let preview: () -> Void
    @State private var spin = false

    private var part: Double { total > 0 ? min(1, Double(loaded) / Double(total)) : 0 }

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().stroke(Color.accentColor.opacity(0.14), lineWidth: 12)
                if loaded > 0 {
                    Circle().trim(from: 0, to: part)
                        .stroke(LinearGradient(colors: [.accentColor.opacity(0.65), .accentColor], startPoint: .top, endPoint: .bottom),
                                style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeInOut(duration: 0.6), value: part)
                    VStack(spacing: 2) {
                        Text("\(Int(part * 100))%").font(.system(.largeTitle, design: .rounded).bold().monospacedDigit())
                        Image(systemName: kind.icon).font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    // Chưa biết tổng số: một cung xoay.
                    Circle().trim(from: 0, to: 0.22)
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(spin ? 360 : 0))
                        .animation(still ? nil : .linear(duration: 1.1).repeatForever(autoreverses: false), value: spin)
                    Image(systemName: kind.icon).font(.title).foregroundStyle(Color.accentColor)
                }
            }
            .frame(width: 148, height: 148)
            VStack(spacing: 6) {
                Text(loaded > 0 ? "Đang tải \(kind.label.lowercased())" : "Đang mở danh sách trên eGov").font(.headline)
                if loaded > 0 {
                    Text("\(loaded.grouped) / \(total.grouped) văn bản").font(.subheadline.monospacedDigit())
                    Text(remaining.map(\.aboutLeft) ?? "đang ước tính thời gian…").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Text("Chỉ lần đầu mới phải tải hết. Những lần sau app chỉ tải phần mới. Hãy giữ app mở tới khi xong.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if loaded > 0 {
                Button("Xem trước phần đã tải", action: preview).buttonStyle(.bordered).controlSize(.regular)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .padding(.horizontal, 20)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onAppear { spin = true }
        .accessibilityElement(children: .contain)
    }
}

/// Thanh mảnh khi đang xem danh sách mà app vẫn tải tiếp phía sau.
struct LoadingBar: View {
    let loaded: Int
    let total: Int
    let remaining: TimeInterval?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ProgressView(value: Double(min(loaded, total)), total: Double(max(total, 1)))
                .animation(.easeInOut(duration: 0.6), value: loaded)
            Text(["Đang tải \(loaded.grouped) / \(total.grouped)", remaining?.aboutLeft].compactMap { $0 }.joined(separator: " · "))
                .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

/// Dòng giả nhấp nháy nhẹ, giữ chỗ cho danh sách sắp hiện.
struct SkeletonRow: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var dim = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { bar(110, 13); Spacer(); bar(74, 11) }
            bar(nil, 13)
            bar(210, 11)
        }
        .padding(.vertical, 8)
        .opacity(dim ? 0.45 : 1)
        .animation(still ? nil : .easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: dim)
        .onAppear { dim = true }
        .accessibilityHidden(true)
    }

    private func bar(_ width: CGFloat?, _ height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: height / 2).fill(Color(.systemFill)).frame(width: width, height: height)
    }
}
