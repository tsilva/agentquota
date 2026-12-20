## PROJECT PURPOSE

AgentQuota gives Codex and Claude Code users a macOS menu-bar view of their current quotas and connection states.

## PROJECT REQUIREMENTS

### Provider quotas

- Track Codex and Claude Code independently and let users switch providers from a dropdown.
- Open on **All providers** by default. Group compact quota bars by provider and let users open each provider’s details from its row.
- Show the available quota windows and reset times for each provider.
- Use the Settings cog as the single entry point for provider configuration. Keep the provider dropdown for switching views.
- Show one expandable row per provider with its connection status. Open Claude Code first and keep About and Quit in the Settings title bar menu.
- Let users pause Claude checks without forgetting the trusted folder. Preserve the pause across launches and keep the optional status line independent.
- When configured, refresh Claude usage every 60 seconds and on manual refresh. Back off after failures or rate limits and retain the last valid report.
- Keep forecasts visible for cached Claude Code reports until each window resets. Identify cached data and retain the original report time.

### Codex executable

- On first launch, AgentQuota must prefer the default Codex executable over wrapper executables, persist its stable path under `~/.agentquota/`, and reuse that path on later launches.
- AgentQuota settings must let the user select and persist a different Codex executable.
