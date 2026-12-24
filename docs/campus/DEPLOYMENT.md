# Deploy Blazium Games Launcher on Windows lab PCs

**Pilot guide for campus IT.** Use the signed x64 Windows release containing [the shared-computer policy](https://github.com/blazium-games/games_launcher/pull/65) and [optional staged packages](https://github.com/blazium-games/games_launcher/pull/66). The example uses [Launcher 0.2.60](https://github.com/blazium-games/games_launcher/releases/tag/launcher-v0.2.60). Version 0.2.59 introduced the policy and 0.2.60 added the optional staged packages. Version 0.2.58 predates these settings. The instructions below follow the [installer source](https://github.com/blazium-games/games_launcher/blob/dfc27498d8db1251a98fa5e35a25adaf229356ae/packaging/windows/blazium-games.iss). No managed-device trial has been performed.

## Prepare one version

For the 0.2.60 pilot, the published catalog and release list `BlaziumLauncher-Setup-0.2.60.exe`, 47,997,952 bytes, with SHA-256 `d3960cbb5b8f59a40de1186d571eafa03591414816a474db3a270d616af17b9c`. If you select a newer release, update the expected values and the detection script together.

1. In the [official launcher catalog](https://cdn.blazium.online/launcher/launcher.json), choose the approved version and its `windows` / `x86_64` download. Record its version, filename, size and SHA-256. Keep a copy of the previous approved package and policy for recovery.
2. Stage the signed EXE under the local name `C:\Lab\Source\BlaziumLauncher-Setup.exe`. Keep only this file in that directory. Use separate folders for packaging tools, output and policy.
3. Check the hash and signing identity in PowerShell. Stop if the hash differs, Windows does not return `Valid`, or the publisher differs from the one your organization approved. See Microsoft’s [signature](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.security/get-authenticodesignature) and [file hash](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/get-filehash) references.

```powershell
$file = 'C:\Lab\Source\BlaziumLauncher-Setup.exe'
Get-FileHash -LiteralPath $file -Algorithm SHA256
$signature = Get-AuthenticodeSignature -FilePath $file
$signature.Status
$signature.SignerCertificate.Subject
```

Use an administrator-managed maintenance window with users signed out. Setup can close and restart a running launcher, even in silent mode. With the launcher closed, Setup starts a hidden process for initial configuration. Verify that behavior under the management account on the pilot device. Keep the base image free of signed-in user profiles.

## Apply device policy first

Distribute [lab.cfg](lab.cfg) through your managed file policy to the fixed path `C:\ProgramData\Blazium Games\Launcher\lab.cfg`. Create the parent directories as an administrator. Verify their ownership, reject redirected paths, and allow only administrators and SYSTEM to modify the directories or file. Ordinary users need read and traverse access. Apply the policy before the first user launch.

```ini
[lab]
shared_computer=true
disable_updates=true
hide_store=true
hide_wallet=true
disable_chat=true
```

The launcher reads this file at startup. Restart it after changes. Use literal booleans without quotes. A missing, unreadable or malformed file leaves every option off. Misspelled keys and invalid values leave the corresponding restriction off. Check the file and effective access separately from application detection.

- **Shared computer** prevents a previous sign-in from resuming. Closing the launcher ends the session. Give each student a separate Windows account. Installed games and saved work stay in the Windows profile. A wiped profile can require another download.
- **Updates** places launcher updates under IT control. Schedule replacement packages. Game updates remain available.
- **Store and wallet** hide shopping and payment controls. Direct listing links can still open. Students can install eligible free or owned games.
- **Chat** disables the connection and invitations. The friends list remains available.

Version 0.2.60 can read an optional shared package folder. To use one, follow the [staged packages](../lab-policy.md#stage-game-packages) instructions, configure the folder separately and verify access with the second profile. Staged packages still require live access to the service and a current download authorization, including the scan decision. Plan disk space per profile. Test loss of local data on sign-out with disposable samples before assigning work.

## Set the commands and detection rule

Use the same commands for either management system. Run this install command from the staged package directory.

```text
BlaziumLauncher-Setup.exe /SP- /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /RESTARTEXITCODE=3010 /TASKS="addpath" /LOG
```

These [Inno Setup switches](https://jrsoftware.org/ishelp/topic_setupcmdline.htm) select the machine PATH task and omit the optional Hub download. Setup may register `blazium://` links. If the existing Hub must keep that association, append `/NOCLI` and verify which app handles a link. This [launcher-specific option](https://github.com/blazium-games/games_launcher/blob/dfc27498d8db1251a98fa5e35a25adaf229356ae/packaging/windows/blazium-games.iss#L528-L545) controls protocol registration. Shared tools can still be installed.

For removal, first inspect `UninstallString` in the 64-bit registry under the [Inno Setup application ID](https://jrsoftware.org/ishelp/topic_setup_appid.htm).

```text
HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{B1A21E00-6A4E-4C3A-9F10-6A7E1A0C4D21}_is1
```

If the pilot confirms the path below, use this uninstall command. Otherwise substitute the verified full path to the signed package’s installed uninstaller. Use a literal path in Intune. [Uninstaller switches](https://jrsoftware.org/ishelp/topic_uninstcmdline.htm) differ from Setup.

```text
"C:\Program Files\Blazium\Games\unins000.exe" /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LOG
```

For application detection, copy [Detect-BlaziumLauncher.ps1](Detect-BlaziumLauncher.ps1). Set `$minimumVersion` to your approved three-part version (default 0.2.60), then sign the script according to campus policy. Run in **64-bit PowerShell**. It checks for `BlaziumLauncher.exe` and a `VERSION` file at or above the approved version under `%ProgramFiles%\Blazium\Games`. Change the paths for a custom installation.

A match prints the installed version and exits zero. A missing or older version produces no output and exits zero. An invalid target, a 32-bit host or a file access error stops the script. Resolve the detection error before retrying deployment. Validate the version value, the executable and the deployed policy independently on the pilot.

## Microsoft Intune

Use the [Win32 Content Prep Tool](https://learn.microsoft.com/en-us/intune/intune-service/apps/apps-win32-prepare) from a separate tools folder. Keep the output outside the source folder.

```text
IntuneWinAppUtil.exe -c C:\Lab\Source -s C:\Lab\Source\BlaziumLauncher-Setup.exe -o C:\Lab\Output -q
```

1. Add a [Windows app (Win32)](https://learn.microsoft.com/en-us/intune/intune-service/apps/apps-win32-add) and upload the resulting `.intunewin` file.
2. Enter the install and verified uninstall commands. Choose **System**, x64 devices and your supported Windows versions. Use the return codes below to determine restart behavior.
3. Under **Detection rules**, select the custom script. Set **Run script as 32-bit process on 64-bit clients** to **No**. Assign to a pilot device group after policy delivery.

## Microsoft Configuration Manager

1. [Create an application](https://learn.microsoft.com/en-us/intune/configmgr/apps/deploy-use/create-applications) with a **Script Installer** deployment type. Copy the staged source to a package share accessible to the site server. Set this share as the content location.
2. Set the install and verified uninstall programs above. Choose **Install for system**, target x64, and schedule installation while users are signed out. Configure the detection script in a 64-bit host and apply the same return codes.
3. [Distribute the content and deploy](https://learn.microsoft.com/en-us/intune/configmgr/apps/deploy-use/deploy-applications) to a pilot device collection. Check the application deployment state after any required restart.

## Interpret installation results

These are [Inno Setup installation exit codes](https://jrsoftware.org/ishelp/topic_setupexitcodes.htm). The install command requests 3010 on success that requires a restart.

- **0** — Success. Confirm application and policy detection.
- **3010** — Soft reboot. Schedule the restart, then recheck.
- **1, 3, 4** — Failed to start, prepare or install. Inspect the Setup log.
- **2, 5, 6** — Canceled, aborted or terminated. Check for a partially completed deployment.
- **7** — Preparation blocked. Check prerequisites before retrying.
- **8** — Preparation blocked pending a restart. Restart, then retry the installation.
- **Other** — Treat as failure until reviewed.

Use the installing account’s temporary directory for the Setup log. After installing, Setup attempts to save a copy under `Blazium\Games\logs` in Program Files. A successful install exit does not establish that the device policy took effect.

## Pilot and recovery

Before wider deployment, record the device image, version, return code, detection result and observations for each case. Keep account details and credentials out of the record.

- Check the policy permissions and file contents as a standard user. Verify Library opens, shopping and chat controls are absent and no launcher update prompt appears.
- With authorized test accounts, end the first user’s session, sign out of Windows and start a second profile. Confirm the first account does not resume and purchases or messages are inaccessible.
- Repeat with disposable and roaming profiles, the campus proxy, and a low-space device. Verify a permitted game downloads and launches. Check whether save files persist where your course requires.
- Test an upgrade and removal. Confirm detection changes as expected. If a rollout fails, pause assignments, preserve student work, remove the affected version, and restore the previous approved package and matching policy. Keep shared tools and other Blazium installations intact. If the old version lacks the required protections, keep the device out of circulation.

Release to additional device groups only after IT records acceptable results and confirms who owns updates.
