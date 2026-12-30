# Possible Exit Codes

Various success or error states can be inferred from the process exit code.

## Success states

!!! note "Can be overridden"
    Some of those can be overridden with [`--override-success-code` switch](Command-Line-Arguments.md#-override-success-code-code).

Code | Description
---|---
`200` | The [`--install`](Command-Line-Arguments.md#-install)/[`--uninstall`](Command-Line-Arguments.md#-uninstall) command finished successfully.
`201` | The updater handed off to the self-update process. This indicates handoff started, not that binary replacement has already succeeded.
`202` | The installed product is up to date.
`203` | The update got installed successfully.
`204` | The user chose to postpone the update right now.
`205` | The user postponed the update and 24 hours since then haven't yet passed.
`206` | The [`--purge-postpone`](Command-Line-Arguments.md#-purge-postpone) command finished successfully.
`207` | A new updater process was successfully created from a temporary location.
`209` | The watched product was still running after the maximum wait period ([`productBusyDetection`](Local-Configuration.md#productbusydetection)); nothing was shown or installed. The next scheduled or logon invocation will retry. Also returned when a logoff or shutdown arrives during the wait.

!!! note "Exit code 208 is reserved"
    `208` (`NV_S_CLOSED_WHILE_UPDATER_RUNNING`) is defined as a constant but is not currently returned as a process exit code. It is used internally as a setup-task result sentinel. Setups that are interrupted due to user cancellation or process exit report via `109` instead.

## Error conditions

Code | Description
---|---
`100` | Failed to parse [command line arguments](Command-Line-Arguments.md).
`101` | Failed to register autostart entry.
`102` | Failed to (re-)create scheduled task.
`103` | Failed to extract self-updater component.
`104` | Failed to request or process the update server response.
`105` | Failed to detect installed product version.
`106` | The user session is currently busy (e.g. a full-screen game or presentation is running) and the updater is running in a silent mode. This check is only performed in silent runs (`--background`, `--autostart`, `--silent`, `--silent-update`); interactive runs always show the window regardless of session state.
`107` | The selected release could not be downloaded (network error, timeout, or all retries exhausted). Check the updater log for the attempted URL and transfer error.
`108` | The verified setup process could not be started (e.g. the downloaded file is missing or cannot be executed).
`109` | Setup failed (non-success exit code), or the updater could not prepare or apply the setup payload. Check the updater log for the installer or Windows error.
`110` | The [`--purge-postpone`](Command-Line-Arguments.md#-purge-postpone) command encountered a registry error. An empty or absent postpone entry is not an error — the command exits `206` in that case.
`111` | Failed to terminate the process specified via [`--terminate-process-before-update`](Command-Line-Arguments.md#-terminate-process-before-update-handle).
`112` | Two or more specified [command line arguments](Command-Line-Arguments.md) were incompatible with each other. Currently this only occurs when `--temporary` is combined with any silent-mode flag (`--silent`, `--background`, `--autostart`, or `--silent-update`).
`113` | The updater file name contains some invalid sequences.
`114` | Failed to create the Direct3D 11 rendering device (display driver issue or insufficient GPU).
`115` | The downloaded payload does not match the manifest checksum. See [Download Integrity](Download-Integrity.md).
`116` | Payload signature verification failed under the active policy, or (when [`--strict-verification`](Command-Line-Arguments.md#-strict-verification) is active) a release lacked a required SHA-256 `checksum`. See [Signature Verification](Signature-Verification.md) and [Download Integrity](Download-Integrity.md).
`117` | The verified publisher certificate did not match the configured pin. See [Signature Verification](Signature-Verification.md).
`118` | Manifest Ed25519 signature verification failed when manifest signing is enabled at build time (`NV_MANIFEST_PUBLIC_KEY` defined) — the `.minisig` sidecar was missing, could not be fetched, or had an invalid signature. See [Signature Verification](Signature-Verification.md).
`119` | The manifest was rejected by the persisted rollback policy (`manifestVersion` downgrade detected). See [Signature Verification](Signature-Verification.md).
`123` | The temporary updater (`--temporary`) could not authenticate the parent process or complete the handoff.
`124` | [`--install --machine-wide`](Command-Line-Arguments.md#-machine-wide) or `--uninstall --machine-wide` was requested from a process that is not an elevated Administrator or `SYSTEM`. Re-run from an elevated prompt or installer.
`125` | [`--install --machine-wide`](Command-Line-Arguments.md#-machine-wide) or `--uninstall --machine-wide` was requested from an updater path that is not administrator-protected on the Windows system drive, or that contains a reparse point. Install the updater under an administrator-owned directory such as `Program Files` and retry.

### Previously reserved granular codes {: #reserved--not-yet-individually-emitted }

!!! note
    Codes `111`, `115`, `117`, `118`, and `119` were formerly listed here as reserved and are now individually emitted as documented in [Error conditions](#error-conditions) above.
