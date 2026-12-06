import Foundation

extension AppModel {
    /// Lets Open Loops read the connected Gmail account, and rereads Gmail when the account changes.
    static func connect(_ gmail: GmailAccount, to openLoops: OpenLoopsStore) {
        openLoops.gmailRead = { await gmail.readLoops() }
        gmail.onChange = { Task { await openLoops.refreshGmail() } }
    }
}
