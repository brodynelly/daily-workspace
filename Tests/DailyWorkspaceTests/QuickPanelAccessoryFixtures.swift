import Foundation

@testable import DailyWorkspace

/// In-memory transport: no Music automation or filesystem fixture dependencies.
struct QuickPanelAccessoryMusicTransport: QuickPanelMusicTransport {
    func call(_ arguments: [String]) async throws -> Data {
        switch arguments.first {
        case "library":
            return Data(
                #"{"playlists":[{"id":"list","name":"Library","tracks":[["a","First","Artist","Album",100],["b","Second","Artist","Album",100]]}]}"#
                    .utf8)
        case "status":
            return Data(
                #"{"state":"playing","volume":50,"position":20,"track":{"id":"a","name":"First","artist":"Artist","album":"Album","duration":100}}"#
                    .utf8)
        default:
            throw QuickPanelCommandError.ioFailed
        }
    }
}
