import SwiftUI

/// Việc một danh sách đang làm, để RootView phủ khung tải lên cả màn hình.
struct LoadState: Equatable {
    var title: String
    /// Chỉ có khi đang tải hết danh sách.
    var loaded = 0, total = 0
    var remaining: TimeInterval?
    var firstTime = false
}

/// Phủ mờ cả màn hình và chặn thao tác trong lúc cập nhật.
struct LoadingOverlay: View {
    let state: LoadState
    let icon: String
    /// Danh sách đang đọc ở lượt kiểm tra; nil là đã qua bước đó.
    let checking: SourceKind?
    let hide: () -> Void
    /// Tải lâu thì mới cho ẩn khung, để không bị kẹt khi eGov chậm.
    @State private var canHide = false

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            Color.black.opacity(0.28).ignoresSafeArea()
            VStack(spacing: 20) {
                LoadingRing(part: state.total > 0 ? min(1, Double(state.loaded) / Double(state.total)) : nil, icon: icon)
                VStack(spacing: 6) {
                    Text(state.title).font(.title3.bold()).multilineTextAlignment(.center)
                    if state.total > 0 {
                        Text("\(state.loaded.grouped) / \(state.total.grouped) văn bản").font(.headline.monospacedDigit())
                        Text(state.remaining.map(\.aboutLeft) ?? "đang ước tính thời gian…").font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text("Vui lòng đợi một chút").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                steps
                if state.firstTime {
                    Text("Chỉ lần đầu mới phải tải hết, lần sau app chỉ tải phần mới. Hãy giữ app mở tới khi xong.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                if canHide { Button("Xem trong lúc tải", action: hide).buttonStyle(.bordered) }
            }
            .padding(28)
            .frame(maxWidth: 330)
            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 30, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 34, y: 14)
            .padding(24)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .task {
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            if !Task.isCancelled { withAnimation { canHide = true } }
        }
    }

    /// Ba danh sách app lần lượt kiểm tra.
    private var steps: some View {
        let order = AppModel.fullOrder
        let current = checking.flatMap { order.firstIndex(of: $0) } ?? order.count
        return HStack(spacing: 14) {
            ForEach(Array(order.enumerated()), id: \.offset) { i, kind in
                VStack(spacing: 5) {
                    Image(systemName: i < current ? "checkmark.circle.fill" : kind.icon)
                        .font(.title3)
                        .foregroundStyle(i < current ? Color.green : i == current ? Color.accentColor : Color.secondary)
                        .frame(height: 24)
                    Text(kind.label).font(.caption2.weight(i == current ? .bold : .regular))
                        .foregroundStyle(i == current ? Color.primary : Color.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .animation(.easeInOut, value: current)
    }
}

private struct LoadingRing: View {
    @Environment(\.accessibilityReduceMotion) private var still
    /// nil: chưa biết tổng số nên chỉ xoay.
    let part: Double?
    let icon: String
    @State private var spin = false

    var body: some View {
        ZStack {
            // Quầng sáng thở nhẹ phía sau.
            Circle().fill(Color.accentColor.opacity(0.16)).scaleEffect(spin && !still ? 1.16 : 0.94).blur(radius: 10)
                .animation(still ? nil : .easeInOut(duration: 1.2).repeatForever(autoreverses: true), value: spin)
            Circle().stroke(Color.accentColor.opacity(0.18), lineWidth: 14)
            if let part {
                Circle().trim(from: 0, to: part)
                    .stroke(LinearGradient(colors: [.cyan, .accentColor], startPoint: .top, endPoint: .bottom),
                            style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut(duration: 0.6), value: part)
                Text("\(Int(part * 100))%").font(.system(size: 40, weight: .heavy, design: .rounded).monospacedDigit())
            } else {
                Circle().trim(from: 0, to: 0.28)
                    .stroke(LinearGradient(colors: [.cyan, .accentColor], startPoint: .top, endPoint: .bottom),
                            style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(spin ? 360 : 0))
                    .animation(still ? nil : .linear(duration: 1).repeatForever(autoreverses: false), value: spin)
                Image(systemName: icon).font(.system(size: 44, weight: .semibold)).foregroundStyle(Color.accentColor)
            }
        }
        .frame(width: 160, height: 160)
        .onAppear { spin = true }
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
