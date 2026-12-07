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
    @State private var showsSearch = false

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .background {
                if showsSearch {
                    Color.clear
                        .frame(width: 0, height: 0)
                        .searchable(text: $text, isPresented: $showsSearch, placement: .toolbar,
                                    prompt: Text(String(localized: "検索")))
                }
            }
            .toolbar {
                if !showsSearch {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showsSearch = true
                        } label: {
                            Label(String(localized: "検索"), systemImage: "magnifyingglass")
                        }
                        .keyboardShortcut("f", modifiers: .command)
                    }
                }
            }
            .onChange(of: showsSearch) { _, presented in
                if !presented { text = "" }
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
