# Windows: Corne host switch + monitor follow

This folder is the Windows side of the one-key host switch. Read the "Host switching and the monitor" section of the repo's `CLAUDE.md` first.

## Context (handoff from the Mac session, 2026-12-05)

- Keyboard: the Corne runs ZMK v0.3. Raise + **X** = `&host_win`, which selects **BT profile 1** and 300 ms later sends **F18** to the Windows PC.
- Monitors: see the table in `CLAUDE.md`. Windows ends up on **P2719H DP (15)** and **S2421HGF HDMI1 (17)**, using its only HDMI output. Until re-cabling it is on the P2719H's HDMI, so it is installed with `-Map "P2719H=17,S2421HGF=17"`.
- Already done and tested on the Mac: raise + Z selects the Mac profile and sends F18. The Mac LaunchAgent then sets the input to 15 with `m1ddc`. The monitor accepts DDC commands from a host that is **not** currently displayed, so the newly selected host pulls the display to itself.
- Status: installed and tested end to end on 2026-12-05 over SSH from the Mac. Raise + X pulls the P2719H to HDMI (17), and raise + Z pulls it back to the Mac. The first DDC attempt after a switch often fails while the link retrains, and the retry handles it.

## Steps on Windows

1. **Pair the Corne on profile 1.** Hold raise and press X. If profile 1 already belongs to another host, press `&bt BT_CLR` (raise + V) first. Then add the device in Windows Settings → Bluetooth.
2. **Check DDC** (the Windows PC must be connected to the monitor over HDMI):
   ```powershell
   cd <repo>\host\windows
   powershell -ExecutionPolicy Bypass -File .\corne-display-follow.ps1 -Probe
   ```
   The expected output is a line like `input 0x0F11 (active 0x11 = 17)` while Windows is on screen. "no DDC reply" means DDC/CI is off in the monitor menu, or the cable or adapter blocks it.
3. **Test a one-off switch:** `-Map "P2719H=15" -SetOnce` should send the monitor to the Mac. Then press raise + X on the Corne, or the monitor's input button, to come back.
4. **Install the listener** (no admin needed). It starts at every logon. With no `-Map`, it uses the final defaults:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\install.ps1 [-Map "P2719H=15,S2421HGF=17"]
   ```
   Log: `%LOCALAPPDATA%\corne-display-follow\corne-display-follow.log`.
5. **End-to-end test:** with the Mac on screen, press raise + X. The monitor should switch to HDMI, and the log should show `F18 received: switched monitor to input 17`. Then press raise + Z, and the Mac should pull the monitor back.

## Notes

- `-Devices "25A7:2420"` (installer default) also pulls the monitors when the Akko 5075B Plus connects over BLE, since it keeps only one host connected at a time. `-Devices ""` listens for F18 only. See `CLAUDE.md`.

- If `RegisterHotKey(F18) failed` appears, another program has grabbed F18.
- The script sends the input command to every DDC-capable monitor that Windows sees. A laptop's internal panel simply does not reply.
- Uninstall: `Unregister-ScheduledTask -TaskName corne-display-follow -Confirm:$false`.
