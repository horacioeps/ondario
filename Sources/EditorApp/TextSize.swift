import SwiftUI

/// One size for all the text of the app: the A buttons, ⌘+ and ⌘−. macOS has no such setting for its own fonts, so every
/// text says its normal size with `.sized` and grows from there.
private struct TextScaleKey: EnvironmentKey { static let defaultValue = 1.0 }
extension EnvironmentValues { var textScale: Double { get { self[TextScaleKey.self] } set { self[TextScaleKey.self] = newValue } } }

private struct Sized: ViewModifier {
    @Environment(\.textScale) private var scale
    let size: Double, weight: Font.Weight, design: Font.Design
    func body(content: Content) -> some View { content.font(.system(size: size * scale, weight: weight, design: design)) }
}
extension View {
    func sized(_ size: Double, _ weight: Font.Weight = .regular, design: Font.Design = .default) -> some View { modifier(Sized(size: size, weight: weight, design: design)) }
    /// For the window and everything that opens over it.
    func textScale(_ s: Double) -> some View { sized(13).environment(\.textScale, s).controlSize(s >= 1.3 ? .large : .regular) }
}

/// These two keep their own size, so they stay under the mouse while you press them.
struct TextSizeButtons: View {
    @ObservedObject var editor: Editor
    var body: some View {
        HStack(spacing: 0) {
            button("Smaller Text", 11, -1).help("Smaller text (⌘−)").disabled(editor.prefs.scale <= Preferences.scales.lowerBound)
            Button("\(Int((editor.prefs.scale * 100).rounded())) %") { editor.zoomText(0) }.font(.system(size: 11)).monospacedDigit().frame(minWidth: 44)
                .help("Back to the normal size (⌘0)").accessibilityLabel("Text size, \(Int((editor.prefs.scale * 100).rounded())) percent")
            button("Larger Text", 17, 1).help("Larger text (⌘+)").disabled(editor.prefs.scale >= Preferences.scales.upperBound)
        }.buttonStyle(.plain).foregroundStyle(.secondary).fixedSize()
    }
    private func button(_ name: String, _ size: CGFloat, _ step: Double) -> some View {
        Button { editor.zoomText(step) } label: { Text("A").font(.system(size: size, weight: .medium)).frame(width: 28, height: 26).contentShape(Rectangle()) }.accessibilityLabel(name)
    }
}
