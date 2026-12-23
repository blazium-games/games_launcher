# Shared and lab computers

An administrator can change what the launcher does on one computer with a policy file. Without the file
the launcher behaves normally.

## Where the file goes

| System  | Path                                               |
|---------|----------------------------------------------------|
| Windows | `C:\ProgramData\Blazium Games\Launcher\lab.cfg`    |
| Linux   | `/etc/blazium-games/launcher/lab.cfg`              |

The path is fixed. The launcher does not read it from an environment variable. It reads the file once
when it starts, so restart the launcher after a change.

## What goes in it

The file uses Godot's ConfigFile format. Each option is `true` or `false`, written without quotes. Missing
options are off.

```ini
[lab]
shared_computer=true
disable_updates=true
hide_store=true
hide_wallet=true
disable_chat=true
```

The launcher ignores a value in quotes (`"true"`), a number (`1`), an unknown key or another section, and
logs a warning. If it cannot parse the file at all, every option stays off and it logs a warning.

| Option            | Effect |
|-------------------|--------|
| `shared_computer` | The launcher does not resume a session saved by an earlier run. If it finds one, it signs that session out and deletes it. Chat history and the offline copy of the library are not written to disk, and the launcher deletes any copies already there. Signing out clears the account's library, purchase state, friends list and any held link from memory. Closing the window signs the person out. Sign-in links (`blazium://…`) still work: the person signs in and the link opens afterwards. |
| `disable_updates` | No update check or update prompt for the launcher, blazium-cli or the crash reporter, and no Check for updates button. The Install or repair and Update buttons for blazium-cli are hidden. Game updates are not affected. |
| `hide_store`      | Home opens the library. Search, checkout, key redeeming and Similar games are hidden, along with prices and Buy on games the person does not own. Their links and agent tools are refused. Owned and free games can still be installed and played. |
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
  the same operating system account sees them. There is no shared game download cache.
- The engine host may keep the sign-in in the operating system's credential store while someone is signed
  in. The launcher ends that session when someone signs out, closes the window or starts the launcher
  again. After a crash, the saved session stays on disk until the next start.
- Store pictures stay in the image cache. They are public pictures.
- A game's listing can still be opened by its link when the store is hidden. Only buying is refused there.

## Check an archive before a class

A standard game ZIP can contain up to 5 GiB of unpacked files. Each individual file must fit in 512 MiB.
A mod overlay must fit in 512 MiB in total. ZIP64 is unsupported. These are Launcher extraction limits.
The upload limit on the website is separate. Leave room for the downloaded archive, the extracted files
and any previous version during installation.

Package large games in smaller chunks before uploading. If a single file still exceeds 512 MiB, use a
direct download only when the creator offers one and campus policy permits manual installation.
