# Rex Mac app: sidebar, Activity view and settings

Observed on Rex 1.0.1 with vertical tabs on the left. The full write-up with
screenshots is at `~/projects/dotfiles/.config/rex/sidebar-modes.md`.

## Driving the app

- App settings and UI actions are client actions. Run them with
  `rex -C <client> do <action> [key=value ...]`. List them with
  `rex -C <client> actions`.
- Find the Mac app's client:
  `rex client ls --json | jq -r '.clients[] | select(.info.kind == "app") | .client_id' | head -1`
- The app accepts actions only while **Remote Control** is on (Settings →
  General). Otherwise `rex do` fails with "Rex.app is not accepting actions".
  Don't turn it on for the user; ask.
- An action can be unavailable in the current state. `rex do` then fails with
  "isn't available here right now", and the action disappears from the Command
  Palette.
- Current values are in the app's preferences:
  `defaults read com.superlogical.rex | rg 'Workspace\.'`

## Sidebar settings

| Setting | Action | Preference key |
| --- | --- | --- |
| Show Activity in Tabs | `client.setting.notifications.activity.tab_activity value=true\|false` | `Workspace.showsProgramStatusInTabs` |
| Sidebar shows Activity or all tabs (eye button) | `client.sidebar.activity.toggle` | `Workspace.sidebarShowsActivity` |
| Activity grouping | `client.sidebar.activity.by_priority`, `client.sidebar.activity.by_session` | `Workspace.activityGrouping` |

What the sidebar shows:

- **All tabs**: every tab under session headers. Grouping has no effect.
- **Activity, by priority**: agent tabs only, under status headers (Working,
  Done …), with the session name under each row. Idle shells are hidden.
- **Activity, by session**: agent tabs only, under session headers, with each
  row's status underneath.
- `by_priority` and `by_session` also switch the sidebar to Activity.
- Turning Show Activity in Tabs on or off never changes the grouping or the
  view by itself.

## The flat-list trap

With **Show Activity in Tabs off**, Rex disables the toggle, `by_priority` and
`by_session`, and hides the eye button. The sidebar view and grouping freeze.
If the sidebar was on Activity grouped by priority at that moment, the user
sees a flat list of every tab under one status header, with no sessions and no
way to change it from the sidebar.

When a user says their sessions are gone from the sidebar, or the tabs are no
longer grouped by session, restore it in this order:

```sh
c=$(rex client ls --json | jq -r '.clients[] | select(.info.kind == "app") | .client_id' | head -1)
rex -C "$c" do client.setting.notifications.activity.tab_activity value=true
rex -C "$c" do client.sidebar.activity.by_session
rex -C "$c" do client.sidebar.activity.toggle   # all tabs, grouped by session
```

Without Remote Control, give the user the same steps: Settings → Notifications
→ Show Activity in Tabs on, then Command Palette → Show Activity by Session,
then the eye button. Keeping grouping on `session` with tab activity on means no
order of toggles produces the flat list.

## Agent status

- Claude Code reports its state through OSC 7501. Read a pane's state with
  `rex block call -s <session> -b <block> program_status`, which returns
  `.records[].state` (`idle`, `working`, `blocked`, `done`, `error`). Pass `-s`
  for blocks outside your own session.
- `done` stays until the user views the pane, so it means "finished, unread".
- `rex events --all --json` streams changes as `block_event` payloads named
  `program_status_changed` (`.payload.record.state`) and
  `program_status_removed`.
- Per-state alerts are built in: `client.setting.notifications.activity.status_blocked`
  and `status_done` take `notifications`, `sound` and `dock_badge`.
