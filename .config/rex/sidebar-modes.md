# Rex sidebar: Activity, grouping and "Activity in Tabs"

How the left sidebar of the Rex Mac app responds to three settings, observed on
Rex 1.0.1 with vertical tabs and the sidebar on the left. Each state was set
with `rex -C <client> do <action>`, checked against the app's preferences
(`defaults read com.superlogical.rex`) and screenshotted.

## The three settings

| Setting | Action | Preference key | Values |
| --- | --- | --- | --- |
| Show Activity in Tabs (Settings → Notifications) | `client.setting.notifications.activity.tab_activity value=true\|false` | `Workspace.showsProgramStatusInTabs` | 1 / 0 |
| Sidebar shows Activity or all tabs (eye button, "Show Activity" / "Show All Tabs") | `client.sidebar.activity.toggle` | `Workspace.sidebarShowsActivity` | 1 / 0 |
| Activity grouping | `client.sidebar.activity.by_priority`, `client.sidebar.activity.by_session` | `Workspace.activityGrouping` | `priority` / `session` |

All three persist across restarts.

## What each combination shows

| Activity in Tabs | Sidebar | Grouping | What the sidebar shows |
| --- | --- | --- | --- |
| on | Activity | priority | Agent tabs only, under status headers (Working, Done …). Each row has the session name and age underneath. Idle shells are hidden. ![](sidebar-modes/activity-by-priority.png) |
| on | Activity | session | Agent tabs only, under session headers. Each row has its status (Idle, Done, Working) and age underneath. ![](sidebar-modes/activity-by-session.png) |
| on | All tabs | priority | Every tab, under session headers. Grouping makes no difference here. |
| on | All tabs | session | Same as above. ![](sidebar-modes/all-tabs.png) |
| off | All tabs | either | Every tab, under session headers. The eye button is gone. |
| off | Activity | session | Every tab, under session headers. Looks the same as the all-tabs view. |
| off | Activity | priority | **Flat list of every tab under a single status header, with no sessions.** The eye button is gone. ![](sidebar-modes/stuck-flat-list.png) |

## Order dependence and the trap

- **With Activity in Tabs off, Rex disables every Activity action**: the toggle,
  by priority and by session. They drop out of the Command Palette, `rex do`
  reports "isn't available here right now", and the eye button disappears. The
  other two settings stay frozen at whatever they were.
- So the result depends on order. If you turn Activity in Tabs off while the
  sidebar is showing Activity grouped by priority, you land on the flat list and
  can't change it. Turning tab activity back on is the only way out.
- **By priority and by session also switch the sidebar to Activity.** Running
  either one from the all-tabs view changes the grouping and opens the Activity
  view at the same time.
- Turning Activity in Tabs on or off never changes the grouping or the sidebar
  view by itself.

## Getting back to tabs grouped by session

1. Turn **Show Activity in Tabs** on (Settings → Notifications), so the eye
   button and Activity actions come back.
2. Command Palette → **Show Activity by Session**. This also opens the Activity
   view.
3. Click the eye button, or run **Toggle Activity**, to switch to all tabs.

Or from a shell with Remote Control on (Settings → General):

```sh
c=$(rex client ls --json | jq -r '.clients[] | select(.info.kind == "app") | .client_id' | head -1)
rex -C "$c" do client.setting.notifications.activity.tab_activity value=true
rex -C "$c" do client.sidebar.activity.by_session
rex -C "$c" do client.sidebar.activity.toggle   # now on all tabs, grouped by session
```

Leaving grouping on `session` and Activity in Tabs on means no order of toggles
can produce the flat list.
