# Design migration and Superhuman-style Mail/Calendar: ticket plan (2026-12-05)

Requested by Brody in the "Migrate every page to the new design" thread. Each line is one Luuna ticket in
project `daily-workspace`, repository `app`. Key = stable `--key`. Batch 1 is being built in the cloud thread.

## A. Main window: finish the Playground migration (batch 1 = A1–A11)
| Key | Title | Intent / acceptance |
| --- | --- | --- |
| dm-today-note-render | Render Today's note as a reading view | Today's note card renders the daily note's Markdown (headings, lists, checkboxes as text, code, links) in the Playground type scale instead of raw/plain lines; path shown under it; never loads images/embeds. |
| dm-toolbar-match | Make the top bar match the Playground mockup | Quiet grey screen title left, centred "Go to… ⌘K" pill, Ask AI + Capture grouped right, on the page's lavender ground instead of system glass. |
| dm-today-playroom | Colourful Today tiles (Playroom palette) | Today gains Playroom-style coloured tiles (cobalt daily-note hero, calendar mini-month, peach Projects list, yellow Open Loops, lilac Mail) while keeping Playground outlines and hard shadows; counts from adapters only. |
| dm-sidebar-debug | Debug log in the sidebar | A "Debug log" row pinned beside Settings opens Help › Debug Log (⌥⌘L). |
| dm-sidebar-brand | Option to hide the sidebar logo | The "Daily Workspace" brand row is hidden by default; Settings › General › "Show app name in sidebar" brings it back. |
| dm-settings-dialog | Settings as a floating dialog | Settings opens as a floating sheet over the current screen (⌘, or the sidebar row), not a page that replaces the screen. Esc closes. |
| dm-projects-switcher | Project switcher that matches the theme | Projects list becomes coloured project chips/cards (Playroom), each with its own tile colour; filter field kept. |
| dm-board-lanes | Colourful board lanes | Board lanes get coloured headers/fills per stage (Playroom), white ticket cards on top; stages still only from the runtime. |
| dm-expertise | Rethink the Expertise tab | Expertise records as Playground cards grouped by domain with type chips (convention/pattern/failure/decision…), coloured domain headers, search. |
| dm-prompts | Rethink the Prompts tab | Prompts as cards with name, version, emitted targets, digest chip; selection opens a preview card. |
| dm-roots | Rethink the Roots tab | Intent and proposals as Playground cards with status chips and coloured section headers. |
| dm-notes | Migrate Notes to Playground | Browser, editor and backlinks use Playground cards and type; reading view like Folio. |
| dm-assistant | Migrate Assistant to Playground | Transcript, composer, rail and Changes sheet on Playground tokens. |
| dm-feed | Migrate Feed to Playground | Feed cards, sources and catch-up on Playground tokens. |
| dm-calendar-page | Polish Calendar to Playground | Week grid, mini month and day list match the mockup in light and dark. |
| dm-mail-page | Migrate Mail page to Playground | Mail list on Playground cards (pre-work for the Superhuman flow below). |
| dm-reminders | Migrate Reminders and Open Loops lists | Consistent Playground rows, checkboxes and chips. |
| dm-debuglog | Migrate the Debug Log window | Severity/category/search bar, aligned timestamp columns (Relay lookbook page). |
| dm-onboarding | Migrate onboarding to Playground | |
| dm-audit | Audit every screen and sheet for the old look | Snapshot every screen and sheet light/dark; list and fix anything still on old tokens. |

## B. Quick Panel
| dm-qp-note-modes | Themed note popup for each note kind | Fleeting, Today's note, ticket and other note kinds each get a styled header, colour and hints instead of the blank editor. |
| dm-qp-workspace | Workspace page: ⌘↵ opens Kitty, ↵ opens a dev-insights page | Verify the Return page (branch, changes, 14-day commits, agent share) and add "Start agent session" (Claude Code / Codex) plus useful dev metrics. |
| dm-qp-zoom | Per-panel zoom | ⌘+/⌘-/⌘0 zoom the focused panel only; persisted per panel. Verify and fill gaps. |
| dm-qp-ai-palette | Raycast-style AI command popup | ⌘K actions in AI chats (prev/next chat, zoom, delete…) fully keyboard-driven; ⇧⌘M opens a model picker listing models from the configured API. |

## C. Existing ticket follow-ups
| dm-review-tickets | Review and correct all daily-workspace tickets | |
| dm-verify-qp-four | Verify the four Quick Panel tickets (search on ?, centred rows, menu icons, Rex section) | Shipped in PR #2; close if verified on the Mac. |
| dm-hands-on-checks | Run the remaining hands-on checks | TESTING.md was removed 2026-12-04; read it with `git show 6ee7615:docs/TESTING.md`. |
| dm-qap-rollback | Find the QAP/QAM rollback bundles before retiring QAP | |
| dm-signing-decision | Decide on ad-hoc signing (Calendar permission resets on reinstall) | Owner decision. |
| dm-notes-folder | Decide on the untracked daily-workspace/ notes folder | Owner decision. |

## D. Mail, Superhuman-style flow (functional, not visual)
| mail-decision-writes | Decide which Mail actions may write | Owner decision: today Mail is read-only (2026-11-26). Archive, mark read, snooze, reply and send all write. Pick the source (Apple Mail via scripting vs Gmail API) and which actions are allowed. Blocks M3+. |
| mail-source-threads | Read full threads, not only flagged/unread | Adapter returns threads with messages, participants, labels; keeps source states distinct; 100-row cap reconsidered. |
| mail-split-inbox | Split inbox | Configurable splits (Important, Calendar, News, Other, per-sender/label rules); counts per split; Tab/⇧Tab moves between splits. |
| mail-keyboard-triage | Keyboard-first triage | j/k move, Enter/o open, e done, h remind, u unread, s star, # trash, z undo, / search, ⌘K command palette; every action shows a toast with Undo. |
| mail-reading-pane | Conversation view | Thread reading pane with collapsed older messages, attachments list, n/p next/previous message. |
| mail-compose | Compose, reply, forward | c compose, r reply, a reply all, f forward; Markdown-ish editor; undo send window; send later (⌘⇧L). |
| mail-ai-drafts | AI instant reply and write-with-AI | Draft suggestions from the thread (Assistant, review before send, never auto-send). |
| mail-reminders | Remind me / follow-up | h snoozes a thread to a time; "remind if no reply" brings it back; reminders live in app-owned state. |
| mail-summaries | One-line AI summaries | Summary above each thread; cached; text never logged. |
| mail-search | Search with operators | from:, to:, has:attachment, is:unread, before:/after:. |
| mail-contact-panel | Contact side panel | Sender details, recent threads, linked notes/projects/meetings. |
| mail-inbox-zero | Inbox zero state and stats | Done-for-now view with counts; no green "reward" (meaning rules). |

## E. Calendar, Superhuman-style flow
| cal-decision-writes | Decide which Calendar actions may write | Owner decision: create/move/RSVP write to EventKit/Google. Blocks C3+. |
| cal-keyboard | Keyboard navigation | j/k or arrows move days, t today, d/w/m views, Enter opens an event, ⌘K palette. |
| cal-next-meeting | Next meeting and join | Countdown to next meeting in the toolbar; ⌘J joins its video link. |
| cal-event-panel | Event detail panel | Side panel with attendees, RSVP status, notes link, join button. |
| cal-quick-create | Natural-language create | "Lunch with Sam tomorrow 12" creates an event after confirmation. |
| cal-availability | Share availability | Pick free slots and copy them as text into a mail reply. |
| cal-mail-invites | Invites inside Mail | Calendar invites in a thread show RSVP buttons and the day's agenda. |
