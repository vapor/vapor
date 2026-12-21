/// Capable of managing CRUD operations for `Session`s.
public protocol SessionDriver: Sendable {
    func createSession(
        _ data: SessionData
    ) async throws -> SessionID

    func readSession(
        _ sessionID: SessionID
    ) async throws -> SessionData?

    func updateSession(
        _ sessionID: SessionID,
        to data: SessionData
    ) async throws -> SessionID

    func deleteSession(
        _ sessionID: SessionID
    ) async throws
}
