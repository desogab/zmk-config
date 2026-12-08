# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Primary source: ZMK documentation

The official ZMK docs are the primary knowledge base for every change in this repo: behaviors, Kconfig, build, flashing and troubleshooting. Look up the relevant page before proposing or editing anything, and cite the URL. Do not rely on memory or forum posts when the docs cover the topic.

- Match the docs to the pinned ZMK release. `config/west.yml` and the workflow ref both pin **`v0.3`**, which is Zephyr 3.5 with the board name `nice_nano_v2`. Use the versioned docs at `https://v0-3-branch.zmk.dev/docs/`. `https://zmk.dev/docs` documents `main` (Zephyr 4.1, board name `nice_nano//zmk`, HWMv2), and parts of it do not apply here.
  - When the docs are unclear, check the ZMK source at the tag: `https://github.com/zmkfirmware/zmk/tree/v0.3.0/app`. The Corne shield is in `app/boards/shields/corne/`.
  - Bump `west.yml` `revision` and the `build-user-config.yml@` ref in `.github/workflows/build.yml` **together**. Moving to Zephyr 4.1 / `main` also means renaming the boards in `build.yaml` (see `https://zmk.dev/blog/2025/12/09/zephyr-4-1`).
  - The ZMK revision does not pin Zephyr exactly. ZMK's `app/west.yml` tracks the `v3.5.0+zmk-fixes` branch head, so two builds of the same config can differ.
- Tag `zmk-2024-05-pinned` marks the last config on ZMK `4dfc45d4` (2024-05-03). That pin was added on 2024-07-04 during an OLED display / split pairing problem on ZMK `main`. After any upgrade, test the display and the split pairing first.

Key pages: user setup and flashing (`/docs/user-setup`), config layout (`/docs/config`), connection issues and `settings_reset` (`/docs/troubleshooting/connection-issues`), USB logging (`/docs/development/usb-logging`), local toolchain (`/docs/development/local-toolchain/build-flash`), Studio (`/docs/features/studio`), behaviors (`/docs/keymaps/behaviors/...`).

## What this is

A ZMK firmware user config for a wireless split Corne keyboard with `nice_nano_v2` controllers and the stock `corne_left` and `corne_right` shields. The repo contains the keymap, firmware configuration, custom OLED screens, and host scripts for switching monitor inputs.

## Building

There is no local toolchain or build script. Firmware is built only by GitHub Actions (`.github/workflows/build.yml`), which calls ZMK's reusable `build-user-config.yml@v0.3` on every push, PR or manual dispatch. It builds one artifact per entry in `build.yaml`: left, right, and `settings_reset`. To test a change, push it and download the `.uf2` files from the workflow run's artifacts. Flash each half separately.

- `build.yaml` is the build matrix. Add `snippet`, `cmake-args` or `artifact-name` per entry to make variants.
- **The repo is the single source of truth for the keymap.** The user decided not to use ZMK Studio: all changes go through `config/corne.keymap` and `config/corne.conf`, then CI, then flashing. Do not suggest Studio for edits. To bring it back, add an entry with `snippet: studio-rpc-usb-uart` and `cmake-args: -DCONFIG_ZMK_STUDIO=y` (see the v0.3 Studio docs). If a Studio build is ever flashed again, its saved changes override the keymap until 'Restore Stock Settings'.
- `zephyr/module.yml` registers the repo as a Zephyr module. It exposes the custom devicetree binding under `dts/bindings/behaviors/` and the OLED code through `zephyr/CMakeLists.txt`.

## Testing on the keyboard (macOS host)

All config is compile-time, so every change takes three steps: rebuild, flash, test. Neither `west`, Docker nor `gh` is installed on this machine, so the loop runs through CI.

1. Push, or run the workflow with `workflow_dispatch`. Download the `firmware` artifact from the Actions tab and unzip it to get `corne_left-nice_nano_v2-zmk.uf2` and `corne_right-...uf2`.
2. Connect the **left** half by USB-C and double-tap its reset button. It mounts as a UF2 drive under `/Volumes/` (normally `NICENANO`). Copy the left `.uf2` onto it. For a full backup of the current firmware, first copy `CURRENT.UF2` off that drive. The board reboots and unmounts by itself, and macOS may complain about the eject, which is harmless.
3. Repeat for the right half, but only when the change affects it. Keymap and behavior logic runs on the central (left) half, so keymap-only changes usually need only a left flash. Kconfig or hardware changes need both.
4. Test with the left half on USB. While USB is connected, output goes over USB by default. Use `&out OUT_BLE` to test Bluetooth while plugged in.

Debugging:

- **USB logging:** add a temporary `build.yaml` entry for `corne_left` with `snippet: zmk-usb-logging` and `artifact-name: corne_left_logging`. Flash it, then run `ls /dev/tty.usbmodem*` and `sudo cu -l /dev/tty.usbmodemXXXX` (or `tio` from Homebrew). Remove the entry afterwards, because logging uses more battery.
- **Halves not pairing, or a controller swapped:** flash `settings_reset` on both halves, then flash the normal firmware. Reset both halves at about the same time. Forget the keyboard in macOS Bluetooth settings and pair it again. This erases BT profiles.
- **macOS shows the keyboard as connected but it doesn't type:** remove it in macOS Bluetooth settings, press `&bt BT_CLR` (raise layer) on that profile, and pair again.

## Files

- `config/corne.keymap`: devicetree keymap. It holds the `macros` node and the `keymap` node with four layers, and each layer's index matters:
  - 0 `default_layer`: QWERTY with mod-taps on the outer left column (`&mt LCTRL TAB`, `&shift_caps LSHFT CAPSLOCK`). The Shift tap sends a 120 ms Caps Lock pulse for macOS.
  - 1 `lower_layer` (hold `&mo 1`): numbers, arrows, tmux macros, and `&tog 3` to latch the function layer.
  - 2 `raise_layer` (hold `&mo 2`): symbols, the host-switch macros `&host_mac` / `&host_win` / `&host_linux` (on Z/X/C), BT clear, and desktop switching (`LG(LC(LEFT/RIGHT))`, which is the Windows shortcut).
  - 3 `function_layer`: F-keys. It is entered only through the `&tog 3` toggle and left with `&to 0`.
- `config/corne.conf`: Kconfig. Sleep after 1 hour idle, +8 dBm BT TX power, custom OLED screens enabled.
- `display/corne_status.c`: portrait OLED screens. The left shows the selected host, active layer, Caps Lock, held modifiers and battery. The right receives the selected host icon over the split BLE link and shows its own battery. The left icon fill shows the host connection. The right icon fill shows the split connection. Flash both halves when changing the icon relay.

## Keymap conventions

- Each layer is a 42-key grid: three rows of 12, then a thumb row of 6. Keep the column alignment when editing, because the bindings are positional.
- The tmux macros (`tmux_1`…`tmux_5`) send `Ctrl+A` then a digit, using the `&macro_press` / `&macro_release` pattern. Copy that structure for new macros. Earlier commits fixed bugs in the release half.
- The macros still carry `label` properties, which the keymap-editor web app adds. Newer ZMK no longer needs them.
- Commit subjects in history are short and informal (e.g. `add lAlt right kb`, `macro fix`).

## Host switching and the monitor (host/)

Target setup: two Dell monitors and three hosts. BT profiles are 0 = Mac, 1 = Windows, 2 = Linux. Each host sets **each monitor** to the input it is plugged into (VCP 0x60: DP 15, HDMI/HDMI1 17, HDMI2 18):

| Host | Dell P2719H (DP, HDMI) | Dell S2421HGF (DP, HDMI1, HDMI2) |
|---|---|---|
| Mac | HDMI = 17 | DP = 15 |
| Windows (has only one HDMI output) | DP = 15 | HDMI1 = 17 |
| Linux | none | HDMI2 = 18 |

These are the repo defaults (`host/macos/install.sh`, `host/windows/install.ps1`). As of 2026-12-06 both monitors are cabled this way, and the Mac and Windows run these defaults. Both hosts read both monitors over DDC, including the Mac over the P2719H's HDMI.

- The keyboard cannot speak DDC/CI, because it has no wire to the monitor. Each host switches the monitor itself.
- ZMK keeps **all bonded hosts connected** and `BT_SEL` only changes which one gets reports. Hosts never see a connect event on a profile switch, which was verified on macOS, so host-side "on connect" detection does not work.
- The approach: the `host_*` macros do `&bt BT_SEL n`, wait 300 ms, then `&kp F18`. Each host listens for F18 and sets the monitor to **its own** input. The Dell accepts DDC commands from a host that is not currently displayed, which was verified with `m1ddc` on the P2719H.
- **Akko 5075B Plus** (second keyboard, stock firmware, BT `5075BP-1/2/3`, VID:PID `25A7:2420`, same profile order as the Corne). It cannot send F18, but unlike ZMK it keeps **only one host connected**: switching profile disconnects the old host and connects the new one (verified on macOS, 2026-12-07). So each agent also pulls the monitors when the Akko **connects** to that host (`--device 25A7:2420` on macOS through an IOKit `IOHIDDevice` match notification; `-Devices "25A7:2420"` on Windows through `Win32_DeviceChangeEvent` plus the presence of its `HID\{00001812...}` BLE HID devnodes). Both are installer defaults. A device already connected when the agent starts does not pull. Side effect: an Akko waking from sleep on a host's profile reconnects and pulls the monitors to that host. Tested end to end on the Mac and Windows on 2026-12-07 (Windows must watch removals too, or the second connect is missed). Linux also works since 2026-12-07, set up by the company machine's own Claude from a prompt; its listener is not in the repo.
- Rules are `MODEL=INPUT`, matched case-insensitively against the monitor's EDID name: `m1ddc display list` on the Mac, `WmiMonitorID` on Windows. A monitor with no rule is left alone, and the monitors are switched in parallel.
- Status (2026-12-06): Mac, Windows and Linux all work end to end with both monitors. A switch takes about 1–3 s because the first DDC write often fails while the video link retrains, then the confirm-and-retry loop (1.5 s steps) completes it.
- macOS: `host/macos/corne-display-follow.swift`, installed by `host/macos/install.sh [RULE...]`. It builds the program with `swiftc` into `~/.local/bin`, and the LaunchAgent `local.corne-display-follow` logs to `~/Library/Logs/corne-display-follow.log`. It uses a Carbon global hotkey, which needs no Input Monitoring permission, and calls `m1ddc` (`brew install m1ddc`). Dell reports the input as `0xNNVV`; the low byte is the active input.
- Windows: `host/windows/corne-display-follow.ps1` (native `RegisterHotKey` + DDC via `dxva2.dll`, no extra apps), installed as a logon Scheduled Task by `host/windows/install.ps1 [-Map "MODEL=INPUT,..."]`. The installer also ends the previous instance, since a stale one keeps the F18 hotkey (error 1409). The task runs via `conhost.exe --headless`, because `-WindowStyle Hidden` alone flashes a PowerShell window. It was installed and **tested end to end on 2026-12-05** on the user's Windows 11 PC (`ssh desogab@192.168.68.100`; the default SSH shell is PowerShell 7). The installed copy is in `%LOCALAPPDATA%\corne-display-follow\`, where the log also lives.
  - Commands run over SSH run in session 0 and **cannot see the monitor or the hotkey**. To test DDC or a simulated keypress, run a one-off Scheduled Task with an `Interactive` principal, which runs in the user's console session, and read its output from a file. Write the test scripts locally and `scp` them over; inline quoting through bash, SSH and PowerShell breaks easily.
- Linux (a company Ubuntu/GNOME machine, **no SSH**, so its own Claude session does the setup): `host/linux/corne-display-follow.sh` (ddcutil), installed by `host/linux/install.sh`, which binds F18 as a GNOME custom shortcut via gsettings. Steps and troubleshooting: `host/linux/README.md`. **Working since 2026-12-06**, but the company machine's own Claude set it up from a short typed request, not from these files. Its script may differ from the repo copy: ddcutil, S2421HGF → 18 with confirm/retry, and a GNOME F18 shortcut.
