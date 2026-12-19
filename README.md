<p align="center">
  <img src="logo.png" alt="AgentQuota" width="280" />
  <br />
  <!-- repo-tagline:start -->
  <strong>🤖 Know your Codex quota at a glance 📊</strong>
  <!-- repo-tagline:end -->
</p>

<p align="center">
  <a href="https://github.com/tsilva/agentquota/actions/workflows/ci.yml?query=branch%3Amain"><img src="https://img.shields.io/github/actions/workflow/status/tsilva/agentquota/ci.yml?branch=main&amp;label=CI" alt="CI workflow status on main" /></a>
  <a href="https://github.com/tsilva/agentquota/releases/latest"><img src="https://img.shields.io/github/v/release/tsilva/agentquota?label=Release" alt="Latest GitHub release" /></a>
  <a href="https://github.com/tsilva/agentquota/blob/main/AgentQuota.xcodeproj/project.pbxproj"><img src="https://img.shields.io/badge/macOS-26%2B-blue" alt="macOS 26+" /></a>
  <a href="https://github.com/tsilva/agentquota/blob/main/LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue" alt="MIT license" /></a>
</p>

AgentQuota shows remaining Codex quota in the macOS menu bar. Open the menu
to see individual windows, reset times, and an estimated run-out forecast.
The app reads the installed Codex CLI and keeps quota snapshots in memory.

## Get started

1. Install the Apple Silicon DMG from [GitHub Releases](https://github.com/tsilva/agentquota/releases/latest).
   You need macOS 26 and a current Codex CLI.
2. Sign in using `codex login` if needed, then open AgentQuota.
3. Click the menu-bar indicator. It shows the tightest quota window; the
   popover shows each available window and its forecast.

Use **Settings…** to select a different Codex executable and **Retry** to
reconnect. The [usage guide](docs/usage.md) explains forecast states,
troubleshooting, and Xcode builds.

## License

[MIT License](LICENSE).
