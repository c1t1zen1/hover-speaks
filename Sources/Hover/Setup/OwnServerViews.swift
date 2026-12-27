import DiveKit
import SwiftUI

/// The setup's choice: H's servers, or a server of the user's own (`ModelPage`). Looking at a side changes nothing: only its button does.
struct ServerChoice: View {
    @ObservedObject var model: SetupModel
    let compact: Bool

    var body: some View {
        HStack(spacing: 12) {
            card(.h, "cloud", "H’s servers", "Holo models, with your H account. Your words and screen images are sent to H.")
            card(.own, "lock.laptopcomputer", "Your own server", "Any OpenAI-compatible server. If it is on this Mac, nothing leaves it.")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ source: SetupModel.Source, _ symbol: String, _ title: String, _ detail: String) -> some View {
        ChoiceCard(
            symbol: symbol, title: title, detail: compact ? nil : detail, selected: model.source == source, inUse: model.sourceInUse == source
        ) { model.select(source) }
    }
}

private struct ChoiceCard: View {
    let symbol: String
    let title: String
    let detail: String?
    let selected: Bool
    let inUse: Bool
    let action: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 9) {
                    Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(selected ? p.accent : p.soft).frame(width: 20)
                    Text(title).font(SetupTheme.sans(14, .semibold)).foregroundStyle(p.ink)
                    Spacer(minLength: 0)
                    if inUse { Text("In use").font(SetupTheme.sans(12, .medium)).foregroundStyle(p.good) }
                }
                if let detail {
                    Text(detail).font(SetupTheme.sans(12.5)).foregroundStyle(p.soft).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, detail == nil ? 9 : 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(p.panel))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? p.accent : p.hairline, lineWidth: selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickCursor()
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Said from the address alone, as it is typed. `LocalOnly` holds the first case: keep the two in step.
struct WhereDataGoes: View {
    let place: OwnServer.Place
    /// The user lets H stand in when the server does not answer.
    let mayUseH: Bool
    @Environment(\.palette) private var p

    private var title: String {
        switch place {
        case .thisMac: return mayUseH ? "Your data stays on this Mac, or goes to H" : "Nothing leaves this Mac"
        case .elsewhere(let host, _): return "Your data goes to \(host)"
        }
    }
    private var detail: String {
        switch place {
        case .thisMac where mayUseH:
            return "Your words, screen images and screen text go to your server here. When it does not answer, they go to H."
        case .thisMac:
            return "Your words, your voice and your screen stay here. Hover does not contact H, a voice service or GitHub. "
                + "If your server stops, Hover tells you and sends nothing elsewhere."
        case .elsewhere(_, let encrypted):
            return "Your words, screen images and screen text are sent to that server, and " + (mayUseH ? "to H when it does not answer." : "never to H.")
                + (encrypted ? "" : " The connection is not encrypted (http): use it only on a network you trust.")
                + " For nothing to leave this Mac, run the server here and use an address that starts with http://127.0.0.1."
        }
    }

    var body: some View {
        let here = place == .thisMac && !mayUseH
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: here ? "lock.shield.fill" : "arrow.up.right.circle.fill")
                .font(.system(size: 20)).foregroundStyle(here ? p.good : p.soft).frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(SetupTheme.sans(15, .semibold)).foregroundStyle(p.ink)
                Text(detail).font(SetupTheme.sans(12.5)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
                if here {
                    Text(
                        "Websites and apps that Hover uses for you still go online, and your server must run the model itself, "
                            + "not pass requests on to a cloud."
                    )
                    .font(SetupTheme.sans(12.5)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(here ? p.good.opacity(0.12) : p.panel))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(here ? p.good : p.hairline, lineWidth: here ? 1.5 : 1))
        .accessibilityElement(children: .combine)
    }
}
