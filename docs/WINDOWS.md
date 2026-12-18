# Stardive from Windows (no Mac)

Experimental. GitHub's Macs build the two packages; SideStore signs and installs them with a free
Apple ID; [pymobiledevice3](https://github.com/doronz88/pymobiledevice3) does what Xcode,
`devicectl` and `iproxy` do on a Mac.

## What you need

- An iPhone on iOS 27, a cable, and this PC trusted on the phone.
- [Apple Devices](https://apps.microsoft.com/detail/9NP83LWLPZ9K) from the Microsoft Store (its USB service), open while you work.
- Python 3 and `python -m pip install --user pymobiledevice3`.
- A free Apple ID, and keys for [OpenRouter](https://openrouter.ai/settings/keys) and [Soniox](https://console.soniox.com/).

All commands below are `tools\windows\stardive.ps1 <command>` from the repo folder.

## Once

1. **Developer Mode.** `devmode`, then on the phone Settings → Privacy & Security → Developer
   Mode → On. The phone restarts; confirm. `status` should then say `true`.
2. **Build the packages.** On GitHub: Actions → *Build IPAs* → Run workflow. Download the
   `stardive-ipas` artifact: `Stardive.ipa` and `iCTRLUITests-Runner.ipa`.
3. **iLoader instead of SideStore** (no VPN needed): fix the runner's plug-in id first with `python -I tools\windows\fix_runner_ids.py iCTRLUITests-Runner.ipa`, then Import IPA in [iLoader](https://github.com/nab138/iLoader) for `iCTRLUITests-Runner-iloader.ipa` and `Stardive.ipa`. Re-import every 7 days.
3b. **Or SideStore.** Install it with [iLoader](https://github.com/nab138/iLoader), and
   [LocalDevVPN](https://apps.apple.com/app/localdevvpn/id6755608044) from the App Store (connect it).
   Use the latest SideStore: older ones sign with `ldid`, which skips the runner's `.xctest`.
4. **Install both IPAs** in SideStore (My Apps → +), then trust your Apple ID under Settings →
   General → VPN & Device Management. A free account allows 3 apps: SideStore, the runner and
   Stardive. That's why this PC mounts the disk image instead of the iCTRL app or StikDebug.

## Each time (and after every phone restart)

```powershell
.\tools\windows\stardive.ps1 mount      # Developer Disk Image
```

Start the runner with `.\tools\windows\stardive.ps1 runner` in its own window and leave it open: iOS authorizes the runner only while that session lives (black screenshots and "Not authorized for performing UI testing actions" once it ends). Allow notifications, Local Network, and enter the
passcode if asked. Then:

```powershell
.\tools\windows\stardive.ps1 forward
.\tools\windows\stardive.ps1 check      # should print a device_id
.\tools\windows\stardive.ps1 pair       # first time only; approve on the phone
```

Open Stardive on the phone once, then (first time only):

```powershell
$env:OPENROUTER_API_KEY = '...'; $env:SONIOX_API_KEY = '...'
.\tools\windows\stardive.ps1 keys
```

In Stardive tap **Talk**, approve its pairing request the same way, leave the app and speak.

## Limits

- Free-account certificates last 7 days. Refresh in SideStore (it can do it in the background
  while LocalDevVPN is connected), or the runner stops launching.
- The build uses whatever Xcode 27 GitHub's `macos-latest` image has; the workflow fails clearly if
  there is none.
- SideStore may change the bundle ids. If Stardive can't find the runner, check `check` first.


