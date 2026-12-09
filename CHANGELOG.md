# Changelog

Notable user-facing changes to Agent Monitor. Newest first.

## v3.1.1 — 2026-12-09

- **"Needs you" now really clears when you answer.** The 3.1.0 check looked for
  the allowed command in the session's terminal, but Claude starts commands
  with no terminal attached, so it never matched and the pill stayed until the
  command finished (up to two minutes on long commands). The app now finds the
  command through the session's own Claude process. Tools that are not shell
  commands still clear when they finish.

## v3.1.0 — 2026-12-04

- **Bubbles are ranked by state.** Agents that need you are on top, then the
  running ones, then quiet ones; the folded window pills (windows whose agents
  are idle) are always at the bottom. `⌥` numbers follow the order.
- **Window names no longer disappear by themselves.** A name was dropped the
  moment one listing from Ghostty lacked the window: when Ghostty renumbered
  it, or was closed for a moment. A name now follows its window to a new id
  and is forgotten only after the window has been gone for 10 minutes.
- **"Needs you" clears when you answer.** After a permission prompt was
  answered at the terminal, a session kept showing "permission required" until
  the command finished. The app now sees the allowed command start.
- **Bundled comms is now v0.2.6** (v0.2.5 added sending files between agents): a permission prompt can be answered on the
  phone and at the terminal at the same time (the phone is asked when you are
  away, or after a moment when the session's tab is not in front, and stays
  silent while you look at it), and the comms service no longer runs at low
  priority, which made every comms call slow on a busy Mac.
- **Subagents show on their parent again.** An agent pill carries a small
  count of its subagents that are working. A session that has gone quiet while
  its subagents work is no longer folded into its window's pill or hidden: it
  shows as its own quiet pill with the count, and folds back when they finish.
- **Bubbles sit in their corner again.** In a bottom corner the pills hung
  higher and higher as sessions came and went: the overlay kept the height of
  the tallest stack it had ever shown. It now shrinks with the stack.
- **A named window whose agents are all inactive leaves the bubbles**, like an
  inactive agent of an unnamed window, and returns when one of them wakes.
  **Settings → Bubbles → Keep named windows when quiet** is now off by default;
  turn it on to keep the dimmed pill (and stable `⌥` numbers).
- **The app no longer overloads the comms node.** It asked the node for its
  status, agents and sessions on every event, and the node announces every
  message it moves: on a busy machine that was non-stop, and comms calls from
  every session took seconds or timed out. Message events now only reload the
  message list while the Comms screen shows it; other events refresh at most
  once every two seconds.

## v3.0.0 — 2026-11-28

The redesign: bubbles grouped by Ghostty window, a roster of roles with cards built from each role's own files, a tiles view, simplified Stats, a read-only Comms screen, new Settings, a new icon, DM Sans, and no AI calls.

- **The app is set in DM Sans**, the same typeface as the Monitor phone app. The
  font is bundled (SIL Open Font License) and registered for the app only;
  identities, paths, commands and shortcuts stay monospaced.

- **New main window: the roster.** A top bar with **Agents / Stats / Comms** and
  Settings replaces the old header (its count badge, bubbles toggle and reload
  button are gone; `⌥⌘B` and Settings still toggle the bubbles). The Agents
  screen lists everyone on the left, grouped by Ghostty window (default), by
  state or by folder, with a banner when someone is waiting on you. Named
  windows have a rename pencil; each unnamed window has "Name this window",
  which turns the heading into a field (Return saves, Esc cancels).
- **Standing roles and passing workers.** A session attached to a persistent
  comms identity is a standing role; any other session is a worker (named by
  its comms alias, else its folder). A persistent identity with nothing attached
  shows as an empty role, with "Retire this role" on its card (asks first, then
  runs `comms retire <alias>`). Standing roles quiet for 30 minutes fold into
  one line per window; click it to expand.
- **Role card.** Selecting a line shows what it is doing now (Claude Code's own
  recap when the transcript has one, otherwise your last prompt, labelled as
  such; the pending command while it needs you), who it is (first paragraph of
  the folder's `CLAUDE.md` / `AGENTS.md`), today's state changes, and its ledger:
  the first `##` section and the last lines of `LEDGER.md` (or the first
  `*ledger*.md`). "Choose file…" points a role at another file; "Open file"
  opens it. Files are read and watched only while their card is on screen.
  Nothing is summarized by a model.
- **Tiles view.** "View: List | Tiles" on the Agents top bar (remembered). One
  tab per named window, with a dot when someone in it needs you, plus "Other
  windows" for everyone else; three tiles across and two rows in view at the
  default size. A tile shows state, folder, the recap or last prompt, the
  pending command, and for a role the top of its ledger and its last log line.
  Order by tab order (default), status, or "My order": drag tiles by their grip;
  the order is kept per window.
- **The main window opens at 1280×860** instead of nearly full screen, and its
  durations run on the same shared clock as the bubbles (no per-row timers).
- **Removed from the main window:** the two-column list, the per-row model name
  and Codex usage figures (usage stays in the bubble tooltip and in Stats).
- **New bubbles: dark pills grouped by Ghostty window.** Right-click a bubble →
  "Name this window…" to name the Ghostty window its tab is in. A named window
  folds into one pill (number, name, one dot per agent); an agent that is
  running or needs you steps out as its own pill above it, and a pill that
  needs you says what it wants on a second line. When all of a named window's
  agents go inactive the pill stays, dimmed (**Settings → Bubbles → Keep named
  windows when quiet**, on by default). A name lasts as long as its Ghostty
  window. Agents of unnamed windows still show one bubble each.
- **`⌥1`–`⌥9` follow the pills, top to bottom.** On an agent pill it jumps to
  that tab as before; on a folded window pill it brings that Ghostty window
  forward on its first tab. Clicking does the same; `` ⌥` `` cycles.
- **Right-click menus on bubbles**: "Go to its tab", "Name this agent…", "Name
  this window…", "Hide until it runs again" (the agent returns the next time it
  starts a run or needs you); on a window pill, "Rename this window…" and
  "Remove the name".
- **Bubbles hide while the Agent Monitor window has focus** and return when you
  click away. The jump shortcuts keep working.
- **The overlay is lighter.** The panel is now only as large as the pills
  instead of the whole screen, so the global mouse-move monitor is gone; the
  running pulse and the one-second timer on every bubble are gone too (one
  shared clock, each second only while something is running).
- **Changed in the bubbles:** the Claude/Codex edge stripes, the Cursor dashed
  ring, the comms antenna and the subagent count badge are removed (the source
  is in the tooltip; subagents ride with their parent). Default bubble size is
  100% instead of 108%. An API error shows as "needs you".
- **Snapshot mode for checking the look:** `AgentMonitor --snapshots <dir>`
  renders the bubbles, the roster and the role cards to PNG from sample data and exits,
  without reading the log, touching Ghostty or showing a window.

- **Removed: AI summaries, the workspace, AI titles/tags and push-to-phone.** The
  housekeeping summary agent, the workspace (agent sidebar + report panes), AI
  session titles, AI live-status labels, the ✨ AI tag button and the "Push to
  phone" setting are gone, along with the Settings sections **AI**, **Interface**
  and **Housekeeping**. The app no longer calls any model. The two-column live
  list (formerly "Classic view") is the only main-window view; rows show the
  session's task text. Manual names/tags, macOS banners and sound alerts stay.
  Phone pushes are handled outside the app now.
- **Bundled comms is now v0.2.4** (expired messages are pruned, the outgoing queue
  check is cheap, the installer keeps porter on). v0.2.2 added porter: agent state shared with
  the owner's phone (Monitor app), notifications and questions, phone approvals.
  Enable per machine with `comms porter setup --approver <phone>` and
  `comms porter install-hooks`; off by default.
- **Subagents no longer vanish while they work.** Their rows follow their own
  transcript, Claude's internal no-start helper stops are ignored, and a parent
  stays visible while any subagent is live.
- **New app icon and mark** — three hexagons touching edge to edge, each a different
  orange (`#F2560B`, `#C24209`, `#8F3007`), split by a thin seam, on a near-black
  rounded square. The top bar shows the same mark without the tile. It replaces the
  two-white-outlines-and-one-orange icon (kept as `assets/icon-previous.png`).
  `assets/icon.png` is now drawn by the app itself: `AgentMonitor --render-icon <path>`.
  Run `./update.sh main` to pick it up.
- **Live session summaries are now opt-in.** The housekeeping summary agent is off
  for new installs, so a fresh install spends nothing on summaries until you enable
  **Settings → Housekeeping → Keep live session summaries**. Existing installs that
  already stored a choice (`agentMonitor.housekeepingEnabled`) keep it.
- README reorganised for first-time readers: requirements, what the installer
  changes and how to undo each item, cost & privacy, then usage and internals.
- `uninstall.sh` now prints how to remove the comms node, its launchd service, CLI,
  skills and shell alias, which it deliberately leaves installed.

## Bubbles, jump-to-session, tags and notifications

- **Floating bubbles overlay** (`⌥⌘B`) — ambient, click-through, always-on-top view
  that floats over fullscreen apps, one colored bubble per session.
- **Jump to a session** (`⌥1`–`⌥9`, `` ⌥` ``) — focus the exact Ghostty tab running
  an agent *(Ghostty only)*.
- **Custom + AI-generated tags** — name any agent freeform, or let Haiku tag it.
- **Native macOS notification banners** on needs-attention / turn-end.

See [docs/features-and-setup.md](docs/features-and-setup.md) for the full feature map,
portability tiers (what works without Ghostty) and the setup wizard.

## v2 — live session summaries + workspace

Agent Monitor does more than show *that* sessions are running — it keeps a **live,
self-updating report** of what each one is *doing*, in an IDE-style workspace.

- **Workspace UI** — the main window is a collapsible **right sidebar** (the full
  agent list) plus a **tiling pane area**. Click an agent to open its report; drag one
  into the panes to split (up to 4, then scroll). Opens near-fullscreen.
- **Housekeeping agent** — a side-car that folds each session's new activity into a
  per-session report on a budget (only on the assistant's answer, a long-turn heartbeat,
  a permission prompt, or a manual refresh — never on a bare user message). It reuses the
  transcripts the app already reads; **no new hooks**. Only the new transcript delta is
  sent each fold, and concurrent triggers are coalesced per session.
- **Three-level report** — a sticky PR-style **title**, a live phase **subtitle**, and a
  cumulative **markdown summary** (bulleted, timely-first), plus collapsible ledgers:
  features · fixes · decisions · sources · projects.
- **Reading controls** — Markdown rendering, adjustable report font (`⌘=` / `⌘−`, `⌘0`
  to reset), collapsible sections (collapsed by default).
- **Backends** — `claude -p` or `codex exec` on the logged-in subscription, or the
  metered Haiku API with an API key. `auto` prefers a key when present, then Claude,
  then Codex.
- **Settings** — UserDefaults keys
  `agentMonitor.housekeeping{Enabled,Provider,HeartbeatSec,MarkdownDir}`,
  `agentMonitor.classicView`, `agentMonitor.reportFontScale`.
- **Design doc:** `docs/housekeeping-agent.md` (deleted when the feature was removed).

### Upgrading from the classic version

It's a drop-in upgrade — **rebuild and you're done:**

- **Existing activity hooks keep working.** `./build.sh` also bundles the pinned
  comms release. The download is public and checksum-verified; the
  finished app needs no GitHub credentials.
- **No new hard requirements.** The summary agent uses an already logged-in `claude`
  or `codex` CLI. Claude is preferred when both exist; Codex is a fully independent
  fallback. An Anthropic API key file remains an optional metered Haiku route.
- **Summaries are opt-in** (since the change above). Enable them in Settings →
  Housekeeping; every monitored session then gets folded, which uses your selected
  local agent subscription or API key. It is incremental, but it is real usage.
  Installs from before that change that never touched the toggle stored no choice,
  so they also start with summaries off.
- **Want the old experience? Use Classic view.** A toggle in the header (and
  Settings → Interface) switches back to the original two-column live list **and turns the
  summary agent fully off** — no folds, no token use.
- **Where things live:** summaries persist as JSON in `~/.claude/agent-monitor-summaries/`
  (created automatically). Optionally export a markdown copy to a folder you choose
  (e.g. an Obsidian vault) in Settings.
