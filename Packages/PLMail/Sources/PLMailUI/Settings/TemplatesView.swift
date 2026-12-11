#if os(iOS)

public import PLMailCore

import JMAPKit
import SwiftUI

/// Settings → Templates: the user's own, to write and keep in order, and
/// the ones their organisation wrote, to read.
public struct TemplatesView: View {
    @State private var library: TemplateLibrary
    @State private var failure: String?
    private let accounts: [AccountSnapshot]

    public init(sync: MailSyncService) {
        _library = State(
            wrappedValue: TemplateLibrary(
                client: sync.jmapClient, allowsOwn: sync.policies.templates))
        accounts = sync.accounts
    }

    public var body: some View {
        List {
            if let message = failure ?? library.failure {
                Text(verbatim: message).font(.footnote).foregroundStyle(.secondary)
            }

            if library.allowsOwn {
                Section {
                    ForEach(library.own) { template in
                        NavigationLink {
                            TemplateEditorView(
                                library: library, template: template, accounts: accounts)
                        } label: {
                            row(template)
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { library.own[$0].id }
                        Task {
                            for id in ids {
                                do { try await library.delete(id) } catch {
                                    failure = error.localizedDescription
                                }
                            }
                        }
                    }

                    NavigationLink {
                        TemplateEditorView(library: library, template: nil, accounts: accounts)
                    } label: {
                        Label(.ui("New template"), systemImage: "plus")
                    }
                    .accessibilityIdentifier("template-new")
                } header: {
                    if library.organisation.isEmpty == false { Text(.ui("Yours")) }
                } footer: {
                    Text(
                        .ui(
                            "Insert one from Attach in the composer. Variables are filled in for each message."
                        ))
                }
            }

            if library.organisation.isEmpty == false {
                Section {
                    ForEach(library.organisation) { template in
                        NavigationLink {
                            TemplatePreviewView(template: template)
                        } label: {
                            row(template)
                        }
                    }
                } header: {
                    Text(.ui("From your organisation"))
                } footer: {
                    Text(.ui("Written by an administrator. You can insert them, not change them."))
                }
            }
        }
        .overlay {
            if library.isLoading, library.templates.isEmpty { ProgressView() }
        }
        .navigationTitle(Text(.ui("Templates")))
        .task { await library.load() }
        .refreshable { await library.load() }
    }

    private func row(_ template: MailTemplate) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(template.name.isEmpty ? String(localized: .ui("Untitled")) : template.name)
            if let group = template.organisation?.group {
                Text(.ui("For \(group)")).font(.caption).foregroundStyle(.secondary)
            } else if let subject = template.subject, subject.isEmpty == false {
                Text(subject).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

/// Writes or changes one of the user's own templates.
struct TemplateEditorView: View {
    let library: TemplateLibrary
    let template: MailTemplate?
    let accounts: [AccountSnapshot]

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var subject = ""
    @State private var text = AttributedString()
    @State private var selection = AttributedTextSelection()
    @State private var accountID: String?
    @State private var isSaving = false
    @State private var failure: String?
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                TextField(String(localized: .ui("Name")), text: $name)
                    .accessibilityIdentifier("template-name")
                TextField(String(localized: .ui("Subject")), text: $subject)
                    .accessibilityIdentifier("template-subject")
            } footer: {
                Text(
                    .ui(
                        "The name is for you; it is never sent. The subject fills an empty subject line."
                    ))
            }

            Section {
                RichTextEditor(text: $text, selection: $selection)
                    .frame(minHeight: 180)
                    .accessibilityIdentifier("template-body")
                if library.variables.isEmpty == false {
                    variablesMenu.accessibilityIdentifier("template-variables")
                }
            } header: {
                Text(.ui("Message"))
            }

            if accounts.count > 1 {
                Picker(selection: $accountID) {
                    Text(.ui("Every account")).tag(String?.none)
                    ForEach(accounts, id: \.accountKey) { account in
                        Text(verbatim: account.name).tag(Optional(account.accountID.rawValue))
                    }
                } label: {
                    Text(.ui("File under"))
                }
            }

            if let failure {
                Text(verbatim: failure).foregroundStyle(.red)
            }
        }
        .navigationTitle(
            template == nil ? Text(.ui("New template")) : Text(verbatim: template?.name ?? "")
        )
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Above the keyboard too, so a variable goes in at the caret
            // without leaving the text.
            ToolbarItemGroup(placement: .keyboard) {
                if library.variables.isEmpty == false {
                    variablesMenu.accessibilityIdentifier("template-variables-keyboard")
                    Spacer()
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(.ui("Save")) { Task { await save() } }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isSaving)
                    .accessibilityIdentifier("template-save")
            }
        }
        .onAppear {
            guard loaded == false else { return }
            loaded = true
            if let template {
                name = template.name
                subject = template.subject ?? ""
                text = MailHTML.attributedString(fromHTML: template.htmlBody)
                accountID = template.accountId
            }
        }
    }

    private var variablesMenu: some View {
        Menu {
            ForEach(library.variables, id: \.name) { variable in
                Button(TemplateVariableName.title(variable.name)) {
                    text.replaceSelection(&selection, withCharacters: "{{\(variable.name)}}")
                }
            }
        } label: {
            Label(.ui("Insert a variable"), systemImage: "curlybraces")
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let fields = TemplateFields(
            name: name.trimmingCharacters(in: .whitespaces),
            subject: .some(subject.trimmingCharacters(in: .whitespaces)),
            htmlBody: MailHTML.html(from: text),
            accountId: template?.accountId == accountID && template != nil ? nil : .some(accountID))
        do {
            try await library.save(id: template?.id, fields: fields)
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// An organisation's template, read-only.
struct TemplatePreviewView: View {
    let template: MailTemplate

    var body: some View {
        Form {
            if let subject = template.subject, subject.isEmpty == false {
                LabeledContent {
                    Text(verbatim: subject)
                } label: {
                    Text(.ui("Subject"))
                }
            }
            Section {
                Text(MailHTML.attributedString(fromHTML: template.htmlBody))
            }
        }
        .navigationTitle(Text(verbatim: template.name))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What a template variable is called in a menu.
enum TemplateVariableName {
    static func title(_ name: String) -> String {
        switch name {
        case "recipient.first_name": String(localized: .ui("Recipient's first name"))
        case "recipient.name": String(localized: .ui("Recipient's name"))
        case "recipient.email": String(localized: .ui("Recipient's address"))
        case "sender.name": String(localized: .ui("Your name"))
        case "sender.email": String(localized: .ui("Your address"))
        case "signature": String(localized: .ui("Signature"))
        case "date": String(localized: .ui("Today's date"))
        default: name
        }
    }
}

#endif
