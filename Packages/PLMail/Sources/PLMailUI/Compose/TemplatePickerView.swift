#if os(iOS)

import JMAPKit
import PLMailCore
import SwiftUI

/// Picks a template to insert, rendered by the server for this message;
/// and keeps what has been written as a new one.
struct TemplatePickerView: View {
    let model: ComposeModel
    let onInsert: (TemplateInsertion) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var templates: [MailTemplate]?
    @State private var failure: String?
    @State private var inserting: String?
    @State private var savedName: String?
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List {
                if let failure {
                    Text(failure).foregroundStyle(.secondary)
                }
                if let templates {
                    if templates.isEmpty {
                        Text(
                            .ui(
                                "No templates yet. Write one here and keep it with Save as template."
                            )
                        )
                        .foregroundStyle(.secondary)
                    }
                    ForEach(shown(templates)) { template in
                        Button {
                            Task { await insert(template) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(
                                        template.name.isEmpty
                                            ? String(localized: .ui("Untitled")) : template.name
                                    )
                                    .foregroundStyle(.primary)
                                    if let subject = template.subject, subject.isEmpty == false {
                                        Text(subject).font(.caption).foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                if inserting == template.id {
                                    ProgressView()
                                } else if template.organisation != nil {
                                    Image(systemName: "building.2")
                                        .foregroundStyle(.secondary)
                                        .accessibilityLabel(Text(.ui("From your organisation")))
                                }
                            }
                        }
                        .accessibilityIdentifier("template-\(template.name)")
                        .disabled(inserting != nil)
                    }
                } else if failure == nil {
                    ProgressView()
                }

                Section {
                    Button(.ui("Save as template"), systemImage: "square.and.arrow.down") {
                        Task { await save() }
                    }
                    .disabled(model.isEmpty)
                } footer: {
                    if let savedName {
                        Text(.ui("Kept as “\(savedName)”."))
                    }
                }
            }
            .searchable(text: $search)
            .navigationTitle(Text(.ui("Templates")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(.ui("Cancel")) { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private func shown(_ list: [MailTemplate]) -> [MailTemplate] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard query.isEmpty == false else { return list }
        return list.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || ($0.subject ?? "").localizedCaseInsensitiveContains(query)
        }
    }

    private func load() async {
        do {
            templates = try await model.loadTemplates()
        } catch {
            failure = String(localized: .ui("Templates could not be loaded."))
        }
    }

    private func insert(_ template: MailTemplate) async {
        inserting = template.id
        defer { inserting = nil }
        do {
            let insertion = try await model.renderTemplate(template)
            onInsert(insertion)
            dismiss()
        } catch {
            failure = String(localized: .ui("That template could not be inserted."))
        }
    }

    private func save() async {
        let fallback = String(localized: .ui("Untitled"))
        do {
            try await model.saveAsTemplate(fallbackName: fallback)
            let subject = model.subject.trimmingCharacters(in: .whitespaces)
            savedName = subject.isEmpty ? fallback : subject
            await load()
        } catch {
            failure = error.localizedDescription
        }
    }
}

#endif
