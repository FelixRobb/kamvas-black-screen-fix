# Kamvas black screen on macOS after "Window or App" screen mirroring

A fix for Huion Kamvas pen displays (and other external displays) that stay black, or
show **"Choose to Mirror or Extend Display from the menu"**, after macOS Screen
Mirroring was used in **Window or App** mode.

## Symptoms

1. The display works normally as an extended display.
2. Someone chooses Control Center → Screen Mirroring → **Window or App** and mirrors a
   single window to it.
3. When that window closes, the display goes black or shows the "Choose to Mirror or
   Extend" message, and never comes back.

The pen still moves the cursor, and the display's own info box shows a valid signal.
macOS no longer lists the display in System Settings → Displays or in Screen Mirroring.
Restarting, Safe Mode, reinstalling the driver, and other cables or ports don't help.
The same display works on Macs that never used Window or App mirroring with it.

## Cause

This is a macOS bug, not a fault in the display or the Huion driver. Window or App
mirroring puts the display in a mode macOS calls *independent output*, and macOS saves
the display with `IndependentOutput = true` in:

- `/Library/Preferences/com.apple.windowserver.displays.plist` (all users)
- `~/Library/Preferences/ByHost/com.apple.windowserver.displays.<hardware UUID>.plist`
  (each user)

When the mirroring session ends, the flag isn't cleared. Every time the display
connects, macOS restores it in that mode instead of as a desktop.

Deleting these files, as commonly advised, usually doesn't work. WindowServer keeps the
settings in memory and writes them back, flag included, when the displays change and
again at logout and shutdown.

Reported to Apple as FB25918461.

## The fix

Nothing needs to be installed; the script uses only tools built into macOS. Log in as
the affected user, plug in the display, and open Terminal (Applications → Utilities).

**Quickest way:** paste this into Terminal and press Return. It downloads the script
and runs it.

```sh
curl -fsSL https://raw.githubusercontent.com/FelixRobb/kamvas-black-screen-fix/main/fix-kamvas.command -o /tmp/fix-kamvas.command && zsh /tmp/fix-kamvas.command
```

**Or from a download:** click **Code → Download ZIP** on this page and unzip it. In
Terminal, type `zsh ` (with a space), drag `fix-kamvas.command` from the folder into
the Terminal window, and press Return. Running it this way avoids macOS blocking a
downloaded script that's opened by double-clicking.

Add `--check` at the end of either command to only report whether the Mac is affected,
without changing anything.

Then follow the prompts. The script:

1. Reads both settings files and counts the `IndependentOutput` flags. If there are
   none, it stops.
2. Backs up the files to `~/kamvas-fix-backup-<date>/`.
3. Asks you to unplug the display, then reads the files again, because unplugging makes
   WindowServer save them.
4. Removes every `IndependentOutput` key from copies of the files.
5. As root, in one step: copies the cleaned files into place and force-quits `cfprefsd`
   and `WindowServer` with `killall -9`, so neither can write the old settings back.
   **This logs you out**, so save your work first.

Log back in and plug the display in. It should return as an extended display.

Administrators are asked for their password in the terminal. A standard (non-admin)
account can also run the script: macOS shows a dialog where an administrator types
their name and password.

## Prevention

Don't use Screen Mirroring → **Window or App** with a pen display. To show one app on
it, extend the desktop and move the window there.

## Contents

| Path | What it is |
| --- | --- |
| `fix-kamvas.command` | The fix script described above |
| `tools/kamvas-independent-fix.py` | Diagnostic tool that lists displays as WindowServer sees them and can switch independent output off for the current session through a private SkyLight call. Not needed for the fix. Needs `python3` from Apple's developer tools (`xcode-select --install`) |
| `docs/Kamvas black screen fix.docx` | Full write-up of the diagnosis and how the script works |

## Related reports

- macOS Tahoe 26.1, Mac mini M4 with a Kamvas 16 Gen 3 and a Dell monitor:
  <https://note.com/teikokulunch/n/n21f28d0ab6a1>
- macOS 15.1.1 and later, "Stop Mirroring" breaks mirroring until the displays plist is
  deleted: <https://helpdesk.cad.rit.edu/kb/articles/pdf/screen-mirroring-fix-macos-151x-and-above>
- Huion's article, whose delete-and-restart steps don't fix this case:
  <https://support.huion.com/en/support/solutions/articles/44002836002-how-to-fix-a-black-screen-issue-on-macos>

## Disclaimer

The script edits macOS system settings and force-restarts WindowServer. It keeps a
backup, but use it at your own risk. It isn't affiliated with Huion or Apple.
