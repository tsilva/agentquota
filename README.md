<p align="center">
  <img src="logo.png" alt="AgentQuota" width="280" />
  <br />
  <!-- repo-tagline:start -->
  <strong>🤖 See Codex and Claude quotas at a glance 📊</strong>
  <!-- repo-tagline:end -->
</p>

<p align="center">
  <a href="https://github.com/tsilva/agentquota/actions/workflows/ci.yml?query=branch%3Amain"><img src="https://img.shields.io/github/actions/workflow/status/tsilva/agentquota/ci.yml?branch=main&amp;label=CI" alt="CI workflow status on main" /></a>
  <a href="https://github.com/tsilva/agentquota/releases/latest"><img src="https://img.shields.io/github/v/release/tsilva/agentquota?label=Release" alt="Latest GitHub release" /></a>
  <a href="https://github.com/tsilva/agentquota/blob/main/AgentQuota.xcodeproj/project.pbxproj"><img src="https://img.shields.io/badge/macOS-26%2B-blue" alt="macOS 26+" /></a>
  <a href="https://github.com/tsilva/agentquota/blob/main/LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue" alt="MIT license" /></a>
</p>

AgentQuota shows your remaining Codex and Claude Code quotas in the macOS
menu bar. Compare both providers, or choose one to see individual limits,
reset times and a forecast based on your current pace.

## Get started

1. On an Apple silicon Mac running macOS 26 or later, download the
   [latest DMG](https://github.com/tsilva/agentquota/releases/latest)
   and drag AgentQuota to Applications. Claude Code support starts in v1.6.0.
2. For Codex, install the Codex CLI and run `codex login`. For Claude, sign
   in to Claude Code, click the **Settings** cog and [choose a trusted
   folder](docs/usage.md#connect-claude-code) to check usage every minute.
3. **All providers** opens by default. Select a provider to keep
   its tightest quota window in the menu bar.

Open **Settings** and expand **Codex** to change its executable. The
[usage guide](docs/usage.md) explains forecasts, refresh timing and troubleshooting.

## License

[MIT License](LICENSE).
