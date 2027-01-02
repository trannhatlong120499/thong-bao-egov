import SwiftUI

// Liquid Glass chỉ có từ iOS 26; máy cũ hơn giữ kiểu nền mờ như trước.

/// Gom các mảnh kính gần nhau để chúng hoà vào nhau khi đổi trạng thái.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content() }
        } else {
            content()
        }
    }
}

extension View {
    /// Nút viên thuốc để chọn một trong nhiều mục.
    @ViewBuilder func glassChip(on: Bool) -> some View {
        if #available(iOS 26.0, *) {
            foregroundStyle(on ? Color.white : Color.primary)
                .contentShape(Capsule())
                .glassEffect(on ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: Capsule())
        } else {
            foregroundStyle(on ? Color.white : Color.primary)
                .background(on ? Color.accentColor : Color(.secondarySystemBackground), in: Capsule())
        }
    }

    /// Hàng nút cuộn ngang: không cắt bóng của kính ở mép khung cuộn.
    @ViewBuilder func showsGlassShadow() -> some View {
        if #available(iOS 17.0, *) { scrollClipDisabled() } else { self }
    }

    /// Mảnh nổi trên nội dung: số trang, nút thoát toàn màn hình.
    @ViewBuilder func glassFloat<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }

    /// Thẻ lớn của khung tải.
    @ViewBuilder func glassCard(radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(Color(.systemBackground), in: shape)
                .shadow(color: .black.opacity(0.3), radius: 34, y: 14)
        }
    }

    /// Cuộn xuống thì thanh tab thu nhỏ; cuộc họp sắp tới nằm ngay trên thanh tab.
    @ViewBuilder func modernTabs<Accessory: View>(showAccessory: Bool, @ViewBuilder accessory: () -> Accessory) -> some View {
        if #available(iOS 26.1, *) {
            tabBarMinimizeBehavior(.onScrollDown)
                .tabViewBottomAccessory(isEnabled: showAccessory, content: accessory)
        } else if #available(iOS 26.0, *) {
            tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
    }
}

/// Từ iOS 26 các nút trên thanh đã có nền kính tròn, không cần thêm vòng tròn trong biểu tượng.
var moreIcon: String {
    if #available(iOS 26.0, *) { return "ellipsis" }
    return "ellipsis.circle"
}
