# UTS-Coop

Two-player co-op mod for **UNDER the SAND**. Version 0.9.3, a test version.

Runs on [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) as Lua scripts. No game file is changed. Unofficial, not connected with the developer of the game. Both players need their own copy of the game on Steam.

**[Download UTS-Coop_v0.9.3_EN.zip](download/UTS-Coop_v0.9.3_EN.zip?raw=true)**: the same archive for both players.

## What works

| Shared by both | Separate for each |
|---|---|
| World, car, things, shop, vending machines | Money, health, hunger, thirst, sleep |
| Weather and time of day | Look of the character |
| Car parts, fuel, wear | Things in the hands |

- Both players see each other, either one can drive, the other one rides along.
- The tunnel to the next biome works, the friend comes back without doing anything.
- After a lost connection the friend reconnects automatically.

## Quick start

n1shtyak69 is the host: the player whose world is played. If another player hosts, that player follows the steps for n1shtyak69.

1. Both players: close the game, extract the archive, run `1_INSTALL.bat`. It saves a copy of the saves first.
2. n1shtyak69: run `HOST_1_firewall_for_VPN.cmd` once.
3. Both players join one Radmin VPN network.
4. n1shtyak69: load a world, wait half a minute, press **Ctrl+F5**. The screen shows a line like `coop 26.1.2.3`.
5. FRIEND: in the main menu press **F10**, type that line, press Enter. The world loads twice, up to three minutes.

Guides: [n1shtyak69](HOST_GUIDE.txt), [FRIEND](FRIEND_GUIDE.txt), [details and texts on the screen](DETAILS.txt).

| Key | What it does |
|---|---|
| Ctrl+F5 | n1shtyak69: open the game |
| Ctrl+F9 | FRIEND: join again |
| G | passenger seat, in and out |
| F6 | write details to the log |

## Good to know

- "File 3" in the menu is used by the mod: the host's world is downloaded there. Do not keep an own world in it.
- Both players need the same version of the mod.
- `HOST_2_without_VPN.cmd` opens a port to the whole internet. Run it only when no VPN works, and `HOST_3_undo.cmd` afterwards.

## Known issues

- Doors, and probably switches and TVs, in places along the road are not shared yet.
- A crouching or sitting player just looks lower, the legs go into the ground.
- After a crash the friend should wait a minute before joining again.
- The in-game voice has not been tested. Use Discord or Telegram.

## Remove

Run `2_UNINSTALL.bat`. The saves stay as they are. The host also runs `HOST_3_undo.cmd`.

## Credits

Author of the mod: n1shtyak69.

UE4SS (`files/dwmapi.dll`, `files/ue4ss`) is distributed under the MIT License, see [files/ue4ss/LICENSE](files/ue4ss/LICENSE).
