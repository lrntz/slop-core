import Foundation
import Observation
import SlopCoreKit

/// Syncs the contact list from the companion radio and manages contacts.
/// Handles incremental sync using `since` cursor from previous result.
@MainActor
@Observable
final class ContactsViewModel {
    private(set) var contacts: [Contact] = []
    private(set) var isLoading = false
    private(set) var lastError: String?
    private(set) var totalCount: UInt32 = 0
    private var sinceCursor: UInt32?

    @ObservationIgnored private weak var connectionVM: ConnectionViewModel?
    @ObservationIgnored private let client: CompanionClient?

    init(connectionVM: ConnectionViewModel, client: CompanionClient?) {
        self.connectionVM = connectionVM
        self.client = client
    }

    /// Sync all contacts from the radio. If a `sinceCursor` is set, only fetch updated contacts.
    func sync() async {
        guard let client else {
            lastError = "Not connected to a companion radio."
            return
        }

        isLoading = true
        lastError = nil
        do {
            let result = try await client.getContacts(since: sinceCursor)
            contacts = result.contacts
            totalCount = result.totalCount
            sinceCursor = result.mostRecentLastModified
            isLoading = false
        } catch {
            isLoading = false
            lastError = Self.describe(error)
        }
    }

    /// Force a full sync (ignore the `since` cursor).
    func forceFullSync() async {
        sinceCursor = nil
        await sync()
    }

    /// Remove a contact from the radio and local list.
    func remove(_ contact: Contact) async {
        guard let client else { return }
        do {
            try await client.removeContact(publicKey: contact.publicKey)
            contacts.removeAll { $0.publicKey == contact.publicKey }
        } catch {
            lastError = Self.describe(error)
        }
    }

    /// Reset the known path to a contact (next message floods instead of unicast).
    func resetPath(to contact: Contact) async {
        guard let client else { return }
        do {
            try await client.resetPath(publicKey: contact.publicKey)
            // Re-sync to get the updated contact record.
            await sync()
        } catch {
            lastError = Self.describe(error)
        }
    }

    private static func describe(_ error: Error) -> String {
        if let clientError = error as? CompanionClientError {
            return clientError.message
        }
        return error.localizedDescription
    }
}