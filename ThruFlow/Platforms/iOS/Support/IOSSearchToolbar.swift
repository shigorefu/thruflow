import SwiftUI

#if os(iOS)
private struct IOSSearchToolbarModifier: ViewModifier {
    @Binding var text: String
    @Binding var isPresented: Bool
    let prompt: String

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            searchableContent(content)
                .searchToolbarBehavior(.minimize)
        } else {
            searchableContent(content)
        }
    }

    private func searchableContent(_ content: Content) -> some View {
        content
            .searchable(
                text: $text,
                isPresented: $isPresented,
                placement: .toolbar,
                prompt: Text(prompt)
            )
            .onChange(of: isPresented) { _, newValue in
                if !newValue {
                    text = ""
                }
            }
    }
}

private struct IOSSearchNavigationModifier: ViewModifier {
    let title: String
    @Binding var text: String
    @State private var isPresented = false
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    if isPresented {
                        TextField(String(localized: "検索"), text: $text)
                            .textFieldStyle(.roundedBorder)
                            .submitLabel(.search)
                            .focused($isFocused)
                            .onAppear { isFocused = true }
                    } else {
                        IOSNavigationTitleLabel(title: title)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if isPresented {
                        Button {
                            isFocused = false
                            text = ""
                            isPresented = false
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel(String(localized: "閉じる"))
                        .keyboardShortcut(.cancelAction)
                    } else {
                        Button {
                            isPresented = true
                        } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .accessibilityLabel(String(localized: "検索"))
                        .keyboardShortcut("f", modifiers: .command)
                    }
                }
            }
    }
}

private struct IOSNavigationTitleLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.headline)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    func iosCenteredNavigationTitle(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    IOSNavigationTitleLabel(title: title)
                }
            }
    }

    func iosSearchNavigationTitle(_ title: String, text: Binding<String>) -> some View {
        modifier(IOSSearchNavigationModifier(title: title, text: text))
    }

    func iosToolbarSearch(
        text: Binding<String>,
        isPresented: Binding<Bool>,
        prompt: String
    ) -> some View {
        modifier(
            IOSSearchToolbarModifier(
                text: text,
                isPresented: isPresented,
                prompt: prompt
            )
        )
    }
}
#endif
