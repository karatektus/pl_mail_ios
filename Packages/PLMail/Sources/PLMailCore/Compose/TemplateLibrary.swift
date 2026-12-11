import Foundation
import JMAPKit
import Observation

/// The user's templates for Settings: their own to write, rename, file and
/// delete, and their organisation's to read. Nothing is pushed for
/// templates, so the list is fetched whenever the screen opens.
@MainActor
@Observable
public final class TemplateLibrary {
    public private(set) var templates: [MailTemplate] = []
    public private(set) var isLoading = false
    public private(set) var failure: String?
    /// The vocabulary the server offers; empty until loaded.
    public private(set) var variables: [TemplatesCapability.Variable] = []
    /// False when an administrator turned own templates off: the list is
    /// then the organisation's only.
    public let allowsOwn: Bool

    private let client: JMAPClient

    public init(client: JMAPClient, allowsOwn: Bool) {
        self.client = client
        self.allowsOwn = allowsOwn
    }

    public var own: [MailTemplate] { templates.filter { $0.organisation == nil } }
    public var organisation: [MailTemplate] { templates.filter { $0.organisation != nil } }

    public func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let session = try await client.session()
            variables = session.capabilities.templates?.variables ?? []
            var builder = RequestBuilder(session: session)
            let get = builder.add(TemplateGet())
            templates = try await client.send(builder).result(of: get).list.sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            failure = nil
        } catch {
            failure = String(localized: "Templates could not be loaded.", bundle: .module)
        }
    }

    /// Creates (`id` nil) or updates one; throws the server's refusal.
    public func save(id: String?, fields: TemplateFields) async throws {
        var builder = RequestBuilder(session: try await client.session())
        let set = builder.add(
            id.map { TemplateSet(update: [$0: fields]) } ?? TemplateSet(create: ["new": fields]))
        if let refusal = try await client.send(builder).result(of: set).refusal {
            throw TemplateRefusal(description: refusal.description ?? refusal.type)
        }
        await load()
    }

    public func delete(_ id: String) async throws {
        var builder = RequestBuilder(session: try await client.session())
        let set = builder.add(TemplateSet(destroy: [id]))
        if let refusal = try await client.send(builder).result(of: set).refusal {
            throw TemplateRefusal(description: refusal.description ?? refusal.type)
        }
        templates.removeAll { $0.id == id }
    }
}
