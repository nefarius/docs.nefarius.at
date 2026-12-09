# Cursor idle RAM bloat from background self-hosted workers

The investigation in this article was conducted under the following conditions:

Property | Value
---|---
Date | December 2026
Cursor version | 3.33.36 (VS Code 1.147.0, Molten engine)
Agent CLI build | `2026.12.04-3564be9` (`anysphere.cursor-agent-worker`)
OS | Windows 11 (build 26300)

## Problem

Cursor sat at **~8.6 GB Working Set (~7.2 GB Private)** across **168 processes** while completely idle with no active agent runs or project windows open.

Under **Settings → Remote Control → This Computer**, **Allow Cloud Agents to Run on this Computer** reported **Running in 10 projects** and remained stuck enabled even with **Remote Control** turned off:

![Cursor Remote Control settings showing Allow Cloud Agents to Run on this Computer stuck on while running in 10 projects](images/cursor-idle-ram/remote-control-stuck-toggle.png)

## Root cause

Inspecting the process tree, `%APPDATA%\Cursor\molten\logs\molten.log`, and `resources\app\molten\dist\engine\engine.cjs` revealed three compounding causes:

1. **Automatic background workers for closed projects.** Cursor's Molten engine automatically spawns up to **10** background `anysphere.cursor-agent-worker` Node processes (`worker start --worker-dir ...`) from the user's recent workspace roster, each holding ~170–200 MB Working Set (~1.7–1.9 GB total) just to keep a bridge connection alive to `api2direct.cursor.sh`. Earlier builds spawned workers across the entire project list before a hard cap of 10 was added:

   ```text
   [engine] self-hosted workers: not starting 48 project folders' workers past the cap of 10
   ```

2. **UI toggle overridden by a server-side feature gate.** In `engine.cjs`, the self-hosted worker controller checks the Statsig gate `internal_cloud_project_remote_control`. When that gate is `true`, `runState()` returns `"run"` unconditionally (`forced: true`), so the settings switch (`checked: enabled || forced`) stays on regardless of `remoteControlEnabled`.

3. **Eager stdio MCP pre-warming (11× multiplier).** Each background worker reads global stdio servers from `~/.cursor/mcp.json` and immediately pre-warms them (`Pre-warming local MCP servers`). Every global stdio MCP server therefore runs **11 times** at idle (10 background workers + 1 active session). On Windows, launching MCP servers through `cmd.exe`, `npx -y`, or npm shims compounds this further with long-lived `cmd.exe`, `npx-cli.js` (~72 MB each), shim (~37 MB each), and `conhost.exe` processes.

### Baseline process breakdown

Excluding the diagnostic PowerShell process, the idle Cursor process tree broke down as follows:

Component | Processes | Working Set | Private Bytes
---|---:|---:|---:
10 × `cursor-agent-worker` (main Node) | 10 | ~1,921 MB | ~2,069 MB
Global stdio MCP servers (11× `codegraph`, `rea-agents` via `npx`, `wiremcp`) + `cmd.exe` / `conhost.exe` wrappers | 149 | ~5,177 MB | ~3,552 MB
Cursor Electron (`Cursor.exe`: main, renderer, GPU, extension host, agent host, network, crashpad) | 9 | ~1,458 MB | ~1,608 MB
**Total (idle)** | **168** | **~8,557 MB** | **~7,229 MB**

Each idle worker subtree consumed **630–750 MB** Working Set while doing nothing except receiving a keepalive frame every 30 seconds.

## Fix 1: Disable background self-hosted workers

Before initializing self-hosted workers, `engine.cjs` checks an environment variable:

```js
process.env.MOLTEN_GLASS_NO_WORKER === "1"
```

When set to `1`, Cursor skips spawning all background self-hosted workers on startup even when `internal_cloud_project_remote_control` forces the UI toggle on.

=== "Windows (PowerShell / CMD)"

    ```powershell
    setx MOLTEN_GLASS_NO_WORKER 1
    ```

=== "macOS"

    ```bash
    launchctl setenv MOLTEN_GLASS_NO_WORKER 1
    ```

    `launchctl setenv` applies only to the current login session and does not survive a logout or reboot. Re-run the command after signing back in, or configure a `LaunchAgent` to run it at login.

=== "Linux"

    Export `MOLTEN_GLASS_NO_WORKER=1` in your desktop session environment (for example `~/.config/environment.d/cursor.conf` or your login profile):

    ```ini
    MOLTEN_GLASS_NO_WORKER=1
    ```

    Log out and back in (or reboot) before relaunching Cursor so the new desktop session loads the variable.

After setting the variable, **fully quit Cursor** (verify no `Cursor.exe` processes remain) and **relaunch it from the Start Menu or desktop launcher** rather than an already-open terminal holding the old environment.

Confirm the setting took effect in `%APPDATA%\Cursor\molten\logs\molten.log`:

```text
[engine] self-hosted workers off: MOLTEN_GLASS_NO_WORKER=1
```

!!! note "Impact on local features"
    Local chats, local agents, and local MCP servers continue working normally. Only the background self-hosted workers that accept remote Cloud Agent jobs on this computer are disabled. Delete `MOLTEN_GLASS_NO_WORKER` and restart Cursor if you want to re-enable them later.

## Fix 2: Remove wrapper overhead in `~/.cursor/mcp.json`

Even with background workers disabled, avoiding `cmd.exe`, `npx -y`, and npm shims for long-lived stdio MCP servers on Windows trims process count and idle memory:

- **Install `npx`-launched servers globally** (for example `npm install -g rea-agents@6.8.0`) and invoke `node.exe` directly against the package's entry script instead of `cmd.exe /d /c npx -y ...`. That removes the persistent ~72 MB `npx-cli.js` process and two `cmd.exe` wrappers per instance.
- **Invoke bundled-runtime servers directly** where applicable. For `@colbymchenry/codegraph`, pointing directly at the platform package's bundled `node.exe` with `--liftoff-only --disable-warning=ExperimentalWarning` bypasses both `cmd.exe` and the ~37 MB `npm-shim.js` process.

Example `~/.cursor/mcp.json` using direct `node.exe` invocations on Windows (for `codegraph`, either pass a fixed project path globally as shown below, or define the server in each project's `.cursor/mcp.json` so `${workspaceFolder}` resolves to that project root):

```json
{
  "mcpServers": {
    "codegraph": {
      "type": "stdio",
      "command": "C:\\Users\\<user>\\AppData\\Roaming\\npm\\node_modules\\@colbymchenry\\codegraph\\node_modules\\@colbymchenry\\codegraph-win32-x64\\node.exe",
      "args": [
        "--liftoff-only",
        "--disable-warning=ExperimentalWarning",
        "C:\\Users\\<user>\\AppData\\Roaming\\npm\\node_modules\\@colbymchenry\\codegraph\\node_modules\\@colbymchenry\\codegraph-win32-x64\\lib\\dist\\bin\\codegraph.js",
        "serve",
        "--mcp",
        "--path",
        "D:\\path\\to\\project"
      ]
    },
    "rea": {
      "command": "C:\\Program Files\\nodejs\\node.exe",
      "args": [
        "C:\\Users\\<user>\\AppData\\Roaming\\npm\\node_modules\\rea-agents\\scripts\\rea.mjs",
        "mcp"
      ]
    }
  }
}
```

## Optional: Disable MCP pre-warming only inside workers

If you want to keep self-hosted workers running (without `MOLTEN_GLASS_NO_WORKER=1`) while stopping them from pre-warming heavy local MCP servers, each worker runs with `CURSOR_DATA_DIR` set to its own isolated directory:

```text
%APPDATA%\Cursor\User\globalStorage\anysphere.cursor-agent-worker\worker-data\<worker-name>\
```

Before pre-warming, the worker reads `mcp-disabled.json` from `<CURSOR_DATA_DIR>\projects\<project-slug>\mcp-disabled.json`, which is separate from `~/.cursor/projects/...` used by the interactive IDE. Writing a JSON array of server names there stops those workers from spawning local MCP servers while keeping every MCP server enabled in normal local chats:

```json
[
  "codegraph",
  "wiremcp",
  "rea"
]
```

## Measured results

Stage | Processes | Background workers | Working Set | Private Bytes
---|---:|---:|---:|---:
Baseline (before) | 168 | 10 | 8,557 MB | 7,229 MB
After MCP wrapper cleanup + worker `mcp-disabled.json` | 39 | 10 (no MCPs) | 3,786 MB | 3,828 MB
After `MOLTEN_GLASS_NO_WORKER=1` | 17 | 0 | 2,094 MB | 2,260 MB

With `MOLTEN_GLASS_NO_WORKER=1` active, the remaining 17 processes are only Cursor itself (`8 Cursor.exe`), the active agent host + single set of local MCP servers (`5 node.exe`), and their console hosts (`4 conhost.exe`).
