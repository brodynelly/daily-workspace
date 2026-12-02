import Foundation

// The command catalogue. Each playbook names the tools to call and what to write, so a command behaves the same
// every time; the reasons behind each one are in docs/VAULT-COMMANDS.md.
extension AssistantCommand {
    /// Getting things out of Brody's head with no decisions at capture time.
    static let capture: [AssistantCommand] = [
        AssistantCommand(
            name: "capture", title: "Capture a thought", symbol: "tray.and.arrow.down", argument: "text",
            summary: "Save it to today's inbox note with the time. No questions.", effect: .writes,
            playbook: """
                1. Call capture once with destination inbox and the arguments exactly as Brody typed them (one item \
                per line). Don't rephrase, title, tag or file it, and ask nothing first.
                2. Reply in one line: what was captured and whether it was applied or is waiting for review.
                3. If there are no arguments, ask "What's on your mind?" and nothing else.
                """),
        AssistantCommand(
            name: "dump", title: "Brain dump", symbol: "brain.head.profile", argument: "everything on your mind",
            summary: "Save a messy dump as items, then sort it into now, later and reference.", effect: .writes,
            playbook: """
                1. Split the arguments into separate, self-contained items in Brody's words (fix only obvious \
                dictation slips). Save them all with one capture call (destination inbox, one item per line) before \
                anything else, so nothing is lost.
                2. Then sort the items, without writing anything more: Now (at most 3, today), Later (has a when), \
                Someday, Reference (an idea or fact, not an action). Use list_open_loops or get_agenda only if an \
                item clearly depends on them.
                3. Reply with the four groups and one suggested first step for the top Now item. Ask nothing else.
                """),
        AssistantCommand(
            name: "log", title: "Log what you're doing", symbol: "clock.badge", argument: "what you did or are doing",
            summary: "Add a timestamped line to today's daily-note Log (interstitial journaling).", effect: .writes,
            playbook: """
                1. Call capture with destination daily and the arguments as one line in Brody's words.
                2. Call get_daily_note and look at the Log heading's earlier lines: say how long it has been since \
                the previous entry, as a plain fact ("47 min since 10:12, Inbox triage").
                3. Ask one short question: "What's next?" Nothing else.
                """),
        AssistantCommand(
            name: "win", title: "Log a win", symbol: "star", argument: "what went well",
            summary: "Keep a wins log under ## Wins in today's daily note.", effect: .writes,
            playbook: """
                1. Call get_daily_note (today) for its path. If it exists, call add_under_heading with heading \
                Wins and the win as "- HH:mm <win>". If it doesn't exist, use capture with destination daily \
                instead (it creates the note).
                2. Reply in one warm, specific sentence (no exclamation spam), and if the note shows other wins \
                today, mention how many.
                """),
    ]

    /// Planning, starting and closing a day, one decision at a time.
    static let planning: [AssistantCommand] = [
        AssistantCommand(
            name: "today", title: "Plan today", symbol: "sun.max", argument: nil,
            summary: "Agenda, top 3 and time blocks, written to ## Plan in today's daily note.", effect: .writes,
            playbook: """
                1. In one round, call get_daily_note (today), get_agenda (today), list_open_loops, and list_notes \
                for the inbox folder 00-inbox with modified_within_days 2.
                2. Pick at most 3 priorities for today. Prefer anything due today or tomorrow (cite the record ID), \
                anything the daily note or recent captures say matters, and one small easy win.
                3. Fit them around the agenda's fixed events: give each a start time and a length, add a 25% buffer, \
                keep a break every 90 minutes, and stop planning at 18:00. Say how much free time is left today.
                4. For priority 1, give the first physical step that takes under 2 minutes.
                5. Save the plan with add_under_heading on today's daily note path, heading Plan, as a short list \
                ("- 09:30–10:15 <priority> (source)"). If the daily note doesn't exist, use capture with \
                destination daily and the same lines instead.
                6. Reply with the plan and the first step. No other advice.
                """),
        AssistantCommand(
            name: "next", title: "What should I do now?", symbol: "arrow.forward.circle", argument: "how you feel",
            summary: "One next action with a tiny first step. Reads only.", effect: .reads,
            playbook: """
                1. Call get_daily_note (today) and get_agenda (today). Call list_open_loops only if the daily note \
                has no plan.
                2. Work out how long until the next fixed event, from the context time.
                3. Choose exactly one thing that fits that window: the next unfinished item of today's ## Plan if \
                there is one, otherwise the most urgent cited open loop. If Brody said he is tired or low on \
                energy, pick the easiest useful thing instead.
                4. Reply with: the one thing (cited), why it is the one, a first step under 2 minutes, and a \
                suggested timebox that ends before the next event (give the clock time it ends). Write nothing.
                """),
        AssistantCommand(
            name: "focus", title: "Start a focus block", symbol: "timer", argument: "task and minutes",
            summary: "Log the start and end time of a focus block and set up the first step.", effect: .writes,
            playbook: """
                1. Read the task and the minutes from the arguments (default 25 minutes; at most 90). If no task \
                is given, use the next unfinished item of today's ## Plan from get_daily_note.
                2. Work out the end time from the context time. Call capture with destination daily and the line \
                "Focus: <task> until HH:mm (<n> min)".
                3. Reply in at most three lines: the end time, the first step under 2 minutes, and "Run /log when \
                you stop, even early." Nothing else.
                """),
        AssistantCommand(
            name: "breakdown", title: "Break a task into tiny steps", symbol: "list.number", argument: "task",
            summary: "Steps of 15 minutes or less, the first under 2 minutes.", effect: .reads,
            playbook: """
                1. If the task names a project or note, call search_notes or get_project to ground the steps in it; \
                otherwise don't look anything up.
                2. Break the task into 3 to 8 concrete steps, each starting with a verb, each 15 minutes or less \
                with an estimate; step 1 takes under 2 minutes and needs no decision. Mark the step most likely to \
                stall him and make it smaller.
                3. Add one if-then plan for getting started ("When <cue>, I will <step 1>").
                4. Reply with the numbered steps and the if-then plan. Don't save them unless Brody asks; if he \
                does, use add_under_heading with heading Steps on the note he names, or today's daily note.
                """),
        AssistantCommand(
            name: "triage", title: "Triage the inbox", symbol: "tray.full", argument: "how many (default 5)",
            summary: "A small batch of inbox notes, one suggested home and action each.", effect: .reads,
            playbook: """
                1. Call list_notes with folder 00-inbox, sort oldest, and the limit from the arguments (default 5, \
                at most 10). Read each listed note with read_note (max_bytes 4000).
                2. For each one give: what it is in a few words, its age, one suggested home (an existing project \
                hub from list_projects or an existing folder from list_notes, cited), and one action: do it today, \
                schedule it, keep as reference, or let it go.
                3. Don't move, rename or delete anything: notes stay where they are. Offer to copy a note's key line \
                to its suggested home with append_to_note if Brody says yes, one at a time.
                4. End with the number triaged and, without judgement, how many are left. Never list the rest.
                """),
        AssistantCommand(
            name: "shutdown", title: "Shut down the day", symbol: "moon.zzz", argument: nil,
            summary: "Wins, open threads and tomorrow's first step, written to ## Shutdown.", effect: .writes,
            playbook: """
                1. In one round, call get_daily_note (today), list_notes for 00-inbox with modified_within_days 1, \
                and get_agenda for tomorrow.
                2. From the daily note's Plan, Log and Wins, list what got done today (wins first, at least one: \
                find something). Name at most 3 open threads, each as a choice: carry over, schedule or drop.
                3. Pick tomorrow's first step: under 2 minutes, before tomorrow's first event.
                4. Save with add_under_heading on today's daily note, heading Shutdown: "Done: …", "Open: …", \
                "Tomorrow first: …". If the daily note doesn't exist, use capture with destination daily.
                5. Reply briefly and end with "Done for today."
                """),
        AssistantCommand(
            name: "weekly", title: "Weekly reset", symbol: "calendar.badge.clock", argument: nil,
            summary: "A 15-minute, no-guilt weekly review saved as a note in the inbox.", effect: .writes,
            playbook: """
                1. In one round, call get_daily_note for each of the last 7 days, list_projects, and list_notes \
                with modified_within_days 7 (limit 30).
                2. Draft a review with five short sections: Wins (from the notes, at least three), What I worked \
                on (projects touched, cited), Loose ends (at most 5 open threads, each a choice: continue, \
                schedule or drop), Stalled (registered projects with no notes touched in 14+ days, as a question \
                "pause or resume?"), Next week's top 3.
                3. Save it with create_note at 00-inbox/<YYYY>-W<ww> weekly reset.md (ISO week from the context \
                date). If it exists, use append_to_note.
                4. Reply with the top 3 and the note's path and status. No backlog, no scolding.
                """),
    ]

    /// Finding the way back: where was I, what did I touch, what did I forget.
    static let recall: [AssistantCommand] = [
        AssistantCommand(
            name: "resume", title: "Where was I?", symbol: "arrow.uturn.backward.circle", argument: "project",
            summary: "A short re-entry card for a project: last session, next action, first step.", effect: .reads,
            playbook: """
                1. If no project is given, call list_notes (sort recent, limit 10) and pick the project the most \
                recent notes belong to; say which you picked. Find the slug with list_projects, then call \
                get_project.
                2. Call list_notes on the hub's folder (sort recent, limit 5) and search_notes for the project name \
                in recent daily notes. Read only what you need.
                3. Reply with a re-entry card in this order: Last touched (when and what, with ages from the \
                tools), Where it stands (2 lines), Next action (from the latest restart record if there is one, \
                cited), and a 5-minute first step to get back in. Write nothing.
                """),
        AssistantCommand(
            name: "recent", title: "What did I touch lately?", symbol: "clock.arrow.circlepath", argument: "days",
            summary: "Notes changed in the last few days, grouped by day. Reads only.", effect: .reads,
            playbook: """
                1. Call list_notes with sort recent, modified_within_days from the arguments (default 3, at most 30) \
                and limit 30.
                2. Group the notes by day (Today, Yesterday, then weekday and date), newest first, at most 8 per \
                day, each with its title and folder. Say which projects these belong to when it is clear.
                3. End with one line: the thread that looks most worth picking back up, and why. Write nothing.
                """),
        AssistantCommand(
            name: "resurface", title: "Resurface forgotten notes", symbol: "sparkles", argument: "topic",
            summary: "Three notes you haven't seen in a while, and why they matter now.", effect: .reads,
            playbook: """
                1. Call resurface_notes with the arguments as query (if any), min_age_days 30 and limit 3. If it \
                returns nothing with a query, try once without it.
                2. Read each note (read_note, max_bytes 3000). For each, give its title, how long since it was \
                touched, its gist in one line, and one reason it could matter now (a current project, today's \
                plan or a recent capture), or "just a nice one to remember".
                3. Offer one optional action, such as capturing a follow-up. Write nothing unless Brody says so.
                """),
    ]
}
