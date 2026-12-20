# AgentQuota usage and development

## Install from source

Requires macOS 26 or later, Xcode 26 or later, and a current Codex CLI or Claude Code installation. Skip `codex login` if you only use Claude Code.

```bash
git clone https://github.com/tsilva/agentquota.git
cd agentquota
codex login
open AgentQuota.xcodeproj
```

In Xcode, select the **AgentQuota** scheme and **My Mac** destination, then choose **Run**. AgentQuota appears in the menu bar rather than the Dock.

## Choose a provider

AgentQuota opens on **All providers** and remembers your selection. The overview groups the available windows by provider. Click a provider to see its forecasts and reset times and keep its tightest window in the menu bar. Use the dropdown at the top to switch providers or return to the overview.

In the overview, the menu bar shows the lowest remaining percentage among connected, fresh reports. If only cached data is available, the meter uses the lowest cached percentage. The footer shows when the provider in the menu bar was updated. Hover over a provider for its own update time.

## Provider settings

Click the cog to see each provider’s connection status. Click a provider row to show its settings. Hover over the trusted folder or executable to see the full path. The **…** menu in the title bar contains **About AgentQuota** and **Quit AgentQuota**.

## Connect Claude Code

1. Sign in to Claude Code with a supported subscription. Check that [`/usage`](https://code.claude.com/docs/en/commands) shows your plan limits. An API key or a context-window percentage alone cannot provide these limits.
2. Click the **Settings** cog. Expand **Claude Code**, turn on **Check every minute** and select a folder you already trust in Claude Code. AgentQuota never accepts trust or sign-in prompts for you.
3. Choose **Claude** in the provider dropdown to see the available five-hour and weekly windows. The first check takes several seconds. Compare the percentages remaining with the percentages used in `/usage`.

### Automatic refresh

AgentQuota checks immediately and every 60 seconds while running. The refresh arrow requests a check now. Opening the popover reads the last saved Claude report without starting an extra session. If a check fails, the last valid report stays available. Retries start at two minutes for transient failures and five minutes for rate limits, a missing CLI or a trust prompt. Further failures double the delay up to 15 minutes. Manual refresh respects this cooldown.

AgentQuota runs the local interactive CLI in a private terminal with restricted mode, no tools and no MCP servers. It opens `/usage`, closes the dialog and reads the resulting [status line](https://code.claude.com/docs/en/statusline) report. It sends no model prompt. The command uses Claude Code’s own sign-in. AgentQuota looks for `claude` in `~/.local/bin`, `/opt/homebrew/bin` and `/usr/local/bin`. Changes to Claude Code’s interactive interface can interrupt automatic checks.

Turn off **Check every minute** to pause polling. AgentQuota remembers the trusted folder even after a restart. Use **Change…** to select another folder. Changing folders while paused leaves checks off. Interactive status line reports still work independently.

### Optional status line for interactive sessions

You can also receive limits during your own Claude Code sessions. In Settings, expand **Claude Code**, then **Status line** and choose **Copy setting**. Merge the `statusLine` entry into `~/.claude/settings.json`. Keep your other settings. If the file is new, paste the complete JSON object. If you already have a status line, use the forwarding example below. The helper also prints the remaining percentages in your terminal.

For an app in Applications, the copied setting looks like this.

```json
{
  "statusLine": {
    "type": "command",
    "command": "'/Applications/AgentQuota.app/Contents/MacOS/AgentQuota' --claude-statusline"
  }
}
```

### Keep an existing status line

Choose **Copy command** to get the helper path for your build. In an existing shell script that already reads standard input into `input`, add this line after the read, adjusting the path as needed. Keep the rest of the script, including its normal output.

```sh
printf '%s' "$input" | '/Applications/AgentQuota.app/Contents/MacOS/AgentQuota' --claude-statusline >/dev/null || true
```

### Cached reports

The helper saves only the two windows’ usage percentages, reset timestamps and receipt time to `~/.agentquota/claude.json`. It discards the rest of the status line input. The latest valid report replaces the previous one, including when you switch accounts. AgentQuota checks this file after a successful poll, every 15 seconds and when you open or refresh the popover.

After two minutes, Claude reports are marked **Cached**. Forecasts keep using the pace measured at the time of the last report. The reset countdown keeps running. Each window and its forecast disappear at reset until Claude Code reports that window again. For example, a cached weekly report with zero usage still shows **100% unused at reset** after the five-hour window expires.

If interactive reports stop after you move the app, update the helper path. To disconnect both sources, stop automatic checks and remove the added setting or forwarding line. You can also remove `~/.agentquota/claude.json` to clear the last report.

## Commands

Run these commands from the repository root:

```bash
xcodebuild -project AgentQuota.xcodeproj -scheme AgentQuota -destination 'platform=macOS' build  # build the app
xcodebuild -project AgentQuota.xcodeproj -scheme AgentQuota -destination 'platform=macOS' test   # run the tests
```

## Releases

Release builds run in GitHub Actions on macOS 26 with Xcode 26.6. From a clean,
synchronized `main` checkout with authenticated `gh`, run:

```bash
.agents/skills/agentquota_build-release/scripts/build-release.zsh            # publish the next app release
.agents/skills/agentquota_build-release/scripts/build-release.zsh --dry-run  # validate in Actions without publishing
```

The workflow selects the version from Git history, tests and packages the app,
and publishes the validated DMG and SHA-256 checksum to
[GitHub Releases](https://github.com/tsilva/agentquota/releases). The local command
only dispatches the workflow; it does not build the app. Documentation-, skill-,
and test-only changes do not create a new app release.

## Notes

- On first launch, AgentQuota checks standard Codex installation paths before `PATH` and wrapper locations, then saves the selected executable in `~/.agentquota/config.json`.
- Click the **Settings** cog, expand **Codex** and click **Change…** to select a different executable. AgentQuota keeps using the saved path on later launches.
- Codex refreshes when the menu opens, when Codex reports a quota update, every 60 seconds, or when you refresh manually.
- For Codex, “Updated” tracks quota changes or a forced refresh. For Claude, it tracks the last report.
- Each quota row shows the percentage remaining now and one forecast outcome at reset. The bar combines usage so far (solid), expected additional usage (hatched), unused quota, and projected demand over quota (hatched red). Plain labels distinguish “Used so far”, “Expected use”, and the fixed quota limit. Detailed percentages and the local reset date are available on hover.
- Forecasts use average usage since that active window began. The summary shows how much is likely to remain unused or exceed the quota; projected leftovers below 5% retain a quiet on-track state. The bar reserves space through 125% of quota, with a continuation arrow for larger forecasts. Exhausted quota and windows without valid timing show actual usage without an extrapolated forecast.
- The menu bar shows the tightest window’s remaining percentage beside a miniature usage bar with the same provider color (blue for Codex, orange for Claude), striped forecast, red overflow, and fixed quota limit as the popover. Its tooltip explains the marks and reports the highest-priority forecast across all windows. Cached Claude forecasts retain the bar with a dimmed percentage and a tooltip showing the report age. Cached readings without a projection, including stale Codex data, show a clock. Forecasts use only the current snapshot and are not persisted.
- The last successful Codex snapshot stays in memory during transient failures and becomes stale after two minutes.
- Codex reconnect attempts back off through 1, 2, 5, and 30 seconds.
- This is an unsandboxed, locally signed developer build because it must run the local Codex executable. There is no notarized public release pipeline.

## Troubleshooting

- **Codex CLI not found:** confirm `codex --version` works, then reopen Xcode and choose **Retry**.
- **Configured Codex unavailable:** open **Settings**, then choose the current Codex executable.
- **Sign-in required:** run `codex login`, finish authentication, and choose **Retry**.
- **Quota reporting unsupported:** update the Codex CLI and choose **Retry**.
- **App-server or network failure:** use **Refresh** or **Retry**; AgentQuota keeps the latest in-memory snapshot while reconnecting.

## Codex architecture

![AgentQuota architecture](../architecture.png)
