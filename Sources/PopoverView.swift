import SwiftUI

/// Which tab the popover shows. Lives as long as the app, so reopening the popover keeps the last tab.
final class PopoverTabs: ObservableObject {
    enum Tab {
        case reviews
        case epic
        case argo
    }

    @Published var selection = Tab.reviews
}

struct PopoverView: View {
    @ObservedObject var tabs: PopoverTabs
    let features: Features
    let update: UpdateBanner
    let reviews: ReviewListView
    let epic: TicketListView
    let argo: ArgoListView
    let openRoulette: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            update
            if features.epic || features.argo || features.roulette {
                HStack(spacing: 10) {
                    if features.epic || features.argo {
                        Picker("", selection: $tabs.selection) {
                            Text("Reviews").tag(PopoverTabs.Tab.reviews)
                            if features.epic { Text("Epic").tag(PopoverTabs.Tab.epic) }
                            if features.argo { Text("Argo").tag(PopoverTabs.Tab.argo) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    } else {
                        Spacer()
                    }
                    if features.roulette {
                        Button(action: openRoulette) { Label("Ruleta", systemImage: "dice") }
                            .help("Abrir la ruleta de tickets")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
            }
            switch tabs.selection {
            case .reviews: reviews
            case .epic: epic
            case .argo: argo
            }
        }
    }
}
