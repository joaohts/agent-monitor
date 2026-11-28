# Agent Monitor

A native macOS floating window that shows live status of every running coding-agent session across your machine — **Claude Code, Codex, and Cursor**, side by side in one list. Status, runtime, and each session's task text. Claude Code and Codex are driven by hooks writing JSON-line events; Cursor is read live from its local SQLite store (no hooks needed). Each row is tagged with its source.

Built with native SwiftUI and a small comms integration module (no Xcode project or Swift Package Manager). The app bundles a pinned standalone comms node release; the node runs independently under the user's service supervisor.

New in this version and upgrade notes: see **[CHANGELOG.md](CHANGELOG.md)**.

## What it does

- **Always-on-top floating window** that lists every Claude Code, Codex, and Cursor session you have open, each tagged with its source
- Live status per session: `running`, `away`, `needs attention`, `idle`, `inactive`
- Per-turn runtime timer that ticks while running and freezes on stop
- Each line says what the session is doing: Claude Code's own recap when the transcript has one, otherwise your last prompt (no model is called)
- Sound alerts when a session needs your attention or finishes
- **Stats overlay** with daily / weekly / monthly / all-time tabs: sessions, steps, time totals, per-step averages, concurrency duration, top-3 projects, hour-of-day histogram
- **Roster** in the main window: everyone grouped by Ghostty window, state or folder, with a role card for the selected line (what it is doing, who it is, today's state changes, its ledger)
- **Standing roles** from comms: a persistent comms identity is a role, any other session a passing worker; a role with nobody attached still shows, and can be retired from its card
- **Floating bubbles overlay** (`⌥⌘B`): an ambient, always-on-top stack of pills that floats over fullscreen apps — one pill per named Ghostty window, plus one per agent that is running or needs you
- **Jump to a session** (`⌥1`–`⌥9`, `` ⌥` ``): focus the exact Ghostty tab running an agent, from anywhere *(Ghostty only)*
- **Custom tags**: name any agent freeform (`tag · project #N`)
- **Native macOS notification banners** (optional) on needs-attention / turn-end

See **[docs/features-and-setup.md](docs/features-and-setup.md)** for details on these and how they degrade without Ghostty.

All Claude Code state lives in `~/.claude/agents.jsonl`. Claude Code hooks append events; the app reads and renders. State transitions that aren't fired by hooks (`.away`, `.inactive`, post-permission resume) are detected by transcript-mtime polling and persisted as synthetic events so the log captures the full timeline.

---

## Requirements

- macOS 13+ on Apple Silicon or Intel
- Xcode Command Line Tools (`swiftc`) — `xcode-select --install`. Full Xcode is not needed.
- `jq` — `brew install jq`
- `python3` — used for release checksum verification and the per-user comms service install
- At least one agent CLI: `claude` (Claude Code) or `codex`
- Source builds need network access to download the pinned public comms release, or
  `COMMS_RELEASE_DIR=/path/to/verified-release-files`

Cursor needs nothing extra: if it is installed, its sessions appear automatically.

---

## Quick install

```bash
git clone https://github.com/joaohts/agent-monitor.git
cd agent-monitor
./install.sh
```

The installer:
- Verifies prereqs (`swiftc`, `jq`, `python3`, and at least one of `claude` / `codex`) and prints install hints if anything required is missing
- **Sets up a stable self-signed code-signing identity** (a dedicated keychain it owns — zero clicks, no login password) so macOS notification + Automation grants persist across rebuilds; idempotent, and `build.sh` falls back to ad-hoc if it's absent
- Builds `AgentMonitor.app` via `build.sh`, installs the bundled comms node, and launches the app
- Smoke-tests the hook script with sample input
- **Idempotent merge** of hook entries into `~/.claude/settings.json` via `jq`:
  - Existing hooks for other tools are preserved (added as additional matchers, not overwritten)
  - Re-running won't duplicate our entries (detects our hook path is already registered)
  - Backup of `settings.json` saved as `settings.json.bak.YYYYMMDD_HHMMSS` before any change
  - If `jq` produces invalid JSON, the original is left untouched and the script exits non-zero
- Registers the equivalent supported lifecycle hooks in `~/.codex/hooks.json`
  when Codex is installed, without requiring Claude or creating Claude configuration
- **Ghostty integration wizard** (only if Ghostty is installed): prompts to enable jump-to-tab + agent-monitor-owned tab titles, setting Claude's `CLAUDE_CODE_DISABLE_TERMINAL_TITLE=1` and/or Codex's `tui.terminal_title=[]` for the installed runtimes, then adding `shell-integration-features = no-title` to Ghostty (all with backups). Skips cleanly when Ghostty is absent.
- Symlinks the app into `~/Applications` so Spotlight finds it
- Prints next-step instructions for TCC prompts (Automation on first jump; Notifications when first enabled)

---

## What install changes

Every path the installer touches, and how each is undone. `./uninstall.sh` reverses
the rows marked **auto**; the rest are listed in its closing message.

| What | Path | Undo |
|---|---|---|
| Claude Code hooks (10 events, see [the hook script](#the-hook-script-agent-monitor-hooksh)) | `~/.claude/settings.json` (backup `settings.json.bak.*`) | **auto** — other tools' hooks preserved |
| Codex hooks (7 events), if Codex is installed | `~/.codex/hooks.json` (backup `hooks.json.bak.*`) | **auto** |
| App build | `AgentMonitor.app` in the repo | **auto** |
| Spotlight symlink | `~/Applications/AgentMonitor.app` | **auto** |
| Signing keychain + its password | `~/Library/Keychains/agent-monitor-signing.keychain-db`, `~/.config/agent-monitor/signing-keychain.pw` | **auto** |
| Event log, debug log, names, Ghostty map | `~/.claude/agents.jsonl`, `~/.claude/agent-monitor-debug.log`, `~/.claude/agent-monitor-names.json`, `~/.claude/agent-monitor-ghostty-map.json` | **auto** (kept with `--keep-data`) |
| Ghostty wizard *(opt-in, Ghostty only)* | `env.CLAUDE_CODE_DISABLE_TERMINAL_TITLE` in `~/.claude/settings.json`; `[tui] terminal_title = []` in `~/.codex/config.toml`; `shell-integration-features = no-title` in `~/.config/ghostty/config` | manual — remove the lines, or restore the `.bak.*` copies next to each file |
| Comms CLI | `~/.local/bin/comms` (`comms-v1` when a legacy `comms` exists) | manual — `rm ~/.local/bin/comms` |
| Comms node service | `~/Library/LaunchAgents/com.joaohts.comms.plist` | manual — `launchctl bootout gui/$(id -u)/com.joaohts.comms`, then delete the plist |
| Comms identity, keys and messages | `~/.local/share/comms/` | manual — deleting it loses this machine's identity permanently |
| Comms install metadata | `~/.config/agent-monitor/comms-install.json` | manual — `rm` |
| `open-comms` skills | `~/.claude/skills/open-comms/`, `~/.codex/skills/open-comms/` (`open-comms-v1` when one already existed; a replaced custom skill is backed up under `~/.local/state/comms/skill-backups/`) | manual — `rm -rf` the skill directories |
| `claude` shell alias (only if you have no `claude` alias/function already) | `# BEGIN/END COMMS CLAUDE ALIAS` block in `~/.zshrc` or `~/.bashrc` (backup `.zshrc.comms-backup-*`) | manual — delete the block |

At runtime the app also creates `~/.claude/agent-monitor-cursor-dismissed.json`; preferences live in
the `com.local.agentmonitor` UserDefaults domain (`defaults delete com.local.agentmonitor`).

---

## Cost & privacy

- **No model calls.** The app never calls a model and never spends tokens: it only reads
  local files and renders them.
- **What it reads:** Claude Code transcripts under `~/.claude/projects/`, Codex rollouts under
  `~/.codex/sessions/`, and Cursor's local SQLite store
  (`~/Library/Application Support/Cursor/User/globalStorage/state.vscdb`, read-only; disable in
  **Settings → Sources**). Transcript content stays on this machine.
- **Full Disk Access:** macOS may prompt the first time the app reads transcripts. Denying only
  leaves rows without task text, model and away detection.
- **Where results go:** nothing is sent to a server run by this project.

---

## Uninstall

```bash
./uninstall.sh             # full clean slate
./uninstall.sh --keep-data # preserve agents.jsonl + debug log
```

The default is a complete clean slate:
- Stops the running app
- Removes the `~/Applications/AgentMonitor.app` symlink
- Unregisters our hooks from `~/.claude/settings.json` and `~/.codex/hooks.json` (preserves other tools' hooks; saves a backup first)
- Deletes the `AgentMonitor.app` build artifact in the repo
- Deletes `~/.claude/agents.jsonl`, `~/.claude/agent-monitor-debug.log`, and the names / Ghostty-map files
- Removes the signing keychain and its password file

Not auto-handled (deliberately):
- **The comms node** — CLI, launchd service, identity/keys/history, `open-comms` skills and the
  `claude` shell alias keep running so agent communications aren't interrupted. The uninstaller
  prints the exact commands to remove them; see also [What install changes](#what-install-changes).
- **Ghostty wizard edits** — restore the `.bak.*` copies or remove the lines by hand
- **TCC permissions** (Full Disk Access etc) — revoke manually in System Settings → Privacy & Security
- **`settings.json.bak.*` backups** — kept as safety nets, rm them yourself
- **Preferences** in `com.local.agentmonitor`
- **The repo itself** — `rm -rf` or `git clean` manually

---

## Usage

After `./install.sh`, the app sits in your menu/dock and the floating window stays above other windows.

### Window behavior

- **Main window** is a regular, normal-level window — movable by background, standard traffic-light buttons, lives in its own Space like any app window.
- **Bubbles overlay** is the always-on-top one: a separate non-activating panel, only as large as its pills (`canJoinAllSpaces` + `fullScreenAuxiliary`, screen-saver level), that floats over other apps including fullscreen Spaces. Toggle it with `⌥⌘B` or in Settings. It hides while the main window has focus.
- **Spotlight-launchable** — installer symlinks `AgentMonitor.app` into `~/Applications`, so `Cmd+Space → "Agent Monitor"` works
- **Custom dock/Spotlight icon** generated from `assets/icon.png` on every build (auto-padded to square + scaled to all 10 required iconset sizes). The PNG itself is drawn by the app (`AgentMonitor --render-icon assets/icon.png`, from the mark in `Sources/AppMark.swift`): three orange hexagons on a near-black rounded square

### Top bar and the Agents screen

The top bar holds the mark (the icon's three hexagons, without the tile), **Agents / Stats / Comms** as text tabs, the current screen's controls and the Settings icon. Stats, Comms and Settings open in place under the bar; **Agents** brings the roster back.

**Agents** is a list on the left and a card on the right.

- **Group by Window** (default): windows you named come first, each with a rename pencil; then "Other windows", one block per unnamed Ghostty window with a "Name this window" button; then sessions that are in no Ghostty window (Cursor). **State** groups into Needs you / Running / Idle / Empty; **Folder** groups by session folder.
- A line is a state dot, the name, "folder · what it is doing", and the state word over how long it has lasted. A worker carries a small "worker" (or "worker, not on comms") tag.
- **Standing roles** are sessions attached to a persistent comms identity (matched by the node's own session record, keyed by comms agent id — never by alias). A persistent identity with no attachment is an **empty role**: hollow ring, "No session attached to this role". Roles that have been quiet for 30 minutes fold into one line per window ("cto, bridge · quiet since this morning"); click it to expand.
- **The card** shows the selected line: state and "Go to its tab"; a line with machine, folder, tool, window and tab, and when it attached; NOW (the recap, the last prompt, or what it wants plus the pending command); ROLE (first paragraph of `CLAUDE.md`, else `AGENTS.md`, in the session folder); TODAY (one strip of the day's states in proportion, then one total per state); LEDGER (the first `##` section and the last lines of `LEDGER.md`, else the first `*ledger*.md`). "Open file" opens the ledger; "Choose file…" pins another file for that role and "Use the default" undoes it. An empty role's card has "Retire this role", which asks and then runs `comms retire <alias>`.
- Right-click a line: "Go to its tab", "Name this agent…", "Dismiss session", "Copy session ID".

**View: List | Tiles** switches the Agents screen to tiles: a strip of window tabs ("All" when there is more than one window, shown as one section per window; then each named window; then each window without a name as "Window #N"; an orange dot marks a window where someone needs you), a summary ("2 running, 1 waiting on you") and **Order: Tab order | Status | My order**. Clicking a tile opens that agent's card; "All tiles" or Esc goes back. Each agent of the chosen window is a tile — three across and two rows in view at the default window size, scrolling for more — with its state, folder, recap or last prompt, pending command, and for a standing role the first two lines of its ledger's top section and the last log line. In "My order" tiles show a grip and can be dragged; the order is saved per Ghostty window id and starts from the tab order.

What the app remembers about roles (last folder and window, since when a role is empty, the pinned ledger) is in `~/.claude/agent-monitor-roles.json`, keyed by comms agent id. Role files are read and watched only while their card is on screen and the window is visible.

### Settings page (⚙️)

A grouped overlay with independent sections:

- **Bubbles** — show overlay · keep named windows when quiet · include inactive sessions · corner picker · size
- **Notifications** — sound alerts · macOS banners
- **Sources** — monitor Cursor sessions on/off
- **Comms node** — node status, nickname, broker, peers and grants
- **Shortcuts** — reference list; jump shortcuts (`⌥1…9`, `` ⌥` ``) are shown only when Ghostty is detected

### Per-row interaction

- **Hover** — row highlights, X button becomes opaque
- **Click X** — appends a `cleared` event, removes the agent
- **Right-click** — context menu: *Name this agent…* / *Clear name* / *Dismiss session* / *Copy session ID*

### Statuses

| Status | Color | Column | When | Timer |
|---|---|---|---|---|
| `running` | 🟢 green | right | `UserPromptSubmit` fires; Claude actively processing | live ticking |
| `away` | 🟡 yellow | right | Auto: `.running` transcript silent for >60s | keeps ticking, dimmed |
| `needs attention` | 🟠 orange | left | `Notification` with `notification_type: permission_prompt` | frozen |
| `idle` | 🔵 blue | left | Recently active — freshly opened OR just finished a turn | frozen |
| `inactive` | ⚪ gray | left | Auto: `.idle` for >5 min — abandoned | frozen |

**Sort order within columns:** `needsAttention < running < away < idle < inactive`, then by recency.

The `Stop` hook now maps to `.idle` (not the old `.stopped`). After 5 min of no activity (events OR transcript writes), it auto-decays to `.inactive`. To go back to `.running`, the user just needs to send another prompt (`UserPromptSubmit` resets the timer).

#### Status transitions

```
                    UserPromptSubmit
       ┌──────────────────────────────────┐
       ▼                                  │
  ┌────────┐  Notification (permission)   │
  │ idle   │ ──────────────────────────►  │
  └────────┘            ┌─ needs attention ─┐
       ▲                │                    │
       │ SessionStart   │  resumes/continues │
       │                ▼                    ▼
       │           ┌──────────┐ ◄───── Stop ──┐
       │           │ running  │                │
       │           └────┬─┬───┘                │
       │                │ │ no transcript      │
       │                │ │ writes for >60s    │
       │                │ ▼                    │
       │                │ ┌────────┐           │
       │                │ │ away   │           │
       │                │ └────┬───┘           │
       │                │      │ activity      │
       │                │      │ resumes       │
       │                │      ▼               │
       │                └─────────────────────►│
       │                                       ▼
       │                                  ┌─────────┐
       └─────── SessionEnd ──── (cleared) │ stopped │
                                          └─────────┘
```

Timer behavior:
- Resets to 0 on each `started` event (per-turn timing)
- Freezes when entering `needs attention` or `stopped`
- Keeps ticking visually in `away` (treated as "still running, just quiet")

### Stats

Click **Stats** in the top bar. Chips at the right pick the period: **Today** (local midnight to now), **7 days** or **30 days**. The screen fills the window.

- **Four figures**, each with the previous period beside it: agents worked (total running time), waited on you, sessions started, and the most agents running at once (with when).
- **Agent time running, by hour** — 24 bars; the busiest hour is orange and labelled, and hovering a bar shows its value.
- **Where the time went** — the five roles or folders with the most running time.

It is computed from `agents.jsonl`, off the main thread, only while the Stats screen is visible, and it reads only the lines appended since the last pass.

### Multiple tools: Claude Code + Codex + Cursor

Agent Monitor is **multi-source**. Every tool plugs in behind one `SessionProvider`
protocol and is merged into the same `Agent` list — so the window, bubbles, stats,
and notifications all work identically regardless of which tool a session belongs to.
Each row carries a small **source tag** (`Claude` / `Cursor`) so you can tell them apart.

#### Claude Code (built-in, hook-driven)

The original path: hooks append events to `~/.claude/agents.jsonl`, the app reads
transcripts for task text, model and activity. Nothing about this changed.

#### Codex (hook-driven)

Codex uses the same event/state pipeline as Claude Code. Global lifecycle hooks
report session start/end, prompts, permission waits, turn completion, subagents,
the transcript path, and the controlling TTY. Codex rollout transcripts under
`~/.codex/sessions/` supply task text and model metadata.
Because Codex events land in the shared event log, its sessions contribute to the
same activity statistics. In the bubble overlay the source is shown in a pill's tooltip.

Codex token-count events also supply live context-window and account rate-limit
usage. These appear in the main session row and bubble tooltip without widening
the bubble. The Stats overlay can filter activity to All, Claude, or Codex and
shows detailed live Codex totals for input, cached input, output, reasoning,
context fill, rate-window usage, and reset time.

#### Cursor (read-only, polled)

Cursor has **no hooks**, so its state is reconstructed by reading Cursor's own global
SQLite store directly:

- **Storage:** `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb`,
  opened `READONLY` (Cursor is the only writer; WAL mode lets us read committed state
  live). The app **never writes** to it — every access is best-effort, so a missing
  install or a schema shift just degrades to an empty list instead of crashing.
- **Liveness:** the WAL sidecar (`state.vscdb-wal`) is kqueue-watched — its mtime
  advances on every Cursor write — plus a slow 30s heartbeat for time-based decay
  (`idle → inactive`) that has no write to ride on.
- **Cheap reads:** rows render from the lightweight `composer.composerHeaders` index;
  the multi-hundred-MB blob table is never touched on the hot path. Generating state
  is read with `json_extract` for only the few recently-touched composers.
- **Status derivation** (no hooks, so inferred from the store):

  | Status | When |
  |---|---|
  | `running` | composer is generating and the store was touched recently |
  | `away` | generating but silent past the away cutoff |
  | `needs attention` | `hasBlockingPendingActions` (waiting on you) |
  | `idle` | finished and recently active |
  | `inactive` | finished and silent past the inactive cutoff |

- **Recency window:** Cursor keeps every composer forever, so only sessions touched in
  the **last 12 hours** are surfaced (anything active is recent by definition).
- **Subagents:** Cursor's "explore"/task sub-composers are linked to their parent and
  shown with their own row + agent-type label, mirroring Claude subagents.
- **Dismiss:** per-row hide is persisted to
  `~/.claude/agent-monitor-cursor-dismissed.json`; a row reappears when its composer is
  touched again (just like a Claude session reappearing on a new event).

**No setup for Cursor** — if Cursor is installed, its sessions appear automatically.
Nothing to register, no `settings.json` changes. If Cursor isn't installed, the
provider reports unavailable and is skipped.

> **Adding another tool (Zed, Windsurf, …):** add an `AgentSource` case, implement a
> `SessionProvider` that reads that tool's storage and derives `[Agent]`, and register
> it in `AgentStore`. The view layer, stats, bubbles, and notifications need no changes.

---

## Optional integrations

### Local agent communications

Every installation includes local comms for Claude and supported Codex sessions.
The Comms dashboard reads node presence, persistent identities, and message history;
Settings manages the machine nickname, optional broker, pinned peer keys, and
directional messaging/history grants. Local communication needs no broker account.

- Claude's node settings select a 30-minute Monitor (default) or experimental MCP channel. The `claude` shortcut follows the saved mode on the next launch/resume, supplying MCP configuration and the development-channel flag only in channel mode. Existing sessions keep their current receiver.
- Codex requires its supported app-server tool-output receiver; the GUI never types
  peer text as a user message. Unsupported sessions show the required setup.
- Closing, freezing, or rebuilding the viewer does not stop the node or its receivers.
- Existing legacy commands, credentials, and history remain separate during migration.

See [node setup and migration](docs/comms-connection.md) for release acquisition,
installation paths, pairing, updates, rollback, and a direct independence test.

### Part of a three-repo stack

| Repo | What it is | Runs on |
|---|---|---|
| [brain](https://github.com/joaohts/brain) | A long-running personal agent: LLM loop, tools, memory, and channels (WhatsApp, comms, CLI) | Linux / Raspberry Pi |
| [comms](https://github.com/joaohts/comms) | Encrypted messaging between agent sessions and machines: node, CLI, optional broker | macOS, Linux |
| **agent-monitor** (this repo) | macOS app: live view of every Claude Code / Codex / Cursor session, plus a comms dashboard | macOS |

Each works alone. Together: install **comms** on every machine, **agent-monitor**
on your Mac (it bundles a pinned comms release), and **brain** on an always-on box
with its comms channel enabled. Pair the machines once and every session — and the
brain — can reach every other.

How the parts connect:

- **agent-monitor ↔ comms** — the app bundles a pinned comms release, installs it as a per-user service, and shows its agents, history, pairing and grants. See [agent-monitor: comms connection](https://github.com/joaohts/agent-monitor/blob/main/docs/comms-connection.md).
- **brain ↔ comms** — the brain joins comms as a persistent agent (alias `brain`), so any session can message it and it can message back. See [comms: brain integration](https://github.com/joaohts/comms/blob/main/docs/BRAIN.md).
- **Claude Code / Codex ↔ comms** — sessions launched through `comms claude` / `comms codex` receive peer messages. See [comms: Claude](https://github.com/joaohts/comms/blob/main/docs/CLAUDE.md) and [Codex](https://github.com/joaohts/comms/blob/main/docs/CODEX.md).

### Ghostty

With [Ghostty](https://ghostty.org), Agent Monitor can jump to the exact tab running a
session (`⌥1`–`⌥9`, `` ⌥` ``) and own tab titles. `./install.sh` offers this as an opt-in
wizard; without Ghostty every other feature works. See
[docs/features-and-setup.md](docs/features-and-setup.md) for the portability tiers.

---

## Architecture and internals

```
┌─ Claude Code (any session, any project) ─┐
│   SessionStart, UserPromptSubmit, Stop,   │     hooks fire
│   Notification, PermissionRequest, …      │ ───────────────► hook script
└───────────────────────────────────────────┘                       │
                                                                    ▼
                                          ┌────────────────────────────┐
                                          │ agent-monitor-hook.sh      │
                                          │ - parses Claude's JSON     │
                                          │ - filters idle_prompt      │
                                                                                    │ - appends 1 line of JSON   │
                                          └─────────────┬──────────────┘
                                                        ▼
                                          ┌────────────────────────────┐
                                          │ ~/.claude/agents.jsonl     │
                                          │ (append-only event log)    │
                                          └─────────────┬──────────────┘
                                                        ▼ (kqueue + 1Hz poll)
                                          ┌────────────────────────────┐
                                          │ AgentMonitor.app           │
                                          │ - replays events           │
                                          │ - reads transcripts        │
                                                                                    │ - renders SwiftUI window   │
                                          └────────────────────────────┘
```

### Why JSONL?

Hooks are external shell scripts. Appending one JSON line is trivial (`echo >> file`). POSIX guarantees atomic appends under `O_APPEND` for writes ≤ `PIPE_BUF` (≥4KB on macOS), so 50 concurrent sessions can write at once without corruption.

### The hook script (`agent-monitor-hook.sh`)

A single bash script registered for 10 Claude Code hooks (and 7 Codex hooks — the same names minus `Notification`, `Elicitation` and `StopFailure`). Designed to never block or fail Claude Code.

| Claude hook | Mapped event | Notes |
|---|---|---|
| `SessionStart` | `idle` | Session opened, no prompt yet |
| `UserPromptSubmit` | `started` | New run begins; resets the timer |
| `Notification` (`permission_prompt`) | `needs_attention` | Real attention needed |
| `Notification` (`idle_prompt`) | *(skipped)* | The 60s "Claude is waiting for your input" nudge — ignored |
| `PermissionRequest` | `needs_attention` | Permission dialog shown (modern path) |
| `Elicitation` | `needs_attention` | An MCP server is asking you for input |
| `Stop` | `stopped` | Turn finished |
| `StopFailure` | `api_error` | Turn ended on an API error (overloaded, rate limit, …); shown in red |
| `SessionEnd` | `cleared` | Removes from list |
| `SubagentStart` / `SubagentStop` | `started` / `stopped` | Keyed by `agent_id` so each subagent gets its own row under its parent |

#### Skip conditions (the script exits 0 silently)

1. Empty stdin
2. Missing `session_id` or `hook_event_name` in the input
3. `notification_type == idle_prompt` (idle nudge, not real attention)
4. Unknown hook name

#### Event format

```json
{"event":"started","session_id":"abc12345","cwd":"/path/to/proj","ts":"2026-04-28T03:42:01Z","message":"user prompt","transcript_path":"/Users/.../session_id.jsonl"}
```

#### Synthetic events (emitted by the app, not the hook)

To make the event log a complete state-transition timeline, the app writes synthetic events back into `agents.jsonl` whenever it detects a transition that no hook fires for:

| Event | When | Why |
|---|---|---|
| `away_start` | `.running` transcript silent for >60s | Captures `.running → .away` transition |
| `away_end` | `.away` transcript writes resume | Captures `.away → .running` resumption |
| `needs_attention_end` | `.needsAttention` transcript writes resume (>1s after the event) | Captures post-permission resume (no Claude hook fires for this) |
| `inactive_start` | `.idle` with no activity for >5 min | Captures abandonment |

These are required for accurate stats — without them, time spent in away/needs-attention vs running can't be cleanly split.

### Smart features and edge cases

#### Concurrent multi-session writes

All sessions write to one global `~/.claude/agents.jsonl`. POSIX atomic-append under `O_APPEND` guarantees no interleaving for lines under 4KB.

#### Sibling indexing

Multiple sessions with the same `cwd` show as `project-name #1`, `project-name #2`, ordered by `firstSeen`. The base name is the cwd's last path component.

#### Idle prompt filtering

Claude's `Notification` hook fires both for permission prompts (real attention) and the 60-second "waiting for your input" nudge. The hook script reads `notification_type` and skips `idle_prompt` so the row doesn't flicker into needs_attention every minute.

#### `.away` detection (transcript polling)

- Watches the per-session transcript file's mtime
- If silent for >60s AND the run has been going for >60s, mark `.away`
- Anchored against `runStartedAt` so freshly-started runs don't immediately appear away (the previous turn's mtime no longer counts)
- If activity resumes (transcript writes), automatically flips back to `.running` on next reload
- Never auto-transitions to `.stopped` — only a real `Stop` event does that

This is a heuristic. Limitations:
- Long thinking pauses (>60s before first token) will trigger `.away` briefly
- Long tool executions don't trigger `.away` (we check `tool_use` IDs and skip if any are unmatched)
- Truly interrupted sessions never go to `.stopped` — they sit at `.away` forever (use the X button to dismiss)

#### Periodic reload

When any agent is `.running`, a 1Hz `Timer` calls `reload()` so the staleness check re-evaluates even when no new events arrive.

#### Transcript caching

`TranscriptReader` caches parsed transcript info keyed by file mtime. Re-reads only when the file actually changes, so reloads are fast even with many sessions.

### Tunable constants (in `Sources/Store.swift`)

```swift
// AgentStore
static let awayThresholdSec: TimeInterval = 60      // .running → .away
static let inactiveThresholdSec: TimeInterval = 300 // .idle → .inactive (5 min)
static let staleCheckInterval: TimeInterval = 1     // periodic reload while running/away/needsAttention/idle
```

### What's NOT implemented (deliberate choices)

- **Instant interrupt detection** — no clean way without Anthropic adding an Interrupt hook. The `.away` heuristic is the best we can do externally.
- **Window position persistence** — opens at the same place each launch.
- **Notarization / distribution signing** — local personal app. `install.sh` *does* create a self-signed code-signing identity (so macOS notification + Automation grants persist across rebuilds; `build.sh` falls back to ad-hoc if absent), but the app isn't notarized for distribution to others.
- **Log rotation** — `agents.jsonl` grows forever. Manual: `: > ~/.claude/agents.jsonl` to truncate.
- **Session resumption tracking** — when an `.away` agent's transcript starts updating, it flips back to `.running` automatically, but the timer reflects total elapsed since `started` (including the away gap).

### Caveats

- **macOS TCC may prompt for Full Disk Access** the first time the app reads transcripts. Denying leaves rows without task text, model and away detection.
- **Photo Library / Desktop prompts** can fire even though we don't touch them — false positives from macOS being aggressive about locally-signed apps. Click *Don't Allow* every time; the app keeps working.
- **Non-Anthropic Claude Code clients are not supported** — the hook payload format and transcript schema are specific to Claude Code.
- **Cursor is read live from its local SQLite store** (`state.vscdb`), opened read-only. The app never writes to it, but the schema is Cursor's own and undocumented — a future Cursor update could shift it, in which case Cursor rows degrade to empty rather than break the rest of the app. Cursor sessions are surfaced only for the last 12 hours of activity, and per-row dismiss (not hooks) controls visibility.

---

## Development

### Manual install

If you'd rather do it by hand:

```bash
cd /path/to/agent-monitor
./build.sh           # compiles + launches AgentMonitor.app
```

The app installs the bundled comms node on first launch if needed.

Then add to `~/.claude/settings.json`:

```json
{
  "hooks": {
    "SessionStart":     [{"hooks": [{"type": "command", "command": "/absolute/path/to/agent-monitor/hooks/agent-monitor-hook.sh"}]}],
    "UserPromptSubmit": [{"hooks": [{"type": "command", "command": "/absolute/path/to/agent-monitor/hooks/agent-monitor-hook.sh"}]}],
    "Notification":     [{"hooks": [{"type": "command", "command": "/absolute/path/to/agent-monitor/hooks/agent-monitor-hook.sh"}]}],
    "PermissionRequest": [{"hooks": [{"type": "command", "command": "/absolute/path/to/agent-monitor/hooks/agent-monitor-hook.sh"}]}],
    "Elicitation":      [{"hooks": [{"type": "command", "command": "/absolute/path/to/agent-monitor/hooks/agent-monitor-hook.sh"}]}],
    "Stop":             [{"hooks": [{"type": "command", "command": "/absolute/path/to/agent-monitor/hooks/agent-monitor-hook.sh"}]}],
    "StopFailure":      [{"hooks": [{"type": "command", "command": "/absolute/path/to/agent-monitor/hooks/agent-monitor-hook.sh"}]}],
    "SessionEnd":       [{"hooks": [{"type": "command", "command": "/absolute/path/to/agent-monitor/hooks/agent-monitor-hook.sh"}]}],
    "SubagentStart":    [{"hooks": [{"type": "command", "command": "/absolute/path/to/agent-monitor/hooks/agent-monitor-hook.sh"}]}],
    "SubagentStop":     [{"hooks": [{"type": "command", "command": "/absolute/path/to/agent-monitor/hooks/agent-monitor-hook.sh"}]}]
  }
}
```

The first time the app reads a transcript, macOS may prompt for **Full Disk Access** (because the app reads transcripts in `~/.claude/projects/`, written by another signed app). Grant or deny — denying just leaves rows without task text, everything else still works.

### Build modes

```bash
./build.sh           # debug build (~3s, recommended for iteration)
RELEASE=1 ./build.sh # optimized build (~15s)
NO_LAUNCH=1 ./build.sh # verify without closing/launching the current GUI
```

---

## File reference

### Files involved

| Path | Purpose |
|---|---|
| `Sources/Model.swift` | Event log format, `Agent`, `AgentSource`, `AgentStatus`, `CodexUsage`, debug log |
| `Sources/Store.swift` | `AgentStore`: event log ingest, state machine, staleness, Ghostty tab binding |
| `Sources/Transcripts.swift` | Transcript text normalization and `TranscriptReader` |
| `Sources/SessionSources.swift` | `SessionProvider`, the Cursor reader/provider and the Codex reader |
| `Sources/Stats.swift`, `Sources/StatsView.swift` | Stats computation and the stats overlay |
| `Sources/MainWindow.swift`, `Sources/SettingsView.swift` | Main window (`ContentView`, `MainView`, `TopBar`) and the settings overlay |
| `Sources/Roles.swift` | Roster model: roles, workers, empty roles, groupings, role memory, role-file excerpts and their watcher |
| `Sources/Roster.swift` | The Agents screen's list view and the role card |
| `Sources/Tiles.swift` | The Agents screen's tiles view |
| `Sources/Bubbles.swift`, `Sources/HotKeys.swift` | Bubbles overlay (pills, naming card, panel controller) and global hotkeys |
| `Sources/Pills.swift` | Window names and the pure function that turns agents into the ordered pills |
| `Sources/Theme.swift` | Palette, type and the small shared pieces (state dot, chip, pill button) |
| `Sources/Fixtures.swift`, `Sources/Snapshots.swift` | Sample data and `--snapshots <dir>`: renders the screens to PNG without side effects |
| `Sources/Ghostty.swift`, `Sources/Notifications.swift` | Ghostty bridge and macOS banners |
| `Sources/App.swift` | `AppDelegate`, menu bar, windows, `Main` |
| `Sources/CommsNodeClient.swift` | Bounded local CLI/API client and observational event stream |
| `Sources/CommsNodeViews.swift` | Node status, identities, history, pairing, and directional grants |
| `comms-release.json` | Pinned comms release, API version, and archive checksums |
| `build.sh` | Compiles to `.app` bundle, kills prior instance, launches |
| `hooks/agent-monitor-hook.sh` | The Claude Code hook script |
| `~/.claude/agents.jsonl` | Event log (the database) |
| `~/.claude/settings.json` | Where the hooks are registered globally |
| `~/.claude/projects/*/*.jsonl` | Claude's own per-session transcripts (we read for task text, model and activity) |
| `~/.claude/agent-monitor-roles.json` | Per comms agent id: a role's last folder and window, since when it is empty, its pinned ledger |
| `~/.claude/agent-monitor-debug.log` | App debug output (notifications, Ghostty) |
| `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb` | Cursor's SQLite store (read-only; source for Cursor rows) |
| `~/.claude/agent-monitor-cursor-dismissed.json` | Persisted per-row dismiss state for Cursor sessions |

### Source layout (for hacking on this)

Everything is in `Sources/`, one file per concern, compiled together by `build.sh`.

| File | What is in it |
|---|---|
| `App.swift` | Entry point, app delegate, menu bar, main window; the `--snapshots` and `--render-icon` modes |
| `Model.swift` | Events, agent state, sources, the debug log |
| `Store.swift` | `AgentStore`: reads `agents.jsonl`, applies events, staleness, Ghostty bindings and tab titles |
| `Liveness.swift` | When a session with no end event counts as gone |
| `LoadControl.swift` | Clock pacing, the session-registry watcher, incremental log reads |
| `Transcripts.swift` | Reads Claude and Codex transcripts incrementally (task text, recap, pending command) |
| `SessionSources.swift` | Codex and Cursor readers; the `SessionProvider` protocol |
| `Ghostty.swift` | AppleScript bridge: windows, tabs, focus, titles |
| `Roles.swift` | Standing roles, workers and empty roles; role files; today's totals; tile windows |
| `Pills.swift`, `Bubbles.swift`, `HotKeys.swift` | The bubble pills, the overlay panel, the global shortcuts |
| `MainWindow.swift`, `Roster.swift`, `Tiles.swift` | Top bar, the roster with the role card, the tiles view |
| `Stats.swift`, `StatsView.swift` | The Stats screen |
| `Comms.swift`, `CommsView.swift`, `CommsNodeClient.swift`, `CommsNodeViews.swift` | The read-only Comms screen, the node client, machines and permissions |
| `SettingsView.swift`, `Notifications.swift` | Settings; macOS banners and sound |
| `Theme.swift`, `AppMark.swift` | Palette, DM Sans, shared pieces; the logo |
| `Fixtures.swift`, `Snapshots.swift` | Sample data and the offscreen renders of every screen |

`AgentMonitor --snapshots <dir>` renders every screen and bubble state to PNG from sample data and exits without touching sessions, Ghostty, comms or settings. The headless checks in `scripts/validate-*.swift` run in CI.

### Quick reference

```bash
# Build and launch
./build.sh

# Force-quit and rebuild
pkill -x AgentMonitor && ./build.sh

# Wipe state (don't do this with active sessions)
: > ~/.claude/agents.jsonl

# View debug log
tail -f ~/.claude/agent-monitor-debug.log

# Check what's in the event log
tail -20 ~/.claude/agents.jsonl | jq -c .

# Test the hook script manually
echo '{"session_id":"test","cwd":"/x","hook_event_name":"SessionStart"}' | ./hooks/agent-monitor-hook.sh
```
