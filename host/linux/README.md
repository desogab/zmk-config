# Linux: Corne host switch + monitor follow

This is the Linux side of the one-key host switch. Read the "Host switching and the monitor" section of the repo's `CLAUDE.md` first.

## How it works

- Raise + **C** on the Corne runs `&host_linux`. It selects **BT profile 2** (the OLED shows "3") and 300 ms later sends **F18** to this PC.
- A **desktop keyboard shortcut** bound to F18 runs `corne-display-follow.sh`. The script uses `ddcutil` to set the **Dell S2421HGF** to **HDMI2 (VCP 0x60 = 18)**. This PC is connected only to that monitor, so the Dell P2719H stays on whichever host showed it before.
- The Dell accepts DDC commands from a host that is not currently displayed. This was verified on both monitors from the Mac and Windows, so the newly selected host can pull the display to itself.
- The Mac (raise + Z) and Windows (raise + X) already work. Each pulls both monitors to its own inputs.

## Steps (company machine: no SSH; done locally)

1. **Corne:** it must already be paired with this PC on profile "3" (raise + C).
2. **Install ddcutil.** This needs admin; if sudo is not allowed, ask IT.
   - Debian/Ubuntu: `sudo apt install ddcutil`
   - Fedora: `sudo dnf install ddcutil`
3. **I2C access without root.** Run `ddcutil detect`. If it reports permission errors, or "No displays found" under a normal user:
   - `sudo modprobe i2c-dev`, and make it persistent with `echo i2c-dev | sudo tee /etc/modules-load.d/i2c-dev.conf`
   - `sudo usermod -aG i2c $USER`, then log out and back in. Recent ddcutil packages ship a udev rule that gives the active user access, which may make this unnecessary.
   - Expected: a display whose `Monitor:` line contains `S2421HGF`.
4. **Test the script by hand** (with the Mac or Windows on screen):
   ```sh
   chmod +x host/linux/corne-display-follow.sh
   host/linux/corne-display-follow.sh        # should switch the S2421HGF to HDMI2
   tail ~/.local/state/corne-display-follow.log
   ```
   Then press raise + Z on the Corne to give the screen back to the Mac.
5. **Install it and bind F18 in GNOME.** One command creates the custom shortcut and keeps any existing ones:
   ```sh
   host/linux/install.sh            # binding F18 -> corne-display-follow.sh S2421HGF=18
   ```
   Check it under Settings → Keyboard → Keyboard Shortcuts → Custom Shortcuts ("Corne display follow"). If F18 does not trigger it, reinstall with `host/linux/install.sh XF86Launch9`, or edit the shortcut in the GUI and press raise + C to capture the key.
6. **End-to-end test:** with the Mac on screen, press raise + C. The S2421HGF should switch to HDMI2, and the log should show `switched to input 18`. Raise + Z or raise + X should then pull it back.

## Troubleshooting

- `no DDC displays found`: an i2c permission problem (step 3), or DDC/CI is off in the monitor menu (Dell: Others → DDC/CI).
- The shortcut does nothing: run the script from a terminal to separate a shortcut problem from a DDC problem. Check the log.
- The input value differs: `ddcutil --display N getvcp 60` while Linux is on screen shows the real value. Pass it as `S2421HGF=<n>` in the shortcut command.
