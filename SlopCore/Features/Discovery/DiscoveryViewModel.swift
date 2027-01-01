import Foundation
import Observation
import SlopCoreKit

/// Discovery view model: shows repeaters, room servers, and heard adverts from contacts.
@MainActor
@Observable
final class DiscoveryViewModel {
    private(set) var repeaters: [Contact] = []
    private(set) var roomServers: [Contact] = []
    private(set) var otherNodes: [Contact] = []
    private(set) var isLoading = false
    private(set) var lastError: String?

    @ObservationIgnored private weak var connectionVM: ConnectionViewModel?
    @ObservationIgnored private let client: CompanionClient?

    init(connectionVM: ConnectionViewModel) {
        self.connectionVM = connectionVM
        self.client = connectionVM.companionClient
    }

    /// Fetch all contacts and categorize by advert type.
    func refresh() async {
        guard let client else {
            lastError = "Not connected."
            return
        }

        isLoading = true
        lastError = nil
        do {
            let result = try await client.getContacts()
            let all = result.contacts

            // Categorize by advert type.
            repeaters = all.filter { $0.advertType == .repeater }
            roomServers = all.filter { $0.advertType == .roomServer }
            otherNodes = all.filter { 
                $0.advertType != .repeater && 
                $0.advertType != .roomServer &&
                $0.advertType != AdvertType.none  // Exclude unknown/none types
            }

            isLoading = false
        } catch {
            isLoading = false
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