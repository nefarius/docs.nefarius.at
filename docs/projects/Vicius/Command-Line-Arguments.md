# Command Line Arguments

The default behaviour of the updater if invoked without any CLI arguments is to display the main window if updates are found or message dialogs in case of errors. The following CLI switches are supposed to be used for setting up the updater on the consumer system and customizing it.

## Common

### `--install`

Typically called only once when the bundled product gets installed. Performs self-registration in current users' autostart and daily runs via Task Scheduler, and extracts the embedded self-updater component. Errors will be logged but the user will not be actively notified. Check the exit code for potential error cases.

!!! important "Beware of the target directory permissions"
    If your updater instance gets deployed into a restricted directory (like `Program Files`) this command needs to be invoked with administrative privileges or some steps requiring write-permissions will fail.

!!! warning "Prerequisite for self-updating feature"
    The install routine must be run at least **once** or the self-update feature will not be available.

!!! warning "Beware of parent path changes"
    If the updater executable is moved to a different location, this command needs to be issued again at least once.

#### `--no-scheduled-task`

Can be used in conjunction with the [`--install`](#-install) switch to skip the creation of the Scheduled Task. Useful if you rather wish to invoke the updater via your own mechanism, like a button in your product or whatever event works best for you.

#### `--no-autostart`

Can be used in conjunction with the [`--install`](#-install) switch to skip registering in the current users autostart. Useful if you rather wish to invoke the updater via your own mechanism, like a button in your product or whatever event works best for you.

#### `--override-success-code <code>`

Can be used in conjunction with the [`--install`](#-install) and [`--uninstall`](#-uninstall) switch to override the default success exit code with the user-specified value. Useful if the calling process can not be configured to treat any other value than e.g. 0 as a success.

#### `--machine-wide`

Can be used with [`--install`](#-install) or [`--uninstall`](#-uninstall) to register or remove autostart and the daily Scheduled Task for every interactive user on the machine, instead of only the current user.

- `--install --machine-wide` writes `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Run` (64-bit view) with `"<updater>" --autostart --no-scheduled-task`, and creates one Scheduled Task that runs as `BUILTIN\Users` (`S-1-5-32-545`) in each interactive session.
- `--install --machine-wide` also removes the current user's leftover `HKCU` Run value for the same updater name, then recreates the shared Scheduled Task as machine-wide. Other users' per-user Run values are left in place and must be cleaned separately if they should not keep launching `--autostart`.
- `--uninstall --machine-wide` removes that machine-wide Run value and Scheduled Task. A missing value or task is not an error.
- A per-user `--uninstall` removes only the current-user `HKCU` Run value and leaves both the machine-wide `HKLM` Run value and machine-wide Scheduled Task in place.
- The process must already be elevated (Administrator or `SYSTEM`). Unelevated callers exit with [`124`](Exit-Codes.md) (`NV_E_ELEVATION_REQUIRED`) and do not change registration.
- The updater must already be installed on an administrator-protected path on the Windows system drive, with no reparse points along the installation path. Callers that fail this check exit with [`125`](Exit-Codes.md) (`NV_E_MACHINE_WIDE_PATH`) and do not change registration.
- [`--no-autostart`](#-no-autostart) and [`--no-scheduled-task`](#-no-scheduled-task) still skip the corresponding machine-wide step.
- Without `--machine-wide`, `--install` and `--uninstall` keep the existing per-user `HKCU` Run key and current-user Scheduled Task.

### `--uninstall`

Removes the autostart registration and deletes the scheduled task job. Pass [`--machine-wide`](#-machine-wide) to remove a machine-wide registration; a per-user `--uninstall` removes only the current-user `HKCU` Run value and leaves both the machine-wide `HKLM` Run value and machine-wide Scheduled Task in place. The process will exit after these tasks finished successfully or on error.

### `--skip-self-update`

Skips the self-update procedure, even if a newer version is available.

### `--silent`

Suppresses TaskDialog popups (error messages, "up to date" notices, and UAC prompts). The main update notification window is **still shown** if updates are found. For a fully headless run that also performs the download and install without any UI, use [`--silent-update`](#-silent-update) instead.

Check the app [exit code](Exit-Codes.md) for status details.

### `--silent-update`

Suppresses any UI, downloads and invokes the latest release found and exits afterwards.

Does nothing if the product is already up to date.

!!! important "Check exit codes for success or errors"
    This flag is most useful if you decide to trigger updates directly from your own application.  
    Make sure to check the [exit code](Exit-Codes.md) to react to possible errors during the update procedure.

### `--ignore-busy-state`

Ignores if the user session is busy and displays the main window if updates were found. This flag is only relevant in silent modes (`--background`, `--autostart`, `--silent`, `--silent-update`), because interactive runs always show the window regardless of session state.

### `--ignore-product-in-use`

Skips the [product-busy detection gate](Local-Configuration.md#productbusydetection) and shows the update notification dialog immediately, even if the watched product is currently running. Has no effect when `productBusyDetection` is not configured.

### `--log-level <value>`

Alters the default logging level (`info`) to the provided `<value>`.

Possible values are: `trace`, `debug`, `info`, `warn`, `err`, `critical` or `off`.

### `--log-to-file <value>`

Logs to the file specified in `<value>` in addition to the default debug sink.

!!! warning "Ensure the target path is writable"
    Bear in mind that the log file path needs to be writable for the user executing the updater. It will fail silently if it couldn't write to the specified file. See [Logging](Logging.md) article for more details.

### `--server-url`

!!! warning "Only available in DEBUG builds"
    This switch is intended to only work with DEBUG builds as it opens up a huge security problem if distributed to production systems. Any malicious process could attempt to direct the updater to a malignant server trying to then download and execute a payload that might further infect the target machine.

Overrides all other [Server Discovery](Server-Discovery.md) methods. Useful to quickly switch to different update configurations while testing the local debug build. The value is ignored in RELEASE builds, if set.

### `--channel <value>`

Specifies an alternate update channel to use. This value will be inserted into the server URL template e.g. `manufacturer/product/channel` which allows the caller to switch between [remote updater configurations](Remote-Configuration.md) when invoking the updater manually. This can be used to deliver different update mechanisms for Beta or VIP users etc.

??? info "Remarks for v1.8.876 and below"
    In versions **above** v1.8.876, there is no validation of this parameter; server-side validation is assumed to be sufficient.

    In **v1.8.876 and below**, the value can be any alphanumeric string **excluding** the following characters:

    - `'/'` (forward slash)
    - `'\'` (backslash)
    - `' '`&nbsp;(space)
    - `.` (period)
    - `2` (the number 2)

    Server-side path validation should still be used with earlier versions of the client.

### `--add-header <name=value>`

Allows for adding one or more additional HTTP headers to be added to the update server request. This can be used in conjunction with a backend application server to influence delivery of the [remote configuration](Remote-Configuration.md) based on certain custom client parameters.

This parameter can be specified multiple times with different name-value-pairs. For example:

```bash
--add-header CustomerId=rZnZzZu9wH --add-header ProcessorVendor=AMD --add-header IsVIP=true
```

### `--ignore-postpone`

Ignores the check if we are in an active postpone period, if specified. Does nothing if there is no active postpone period.

### `--purge-postpone`

Deletes the registry-backed postpone data, if present.

### `--terminate-process-before-update <handle>`

An optional [handle](https://learn.microsoft.com/en-us/windows/win32/sysinfo/about-handles-and-objects) to a process object to terminate before the update starts. See [this article](Terminate-Process-before-Update.md) for details.

### `--local-version <version>`

Overrides the [detected local product version](Product-Detection.md) if no detection method was specified in either the local or server-provided configuration.

### `--force-local-version <version>`

Overrides the [detected local product version](Product-Detection.md). This value trumps any product detection method specified in either local or server-provided configuration.

### `--strict-verification`

Activates a client-side hardened verification mode. Has three effects:

1. **SHA-256 checksum required** — the selected release must provide a SHA-256 `checksum` field in the [remote configuration](Remote-Configuration.md). Missing checksums, as well as `MD5` and `SHA1` digests (even if they match), are rejected after download with exit code `116`; a mismatched SHA-256 digest exits with code `115`.
2. **Server cannot downgrade security** — the signature verification settings (`signatureVerificationMode`, `signaturePolicy`, `signatureStrategy`, `signatureConfig`) from the server's `shared` section are ignored. Only values already present in the local configuration or baked into the build apply.
3. **Minimum security floor** — if the merged `signatureVerificationMode` is `WhenPresent` or `Disabled`, it is silently upgraded to `Required`; if `signaturePolicy` is `Relaxed`, it is upgraded to `Strict`. Strict publisher comparison requires a usable local publisher pin; an empty pin configuration does not satisfy it.

See [Signature & Manifest Verification](Signature-Verification.md) for full details on the verification pipeline.

## Internal

!!! warning "Beware of altering"
    The following arguments are set or removed by other [common](#common) commands and should not be altered by the user.

### `--autostart`

Performs tasks on user logon like checking self-integrity and searching for updates.

### `--background`

Tells the updater it's run by Task Scheduler. It will not display any UI except when an update has been found. Errors will be logged but the user will not be actively notified.

### `--temporary`

Tells the updater it's run as a temporary child process to avoid blocking an in-progress setup procedure by locking the origin file. If this flag is present, certain commands (like `--install`) are ignored.

!!! warning "Incompatible with silent-mode flags"
    Combining `--temporary` with any silent-mode flag (`--silent`, `--background`, `--autostart`, or `--silent-update`) is not supported. The updater will abort at startup and exit with code `112`.

## Self-Updater

The following parameters are passed from the main updater process to the self-updater module.

They can not be altered by the user.

!!! info "Forwarded common arguments"
    `--silent` and [`--log-level`](#-log-level-value) are always forwarded from the parent process and apply identically inside the self-updater module.

### `--pid`

The Process ID of the parent updater process that invoked the self-update module.

### `--url`

The primary download URL of the latest updater executable. Redirects are supported.

### `--path`

The absolute path to the local updater executable that will be replaced.

### `--checksum <value>`

The expected hash digest (lowercase hex string) of the downloaded updater binary. The self-updater verifies this before swapping the binary into place. Populated from the `latestChecksum` field in the [remote configuration](Download-Integrity.md#self-updater-checksum). Omitted when no checksum was provided server-side.

### `--checksum-alg <value>`

The hashing algorithm to use when verifying `--checksum`. Possible values: `SHA256`, `SHA1`. Defaults to `SHA256` when omitted.

!!! warning "MD5 not supported by the self-updater"
    Although the main updater supports `MD5` for release checksums, the self-updater module only accepts `SHA256` and `SHA1`. Specifying `MD5` for `latestChecksum` in the remote configuration will cause self-updater verification to fail.

### `--mirror-url <url>`

A fallback download URL used if the primary `--url` fails. May be specified multiple times, once per mirror. Populated from the `latestMirrorUrls` array in the remote configuration.

### `--proxy <url>`

An explicit HTTP proxy URL (e.g. `http://proxy.corp:8080`) forwarded from the network configuration. Only present when a proxy is explicitly configured.

### `--no-proxy`

Forces a direct connection for the self-updater download, overriding any environment-variable proxy. Forwarded when the network configuration sets `ProxyMode::None`.

### `--doh-url <url>`

A DNS-over-HTTPS resolver URL forwarded from the network configuration.
