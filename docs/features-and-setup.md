# Agent Monitor — Features, Portability & Setup

Covers the floating-bubbles / jump-to-session / tagging features and which of
them are portable across users and terminals.

To check the look without running the app: `AgentMonitor.app/Contents/MacOS/AgentMonitor --snapshots <dir>`
renders the bubbles, the roster, the role cards, the naming steps and the tiles to PNG from built-in sample data and
exits. In that mode the app reads no log, registers no hotkey, does not talk to
Ghostty or the comms node and shows nothing on screen.

---

## Feature overview

| Feature | Summary |
|---|---|
| **Floating bubbles overlay** | A separate always-on-top panel of pills, one stack in a screen corner. The panel is only as large as the pills (it no longer covers the screen), takes no focus, and floats over fullscreen apps on other Spaces. It hides while the Agent Monitor window is the focused window of the active app and returns when you click away; the jump hotkeys keep working meanwhile. |
| **Bubble styling** | Dark pills, 34 pt high, each with its `⌥` number in a small circle. A state is a dot: green = running, orange = needs you (a permission prompt or an API error), blue = quiet (idle, or running but silent), gray = inactive. An agent pill shows dot, name, ` · Window` when its window is named, and a duration (`0:42` run clock while running, `2 min` while it waits on you). A pill that needs you is taller, has an orange outline and says what it wants on a second line. There is no pulse and no per-pill timer: one shared clock ticks each second only while a running agent is shown, each minute otherwise. The old source cues (Claude/Codex edge stripes, Cursor dashed ring), and the comms antenna are gone; the source is in the pill's tooltip. Subagents ride with their parent: its pill carries a small outlined count of the subagents working right now. While that count is above zero a quiet or inactive parent is shown as its own quiet (blue) pill, out of its window's pill and never hidden as inactive; when the last subagent finishes it folds back. |
| **Window groups** | Groups follow the Ghostty window. Right-click an agent pill → "Name this window…" to name the window its tab is in. A named window folds into one pill: number, name, one dot per agent. An agent that is running or needs you steps out as its own pill and steps back in when it goes quiet. When every agent of a named window is inactive the pill goes, like an inactive agent of an unnamed window, and returns when one of them wakes (Settings → "Keep named windows when quiet", off by default, keeps it as a dimmed pill instead). The name belongs to that Ghostty window: it follows the window when Ghostty gives it a new id (recognised by the terminals in it) and is forgotten only after the window has been missing from Ghostty for 10 minutes; a moment with Ghostty closed changes nothing. Names are kept in `~/.claude/agent-monitor-window-names.json`. Agents of unnamed windows show one pill each while active. **Order:** pills of agents come first, ranked by state (needs you, running, quiet with subagents working, quiet, inactive), then the folded window pills at the bottom, in the order the windows were named; `⌥` numbers follow that order, so they move as states change. |
| **Bubble menus** | Right-click an agent pill: "Go to its tab", "Name this agent…", "Name this window…" (or "Rename this window…"), "Hide until it runs again". Right-click a window pill: "Rename this window…", "Remove the name". Naming opens a small card next to the pills (Return saves, Esc or a click elsewhere cancels); for a window it lists who is in it. A hidden agent comes back the next time it starts a run or needs you; hiding is forgotten when the app restarts. |
| **Bubble size** | Configurable from Settings from 85% to 130%; the default is now 100% (34 pt pills). Text, dots and spacing scale together. |
| **Roster** | The main window's Agents screen: everyone on the left, grouped by Ghostty window (default), state or folder; the selected line's card on the right. Named windows carry a rename pencil; each unnamed window has "Name this window", which turns the heading into a field with the same rule as the bubbles (the name lasts as long as the Ghostty window). A banner says how many agents are waiting on you. |
| **Standing roles** | The unit is the comms identity. A session whose comms identity is persistent is a standing role (matched through the node's session record, keyed by comms agent id); any other session is a passing worker, named by its comms alias or else its folder. A persistent identity with nothing attached is an empty role and is still listed, in the folder and window it was last seen in; "Retire this role" on its card asks and then runs `comms retire <alias>`. Roles quiet for 30 minutes fold into one line per window. Without comms every session is simply a worker. |
| **Role card** | NOW: Claude Code's recap (`away_summary` record in the transcript) labelled "RECAP · HH:MM", else your last prompt labelled "LAST PROMPT"; while it needs you, what it wants and the pending command. ROLE: first paragraph of `CLAUDE.md` (else `AGENTS.md`) in the session folder. TODAY: state changes since midnight with their durations. LEDGER: the first `##` section (up to 4 lines) and the last 3 non-empty lines of `LEDGER.md`, else the first `*ledger*.md`; the format is not interpreted. "Choose file…" pins any markdown file as a role's ledger (kept per comms agent id in `~/.claude/agent-monitor-roles.json`). Files are read and watched only while the card is on screen. Codex has no recap record, so it shows the last prompt. |
| **Tiles** | "View: List \| Tiles" on the Agents top bar. One tab per named window plus "Other windows"; each agent is a tile with its state, folder, recap or last prompt, pending command and (roles only) the top of its ledger and last log line. Order: tab order of the Ghostty window (default), status (needs you, running, idle, empty), or "My order" (drag by the grip; saved per window id in the app's preferences, roles remembered by comms agent id). A role's files are read and watched only while its tile is scrolled into view. |
| **Custom names / tags** | Per-session freeform name. Right-click a roster line or a pill → "Name this agent…". A named agent's pill shows the name; an unnamed one shows `project #N` in a quieter colour. Persisted to `~/.claude/agent-monitor-names.json`. A named session's Ghostty tab title becomes the name verbatim. Naming precedence: comms-board alias (see below) > `/name` > custom name > `project #N`. |
| **Source activity statistics** | The Stats overlay filters full-history hook activity by All, Claude, or Codex for every time window. Historical events from before source tagging remain attributed to Claude. Cursor is polled rather than event-logged, so it has no historical filter. |
| **Codex usage** | Codex token-count events show context-window and rate-limit usage in the bubble tooltip. Stats adds detailed live totals for input, cached input, output, reasoning output, total tokens, highest context fill, rate window, reset time, and plan. |
| **Comms alias → name** | The local node maps a running Claude/Codex harness session to its agent identity and alias. The viewer uses that immutable session binding for names and receiver status; reused aliases cannot lend their status to an older session. Legacy alias events remain readable during migration. |
| **Native notifications** | macOS Notification Center banners on needs-attention / turn-end, via `UNUserNotificationCenter`. Toolbar toggle, off by default. Requires the app to be code-signed (see "Stable signing" below). |
| **Expand inactive** | `⌥⌘E` / Settings → "Include inactive sessions" keeps inactive agents of unnamed windows in the overlay as dimmed pills. (Inactive agents of a named window always show as gray dots on its pill.) |
| **Jump to session** | `⌥1…9` act on the Nth pill, counting from the top: an agent pill focuses that agent's Ghostty tab, a folded window pill brings that Ghostty window forward on its first tab. Clicking a pill does the same. `` ⌥` `` cycles through the pills. Exact: each session is locked to its Ghostty terminal's stable id (reported by the hook). |
| **agent-monitor owns the tab title** | Sets the Ghostty tab title — the custom name if one is set, else `project #N` — so the tab matches the bubble. Written directly through the session's tty (OSC), which also resolves the exact tab for ⌥N jump. When a session dies or gets remapped, its old tab is reset to the plain directory name so stale agent titles don't linger. |

### Hotkeys
| Key | Action | Needs Ghostty? |
|---|---|---|
| `⌥⌘B` | Toggle bubbles overlay | no |
| `⌥⌘C` | Move overlay to next corner | no |
| `⌥⌘E` | Expand/collapse inactive sessions | no |
| `⌥1`…`⌥9` | Jump to pill N (an agent's tab, or a folded window) | **yes** |
| `` ⌥` `` | Cycle to the next pill | **yes** |

The jump hotkeys use **bare ⌥ + digit**, which on US-style layouts is the
special-glyph layer (™ £ ¢ …). This is fine when Option is not used to type those
(e.g. `macos-option-as-alt` off + accents via dead keys). The app only registers
these hotkeys **when Ghostty is installed**, so non-Ghostty users keep those keys.

---

## Portability tiers — who benefits

### Tier 1 — Universal (any user, any terminal)
Bubbles overlay, styling, custom names/tags, native
notifications, ad-hoc codesign, expand toggle, and the overlay-control hotkeys
(`⌥⌘B/C/E`). No terminal coupling.

### Tier 2 — Ghostty-only (degrade gracefully elsewhere)
Jump-to-session, tab-title ownership, and the hook's tty capture for Claude Code and Codex.
- The hook self-guards on `TERM_PROGRAM=ghostty` (no-op for other terminals). It
  reports the agent process's controlling tty (a walk up the process tree — no
  AppleScript, no dependence on which tab is focused). The app resolves
  tty → Ghostty surface id once per tab by writing a uniquely-marked title
  through the tty (OSC) and reading back which surface shows it; the binding is
  cached in `~/.claude/agent-monitor-tty-map.json` and survives agent restarts
  in the same tab.
- Titles are thereafter written straight through the tty; AppleScript remains
  for listing terminals, jumping, and resetting stale titles.
- The same listing (one AppleScript pass) reports each window's id and each
  tab's position, which is what window groups and window names are built on. It
  runs when a session starts, stops or is remapped and when the app becomes
  active — not on a timer.
- The app gates jump hotkeys + `reconcileGhostty()` on `Ghostty.isInstalled`, so
  non-Ghostty users lose no keys and run no pointless AppleScript.

### Tier 3 — Out-of-repo config (per-user; the installer can set these)
Needed for the Ghostty title feature to be flicker-free (without them, jump still
works — it's id-based — but agent-monitor fights Claude/Ghostty over the title):
- `~/.claude/settings.json` → `env.CLAUDE_CODE_DISABLE_TERMINAL_TITLE = "1"`
- `~/.codex/config.toml` → `[tui] terminal_title = []`
- `~/.config/ghostty/config` → `shell-integration-features = no-title`

### Tier 4 — Permissions (one click each, cannot be scripted — macOS TCC)
- **Automation**: "AgentMonitor wants to control Ghostty" on first jump → Allow.
- **Notifications**: one prompt when banners are first enabled (off by default).

These are granted **once** and persist, thanks to stable signing (below).

### Stable signing (automatic, zero-click)

`install.sh` creates a self-signed **code-signing identity** ("Agent Monitor Local")
in a **dedicated keychain it owns** (generated password — no login password, no
Keychain dialog), then `build.sh` signs every build with it (by identity hash;
the keychain is kept in the search list). This gives the app a **constant code
identity across rebuilds**, so the notification + Automation grants stick instead
of resetting each build (which is what pure ad-hoc signing caused).

- Fully automatic in `install.sh`; idempotent (skips if the identity exists).
- `build.sh` **falls back to ad-hoc `-`** if the identity isn't set up, so the
  repo stays portable for anyone who skips it.
- Implementation note: the key/cert are imported as **PEM** (not PKCS#12) because
  Apple's `security import` can't read the p12 OpenSSL 3 / Homebrew produces.
- `uninstall.sh` removes the keychain + its password file.
- Switching from ad-hoc to this identity is a one-time change, so you may get one
  final notification re-grant + one Automation prompt; after that they persist.

---

## Setup

### Quick (Ghostty users)
```
./install.sh        # deps check, stable signing, build, register hooks,
                    # then a wizard for the Ghostty integration
```
The wizard (defaults to Yes; falls back to defaults with no TTY so piped installs
don't hang) asks whether to:
1. enable jump-to-tab + owned titles,
2. disable native title writing for every installed runtime
   (`CLAUDE_CODE_DISABLE_TERMINAL_TITLE=1` and/or Codex `terminal_title=[]`),
3. append `no-title` to the ghostty config (with backup; skips + warns if a
   `shell-integration-features` line already exists).

Then: restart existing Claude and Codex sessions (hooks/title changes apply to new sessions),
and press `⌥1` once to grant the Automation permission.

### If Ghostty isn't installed
The installer skips the integration section. All Tier-1 features work; jump-to-tab
and tab titles are unavailable (they require Ghostty — https://ghostty.org).

---

## How the precise jump works

There is no way for a session to signal its own terminal from inside (hooks have
no controlling TTY — verified — and Ghostty exposes no surface-id env var). So:

1. The hook runs `osascript` at `SessionStart` / `UserPromptSubmit` — moments when
   the user is provably focused in that tab — to read the focused terminal's
   stable id, guarded by cwd, and writes it as `terminal_id` on the agents.jsonl
   event.
2. agent-monitor trusts that id over any heuristic and evicts any other session
   wrongly holding it, so a bad mapping self-heals the next time you act in a tab.
3. `focus()` raises the tab by that id; falls back to cwd+occurrence if absent.

Persisted maps: `~/.claude/agent-monitor-ghostty-map.json` (session→terminal),
`~/.claude/agent-monitor-names.json` (session→custom tag).
