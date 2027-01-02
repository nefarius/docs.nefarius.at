# XInput Mode Explained

## About

DsHidMini ships with "XInput Mode" by default, this article explains what that actually means and what to expect when using DsHidMini with modern games instead of emulators. Thoroughly familiarize yourself with this topic, as it avoids confusion and false bug reports about issues that are not within the power of the driver to change.

!!! tip "Click on images to enlarge"
    You can click/tap on each image and it will open in full resolution and become easier to read ❤️

!!! note "Why is this required, shouldn't it just be plug and play?!"
    DsHidMini was never intended for use with modern games to begin with, the main goal was to support (PlayStation) emulators first and foremost. I gave you modern game support nonetheless because that's just how awesome I am 😇 Unfortunately most modern game engines are less awesome under the hood in regards to controller handling. If they would *actually* use [XInput](https://docs.microsoft.com/en-us/windows/win32/xinput/getting-started-with-xinput) as it was intended, you'd be in the clear and wouldn't read these lines. Most engines are enumerating [DirectInput and XInput](https://docs.microsoft.com/en-us/windows/win32/xinput/xinput-and-directinput) together in a more or less (mostly less) successful way. This can lead to detection and layout issues with DsHidMini. Worry not though, read on to help yourself play your favorite game nonetheless ✨

## Troubleshooting suggestions

### Double-check you're running in the correct Mode

This may seem obvious but is amongst the most common errors. In **ControlApp** triple-check **on wired and wireless** that you're actually in XInput Mode as seen below. If you recently changed it and it appears like nothing happened **unplug/disconnect and reconnect the controller** for the settings to become active!

![ControlApp - XInput mode](images/ControlApp XInput.PNG)

### Verify Mode in Device Manager

Fire up Device Manager, change the `View` to `Devices by connection` to make discovery easier and drill down into the node `Nefarius HID Devices`. Here you need to find your controller(s) and an additional `XINPUT compatible HID device` like so:

![TODO: Replace with Device Manager screenshot (default view)](images/PLACEHOLDER-DEVICE-MANAGER-DEFAULT-VIEW.svg)

![Device Manager - View by connections](images/CBfdxUmYSe.png)

This is essential, if you don't see the highlighted device, the mode will not work. Check the installation guide again, you might have missed a step 👀

### Check controller functionality with test tools

#### Check controller in `joy.cpl`

Press the key combination ++win+r++ and enter `joy.cpl` to bring up the integrated Joystick test and open your device (name might differ on your end, it doesn't matter):

![joy.cpl](images/rundll32_xSUcO4ebpV.png)

Verify that the **layout** displayed here matches the one you see:

![joy.cpl - Controller](images/rundll32_VsrsALUZe6.png)

If it differs, you're in the wrong mode or something else is haunted 👻

#### Check controller in `SCPUser.exe`

You can download SCPUser [from here](https://github.com/nefarius/ScpToolkit/raw/master/SCPUser.exe). It's a very basic and simple XInput detection and test tool. Your controller(s) should show up like so:

![SCPUser XInput Test Tool](images/SCPUser_K8QFXdrmxG.png)

#### Check controller in Web Browser

You can also verify the controllers functionality via the [Gamepad Tester Website](https://gamepad-tester.com/). You may need to wiggle the controls a bit before it shows up like so:

![Gamepad Tester Website](images/msedge_gPmS1GWPZi.png)

## Setting up Steam

This mode will work best with games launched through Steam after you configured controller support like outlined here. Open your Steam Settings:

![Steam Menu](images/hWkon6jHKj.png)

Go to `Controller`. Older clients, like the one in the screenshots, had a separate `GENERAL CONTROLLER SETTINGS` button here:

![Steam Settings](images/M2TBRIqhL6.png)

Enable *at least* `Enable Steam Input for Xbox controllers` **and** `Enable Steam Input for generic controllers` (called Xbox Configuration Support and Generic Gamepad Configuration Support in the older client shown here):

![Steam Controller Settings](images/VoUdb3Xjqk.png)

Now after you connected your controller, it should get detected by Steam as an Xbox One Controller like shown below:

![Steam Controller detection popup](images/mpTzbVnP6k.png)

### Configure your Steam Games

Now go to your game's `Properties...`:

![Road Redemption Example](images/NKd9rKdLq0.png)

In the dialog that appears, go to `CONTROLLER` and set the override to `Enable Steam Input`. The `Steam Input status` line on the same page tells you whether it is really on for your pad ([list of the current switches](https://steamvaults.org/blog/steam-controller-double-input-two-mappers#turn-off)):

![Per-Game Controller Settings](images/7wCVPUB6dL.png)

Once the game is launched, you should see the gamepad being detected in the overlay:

![In-Game Controller Popup](images/Hocb8Ctq2Z.png)

Here's an example of the controller working like an Xbox Controller in a game with no native support for the DualShock 3 (Road Redemption):

![Road Redemption Menu Demo](images/J1LeaKZos2.gif)

!!! note "Don't expect Sony button overlays"
    This should be fairly self-explanatory but we repeat it here nonetheless: since the game "sees" only an Xbox One Controller (variant), it will show you the Xbox button layout when navigating, this is expected and can not be altered.

### Steam lists the same pad twice

Steam can show **two** "Xbox One Controller" (or similar) entries for **one** DsHidMini device in XInput mode and bind the same input twice. ControlApp still shows a single pad. This is a Steam / SDL enumeration bug when **Microsoft GameInput** and the XInput backend both claim `VID_045E` / `PID_02FF`. It is not a DsHidMini or BthPS3 defect, and it is not Bluetooth-only — wireless just hits the race more often.

Until Steam ships an SDL build that ignores GameInput when that backend is disabled, stay in XInput mode and pick one:

1. Uninstall **Microsoft GameInput** from Apps & Features. Steam then falls back to XInput-only enumeration. A game that depends on GameInput may reinstall it later.
2. In Steam, disable Steam Input for Xbox controllers (**Settings → Controller**). Steam stops binding either entry; XInput games keep talking to the pad directly, rumble included.

Switching to **SXS mode** avoids the duplicate because Steam then sees a PlayStation 3 controller, but in the tested SXS and SDF configurations Steam Input did not forward rumble to it, so it trades one problem for another; see [Steam, SXS, and rumble](Steam-SXS-Rumble.md). Changing DsHidMini serials, container IDs, or HID descriptors will not merge the two Steam entries. Background and a `controller.txt` fingerprint: [Steam GameInput duplicates](https://github.com/nefarius/DsHidMini/blob/master/docs/STEAM_GAMEINPUT_DUPLICATES.md).
