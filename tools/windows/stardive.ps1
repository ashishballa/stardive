<#
Stardive on Windows, no Mac. Uses pymobiledevice3 in place of Xcode, devicectl and iproxy.
Needs: Python 3, `python -m pip install --user pymobiledevice3`, and Apple Devices (Microsoft
Store) for the USB service. The phone must be plugged in, unlocked and trusting this PC.

  .\tools\windows\stardive.ps1 status     device, iOS version, Developer Mode
  .\tools\windows\stardive.ps1 devmode    show the Developer Mode switch in Settings
  .\tools\windows\stardive.ps1 mount      mount the Developer Disk Image (after every reboot)
  .\tools\windows\stardive.ps1 forward    forward 8200 (runner) and 8201 (app) over USB
  .\tools\windows\stardive.ps1 unforward  stop those forwards
  .\tools\windows\stardive.ps1 pair       pair this PC with the runner (approve on the phone)
  .\tools\windows\stardive.ps1 keys       hand OPENROUTER_API_KEY and SONIOX_API_KEY to the app
  .\tools\windows\stardive.ps1 check      is the runner answering on 8200?
#>
param([Parameter(Position = 0)][string]$Command = 'status')

$ErrorActionPreference = 'Stop'
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
$Pmd = @('-m', 'pymobiledevice3')
$PidFile = Join-Path $env:TEMP 'stardive-forwards.txt'

function Invoke-Pmd { & python @Pmd @args; if ($LASTEXITCODE) { throw "pymobiledevice3 $($args -join ' ') failed ($LASTEXITCODE)" } }

function Assert-Usbmux {
    if (-not (Get-NetTCPConnection -LocalPort 27015 -State Listen -ErrorAction SilentlyContinue)) {
        throw 'Apple USB service is not running. Open the Apple Devices app (Microsoft Store) and try again.'
    }
}

function Stop-Forwards {
    # Every pymobiledevice3 forward of 8200 or 8201, not only those in the pid file: a stale one
    # keeps the port and answers nothing.
    if (Test-Path $PidFile) { Remove-Item $PidFile }
    Get-CimInstance Win32_Process -Filter "Name='python.exe'" |
        Where-Object { $_.CommandLine -match 'usbmux forward .*\b820[01]\b' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

switch ($Command) {
    'status' {
        Assert-Usbmux
        $d = (& python @Pmd usbmux list) | ConvertFrom-Json
        if (-not $d) { throw 'No iPhone found. Plug it in, unlock it and tap Trust.' }
        $d | Select-Object DeviceName, ProductType, ProductVersion, ConnectionType | Format-List
        if ([version]$d[0].ProductVersion -lt [version]'27.0') { Write-Warning 'Stardive needs iOS 27 or newer.' }
        Write-Host ('Developer Mode: ' + (& python @Pmd amfi developer-mode-status))
    }
    'devmode' {
        Assert-Usbmux
        Invoke-Pmd amfi reveal-developer-mode
        Write-Host 'On the phone: Settings > Privacy & Security > Developer Mode > On, then restart and confirm.'
    }
    'mount' {
        Assert-Usbmux
        Invoke-Pmd mounter auto-mount
        Write-Host 'Developer Disk Image mounted. Now tap iCTRLUITests-Runner on the Home Screen.'
    }
    'runner' {
        # Start the runner as a UI-test session, as Xcode does. Keep this window open: iOS
        # authorizes the runner only while this session lives ("Not authorized for performing
        # UI testing actions" and black screenshots once it ends). UTF-8 output matters: the
        # runner's log has emoji, and the default Windows code page crashes the session on them.
        Assert-Usbmux
        $env:PYTHONUTF8 = '1'; $env:PYTHONIOENCODING = 'utf-8'
        $id = ((& python @Pmd apps list --type User) | ConvertFrom-Json).PSObject.Properties.Name | Where-Object { $_ -like '*ictrl.uitests.xctrunner*' } | Select-Object -First 1
        if (-not $id) { throw 'The runner is not installed. Install iCTRLUITests-Runner-iloader.ipa with iLoader.' }
        Write-Host "Starting $id (leave this window open; Ctrl+C stops the runner)."
        & python @Pmd developer dvt xcuitest $id --output-log (Join-Path $env:TEMP 'ictrl-xcuitest.log')
    }
    'forward' {
        Assert-Usbmux
        Stop-Forwards
        $procs = foreach ($p in 8200, 8201) {
            Start-Process python -ArgumentList ($Pmd + @('usbmux', 'forward', '--host', '127.0.0.1', "$p", "$p")) -WindowStyle Hidden -PassThru
        }
        $procs.Id | Set-Content $PidFile
        Write-Host "Forwarding 127.0.0.1:8200 and :8201 to the phone (pids $($procs.Id -join ', '))."
    }
    'unforward' {
        Stop-Forwards
        Write-Host 'Forwards stopped.'
    }
    'pair' {
        Write-Host 'On the phone, long-press the "Authorization Request" notification and Allow if the fingerprint matches.'
        & python -I "$Repo\vendor\iCTRL\Scripts\ictrl_rpc.py" --host 127.0.0.1:8200 pair --name "$env:COMPUTERNAME"
    }
    'check' {
        try { Invoke-RestMethod -TimeoutSec 5 http://127.0.0.1:8200/whoami } catch { throw 'Runner not answering: is it running on the phone, and did you run `forward`?' }
    }
    'keys' {
        $keys = @{}
        if ($env:OPENROUTER_API_KEY) { $keys.openrouter = $env:OPENROUTER_API_KEY }
        if ($env:SONIOX_API_KEY) { $keys.soniox = $env:SONIOX_API_KEY }
        if ($env:CEREBRAS_API_KEY) { $keys.cerebras = $env:CEREBRAS_API_KEY }
        if ($env:GMI_API_KEY) { $keys.gmi = $env:GMI_API_KEY }
        # No Soniox key: the app uses Apple's on-device speech recognition, which is free.
        # No OpenRouter key: it uses inkling-2-small on Cerebras (CEREBRAS_API_KEY).
        if (-not $keys.Count) { throw 'Set $env:OPENROUTER_API_KEY or $env:CEREBRAS_API_KEY (and optionally $env:SONIOX_API_KEY) first.' }
        try {
            $r = Invoke-RestMethod -Method Post -TimeoutSec 10 -ContentType 'application/json' -Uri http://127.0.0.1:8201/secrets -Body ($keys | ConvertTo-Json)
        } catch { throw 'Stardive is not answering on 127.0.0.1:8201: is the app open, and did you run `forward`?' }
        $held = $r.secrets.PSObject.Properties | Where-Object Value | ForEach-Object Name
        Write-Host ('Stored on the phone: ' + ($(if ($held) { $held -join ', ' } else { 'nothing' })))
    }
    default { Get-Help $PSCommandPath; exit 1 }
}
