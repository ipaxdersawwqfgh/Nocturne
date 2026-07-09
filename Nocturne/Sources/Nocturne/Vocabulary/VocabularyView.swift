import SwiftUI

/// Editor del vocabulario personalizado (Dictionary): reglas «de → a» aplicadas al texto final.
struct VocabularyView: View {
    @ObservedObject private var store = VocabularyStore.shared
    @ObservedObject private var settings = SettingsStore.shared
    @State private var dictionarySubTab = 0 // 0 = All, 1 = Personal, 2 = Shared

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L.string("Dictionary"))
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(FlowTheme.text)
                    Text(L.string("Flow aprende tus palabras, nombres y abreviaturas personalizadas."))
                        .font(.system(size: 14))
                        .foregroundStyle(FlowTheme.textMuted)
                }
                Spacer()
                Button {
                    store.add()
                } label: {
                    Label(L.string("Add new"), systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(FlowTheme.text)
                .foregroundStyle(FlowTheme.bg)
            }
            .padding(.horizontal, 32)
            .padding(.top, 32)

            // Sub-tabs & Search Icon Mock
            HStack {
                Picker("", selection: $dictionarySubTab) {
                    Text(L.string("All")).tag(0)
                    Text(L.string("Personal")).tag(1)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)

                Spacer()

                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                    Image(systemName: "arrow.up.arrow.down")
                    Image(systemName: "arrow.clockwise")
                }
                .foregroundStyle(FlowTheme.textMuted)
            }
            .padding(.horizontal, 32)
            .padding(.top, 16)

            // Banner
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L.string("Flow spells the way you do"))
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(FlowTheme.text)
                    Text(L.string("Flow learns your unique words and names — automatically or manually. Add personal terms, company jargon, client names, or industry-specific lingo."))
                        .font(.system(size: 14))
                        .foregroundStyle(FlowTheme.textMuted)
                }
                Spacer()
                Image(systemName: "character.book.closed")
                    .font(.system(size: 40))
                    .foregroundStyle(FlowTheme.border)
            }
            .padding(24)
            .background(FlowTheme.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(FlowTheme.border, lineWidth: 1))
            .padding(.horizontal, 32)
            .padding(.top, 16)

            Divider().background(FlowTheme.border)
                .padding(.top, 24)

            if store.rules.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "character.book.closed")
                        .font(.system(size: 34)).foregroundStyle(FlowTheme.border)
                    Text(L.string("Sin reglas todavía")).foregroundStyle(FlowTheme.textMuted)
                    Text(L.string("Ej.: «jon» → «John», «get user data» → «getUserData»"))
                        .font(.system(size: 12)).foregroundStyle(FlowTheme.textMuted)
                }
                Spacer()
            } else {
                List {
                    HStack {
                        Text(L.string("Cuando oiga…")).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(FlowTheme.textMuted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(L.string("Escribe…")).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(FlowTheme.textMuted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(width: 96)
                    }
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .padding(.horizontal, 8)
                    .padding(.top, 16)

                    ForEach($store.rules) { $rule in
                        VocabRow(rule: $rule) { store.delete(rule) }
                            .listRowBackground(Color.clear)
                            .listRowSeparatorTint(FlowTheme.border)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 16)
            }
        }
        .background(FlowTheme.bg)
    }
}

private struct VocabRow: View {
    @ObservedObject private var settings = SettingsStore.shared
    @Binding var rule: VocabRule
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField(L.string("e.g. jon"), text: $rule.from)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: .infinity)
            Image(systemName: "arrow.right").font(.system(size: 12)).foregroundStyle(FlowTheme.textMuted)
            TextField(L.string("e.g. John"), text: $rule.to)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: .infinity)

            Toggle("", isOn: $rule.wholeWord)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .help(L.string("Palabra completa (no dentro de otras palabras)"))

            Toggle("Aa", isOn: $rule.caseSensitive)
                .toggleStyle(.button)
                .controlSize(.small)
                .help(L.string("Distinguir mayúsculas/minúsculas"))

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)
            .help(L.string("Borrar regla"))
        }
        .padding(.vertical, 8)
    }
}
