# Shared and lab computers

## Choose shared mode before signing in

On the sign-in screen, select **This is a shared computer** before you select **Sign in**.
Closing the launcher signs you out of the launcher. Sign out of your browser separately.
Use a separate operating system account for each person.

The choice stays on for this operating system user, including after a forced restart.
The launcher remembers it with an empty `shared-computer` directory in its user data folder.
It removes the offline library copy, skips saving the library and chat, and ends any saved
session on restart. Selecting the box does not erase other accounts' old chat files.

To turn the setting off, sign out and clear the box before your next sign-in.
If the launcher cannot save the choice, check that you can write to its user data folder and
try again. If the box is locked, an administrator requires shared mode.

## Manage a computer

An administrator can enforce shared mode or change other launcher settings with a policy file.
An absent or false `shared_computer` setting leaves the choice to the player.
The player cannot use this choice to change the computer policy or unlock other controls.

## Where the file goes

| System  | Path                                               |
|---------|----------------------------------------------------|
| Windows | `C:\ProgramData\Blazium Games\Launcher\lab.cfg`    |
| Linux   | `/etc/blazium-games/launcher/lab.cfg`              |

The path is fixed. The launcher does not read it from an environment variable. It reads the file once
when it starts, so restart the launcher after a change.

## What goes in it

The file uses Godot's ConfigFile format. Each switch is `true` or `false`, written without quotes. Missing
options are off.

```ini
[lab]
shared_computer=true
disable_updates=true
hide_store=true
hide_wallet=true
disable_chat=true
```

For switches the launcher ignores a value in quotes (`"true"`), a number (`1`), an unknown key or another section, and
logs a warning. If it cannot parse the file at all, every option stays off and it logs a warning.

| Option            | Effect |
|-------------------|--------|
| `shared_computer` | The launcher does not resume a session saved by an earlier run. If it finds one, it signs that session out and deletes it. Chat history and the offline copy of the library are not written to disk, and the launcher deletes any copies already there. The account switcher is off, and any other kept account is signed out. Signing out clears the account's library, purchase state, friends list and any held link from memory. Closing the window signs the person out. Crash reports of the launcher stay off, and reports that still wait are deleted. Sign-in links (`blazium://…`) still work: the person signs in and the link opens afterwards. |
| `disable_updates` | No update check or update prompt for the launcher, blazium-cli or the crash reporter, and no Check for updates button. The Install or repair and Update buttons for blazium-cli are hidden. Game updates are not affected. |
| `hide_store`      | Home opens the library. Browse, search, checkout, key redeeming and Similar games are hidden, along with prices and Buy on games the person does not own. Their links and agent tools are refused. Owned and free games can still be installed and played. |
| `hide_wallet`     | The Wallet page, top-ups, card checkout and paying with balance are hidden, and their links and agent tools are refused. Buying needs both the store and the wallet. |
| `disable_chat`    | The chat connection never opens. The Chat button, Chat actions, friend Invite buttons and chat links are hidden, and the chat agent tools are refused. The friends list still works. |

## Who can change it

Only administrators should be able to write the file. On Windows, a standard user can create new folders
under `C:\ProgramData`. Create the folder yourself and limit it, from an elevated PowerShell:

```powershell
New-Item -ItemType Directory -Force "C:\ProgramData\Blazium Games\Launcher"
icacls "C:\ProgramData\Blazium Games\Launcher" /inheritance:r /grant:r "*S-1-5-32-544:(OI)(CI)F" "*S-1-5-18:(OI)(CI)F" "*S-1-5-32-545:(OI)(CI)RX"
```

On Linux:

```sh
sudo install -d -m 755 /etc/blazium-games/launcher
sudo install -m 644 lab.cfg /etc/blazium-games/launcher/lab.cfg
```

## What it does not cover

- Installed games and anything a game saves stay in the operating system user's folder. Everyone who uses
  the same operating system account sees them. Give each student a separate operating system account.
- The engine host may keep the sign-in in the operating system's credential store while someone is signed
  in. The launcher ends that session when someone signs out, closes the window or starts the launcher
  again. After a crash, the saved session stays on disk until the next start.
- Store pictures stay in the image cache. They are public pictures.
- A game's listing can still be opened by its link when the store is hidden. Only buying is refused there.

## Stage game packages

See the [Intune and Configuration Manager pilot guide](campus/DEPLOYMENT.md) for the signed installer,
detection script, operating system profiles and exit codes. The optional local package source requires
a launcher **newer than 0.2.59**. With no setting, each user downloads games directly.

1. Create a local directory outside the user profiles. Grant the administrator and deployment service write
   access. Give students read and traverse access only, including every subdirectory. Check that a standard
   account cannot replace the directory or anything in it. Avoid junctions, mounts and symbolic links.
2. Stage **only packages everyone with access to this directory may read**. The originals are visible to
   those users, including outside the launcher. Never stage private, paid or restricted content unless the
   licence and access controls authorize every reader. Do not include a signed URL or an account file.
3. Download the original clean build once through an authorized account. Compare its SHA-256 with the
   checksum for that file on Blazium Games. Keep the bytes unchanged. Store the file under its 64 lowercase
   hex digits followed by `.pkg`. For example, after the comparison in PowerShell, run the following with
   an administrator-managed destination.

   ```powershell
   $package = 'C:\Lab\Source\Game.zip'
   $hash = (Get-FileHash -LiteralPath $package -Algorithm SHA256).Hash.ToLowerInvariant()
   Copy-Item -LiteralPath $package -Destination "D:\Lab\Packages\$hash.pkg"
   ```

4. Add `games_folder="D:/Lab/Packages"` under `[lab]`. On Linux use a local absolute path such as
   `games_folder="/var/cache/blazium/packages"`. Restart the launcher. Profile should show the package
   folder notice. Confirm the effective permissions with a standard test account.

Each installation still requires an internet connection. The launcher checks the account, listing and
current download authorization, including the service's scan decision. A local match saves the game
transfer. The launcher copies and verifies the package before installing in the user's own library.
A missing or mismatched package uses the ordinary download. A rejected download cannot use a local
package. Mods use the normal download path. A local hit still uses an authorization request and counts
toward the service's request limits.

Pilot with two accounts. Verify both can install a permitted game, that sign-out clears the previous
session, and that removing the personal installation leaves the original package unchanged. Use a
separate test package to check that a corrupt source is ignored. Allow room for a personal working
copy, unpacked files and save data even if the machine already holds the package.

## Check an archive before a class

A standard game ZIP can contain up to 5 GiB of unpacked files. Each individual file must fit in 512 MiB.
A mod overlay must fit in 512 MiB in total. ZIP64 is unsupported. These are Launcher extraction limits.
The upload limit on the website is separate. Leave room for the downloaded archive, the extracted files
and any previous version during installation.

Package large games in smaller chunks before uploading. If a single file still exceeds 512 MiB, use a
direct download only when the creator offers one and campus policy permits manual installation.
