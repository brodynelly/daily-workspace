import Foundation

/// One row of a Quick Panel list. `group` names the row's source (Agents, Files, Projects); `section` optionally
/// files it under a directory subheading inside that source.
struct QuickPanelDataRow: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    /// The row's one quiet subtitle. Mutable so a grouped list can tell apart rows that would read the same.
    var detail: String
    let group: String
    var badge = ""
    var musicArtist = ""
    var musicAlbum = ""
    var nativeRunID: String?
    var status = ""
    var keys = ""
    /// The directory a row belongs to, when it has one (agent cwd, Kitty session path).
    var path = ""
    var keywords = ""
    var keyNames: [String] = []
    var action: QuickPanelDataAction?
    var alternate: QuickPanelDataAction?
    var remove: QuickPanelDataAction?
    /// The directory subheading the row is listed under inside `group`: a repository name for an agent session
    /// (`daily-workspace`), a short folder path for a file or project (`~/github/misc`). Empty for a flat source.
    /// It never replaces `group`, which code still compares (`group == "Agents"`).
    var section = ""
    /// Quiet context beside the subheading: the directory's short parent path (`~/github/misc`), when the subheading
    /// is only a name.
    var sectionDetail = ""

    /// The subheading as one path (`~/github/misc/daily-workspace`), for help text and VoiceOver.
    var sectionPath: String {
        sectionDetail.isEmpty ? section : (sectionDetail as NSString).appendingPathComponent(section)
    }

    static func unavailable(_ group: String, _ reason: String) -> Self {
        .init(id: "unavailable:\(group)", title: "\(group) unavailable", detail: reason, group: group)
    }
}

extension Array where Element == QuickPanelDataRow {
    /// The rows with each subheading's rows next to each other: subheadings in the order of their first row, rows in
    /// their source order inside one. Files keep Kitty's order and projects zoxide's ranking this way.
    func groupedBySection() -> [QuickPanelDataRow] {
        var order: [[String]] = []
        var groups: [[String]: [QuickPanelDataRow]] = [:]
        for row in self {
            let key = [row.section, row.sectionDetail]
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(row)
        }
        return order.flatMap { groups[$0] ?? [] }
    }
}
