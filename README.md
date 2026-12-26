# UTS-Coop

A co-op mod that lets **two players** travel through **UNDER the SAND** together, in one world, in one car or in two.

The game itself is made for one player. With the mod one player opens their world and the other one joins it over the internet. From then on both see each other, drive the same car, open the same doors, pick up the same things and shop in the same store.

**[Download UTS-Coop_v0.12.1_EN.zip](download/UTS-Coop_v0.12.1_EN.zip?raw=true)**: the same archive for both players. Version 0.12.1, a test version.

Unofficial, not connected with the developer of the game. Both players need their own copy of the game on Steam.

## How it works

There are two roles. Any player can take either of them.

- **HOST**: the player whose world is played. The progress is stored in the HOST's save.
- **FRIEND**: the player who joins the HOST.

1. The HOST loads a world and opens it with one key.
2. The FRIEND types the address of the HOST. The mod sends the HOST's world to the FRIEND and loads it there.
3. While they play, the two games tell each other what each player does: moving, driving, doors, things, car parts.
4. Where only one answer is possible, the HOST's game decides: the weather, the time of day, or who gets a thing that both grab at once.
5. If the connection breaks, the mod brings the FRIEND back by itself.

The two computers are connected directly, usually through a VPN such as Radmin VPN. No separate game server is needed.

Technically the mod is a set of Lua scripts that run on [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS). No file of the game itself is changed.

## What is shared

| Shared by both | Separate for each |
|---|---|
| World, places along the road | Money |
| Car: driving, engine, fuel, wear, colour, lights, horn, trailer | Health, hunger, thirst, sleep |
| Car doors, hood and trunk | Look of the character |
| Cassette in the car and record player at home: both hear the same | Things in the hands, but the other one sees them |
| Car parts: either player can take them off and put them on | |
| Things: taken, dropped, thrown, used up | |
| Shop, vending machines and delivery home: the buyer pays | |
| Doors, drawers, light, TV, containers | |
| Weather and time of day | |

Either player can drive, the other one rides along as a passenger or drives a second car. In a new world the FRIEND starts with 2500, as in a new game. The FRIEND's money and needs are stored together with the HOST's world.

## Quick start

1. **Both:** close the game, extract the whole archive, run `1_INSTALL.bat`. It makes a copy of the saves first.
2. **HOST:** run `HOST_1_firewall_for_VPN.cmd` once, also after an update from an older version.
3. **Both:** join one Radmin VPN network. `CHECK_NETWORK.cmd` changes nothing and says what is still missing.
4. **HOST:** load a world, wait half a minute, press **Ctrl+F5**. The screen shows a line like `coop 26.1.2.3`. Send it to the FRIEND.
5. **FRIEND:** stay in the main menu, press **F10**, type that line, press Enter. The world loads twice, this takes up to three minutes.

Next time **Ctrl+F9** in the main menu is enough for the FRIEND.

Step by step: [guide for the HOST](HOST_GUIDE.txt), [guide for the FRIEND](FRIEND_GUIDE.txt), [details and all texts on the screen](DETAILS.txt).

| Key | Who | What it does |
|---|---|---|
| Ctrl+F5 | HOST | open the game for the FRIEND, save the world |
| Ctrl+F9 | FRIEND | join again |
| G | both | take or leave the passenger seat |
| F6 | both | write details to the log |

## Good to know

- Both players need the same version of the mod. With different versions the mod shows a message.
- On the FRIEND's computer "File 3" in the menu is used for the HOST's world. Do not keep an own world there. "File 1" and "File 2" are not touched.
- The HOST drives into the tunnel to a new biome. The world loads again and the FRIEND comes back without doing anything.
- Two cars can go: when the HOST drives in, the FRIEND must sit at the wheel of the second one. Otherwise it goes home to the garage.
- Something new gets in the way? Parts of 0.12 can be turned off in `config.lua`, the same on both computers, see [details](DETAILS.txt).
- The game itself saves the world rarely. In a long session the HOST presses Ctrl+F5 once an hour.
- After a lost connection, a crash or a restart of the HOST's game the mod tries to bring the FRIEND back for up to 15 minutes.
- `HOST_2_without_VPN.cmd` opens a port to the internet, for the FRIEND's address only or for everybody. Run it only when no VPN works, and `HOST_3_undo.cmd` after playing.
- Texts in Russian: `Language = "ru"` in `ue4ss/Mods/UTSCoop/Scripts/config.lua`.

## Known issues

- A long push into the side of the other car with full throttle can turn it over. "Restore the car" in the pause menu helps.
- Two cars of the same model may swap their drivers in a tunnel. Nothing is lost.
- The in-game voice has not been tested. Use Discord or Telegram.
- The driver cannot get out of a car that lies on its side, as in the game itself. "Restore the car" in the pause menu helps.
- The version before this one was played between two homes for almost two hours: England and Russia, over Radmin VPN, in one car. Version 0.12.1 itself has been tested in two copies of the game on one computer with a simulated bad connection. A trailer behind the FRIEND, two cars at once and their collisions have not been tried between two homes yet.

Something went wrong: leave the game and, without starting it again, run `3_COLLECT_LOG.bat`. The log contains the VPN addresses of the players.

## New in 0.12.1

- A player who gets out of a leaning, overturned or moving car stands upright. Before, the player could go on lying and "falling" for ever.
- Out of a car that lies on its side the passenger steps out next to it, not into it.
- The free camera of the game can be switched off with the same command and no longer confuses the mod.
- G at the wheel says that you have to get out first.

## New in 0.12

- Two cars at once, also of the same model. The second one goes through the tunnel when the FRIEND sits at its wheel.
- The FRIEND can tow a trailer at full speed.
- Two cars that run into each other are no longer thrown into the air.
- The passenger sees as much as the driver, and the look turns with the car.
- Things that are put into the truck bed while somebody sits at the wheel stay in it.
- Both players hear the cassette in the car and the record player at home.
- The players see each other crouch, sit, lie and sleep, where the other one looks and what is in the hand.
- Car doors, hood and trunk, the horn, the colour of single parts, delivery home, treasures and flares are shared.
- The trader in a shop looks the same for both.
- Broken glass hurts only the one who climbs in, and radiation works for each player separately.
- The HOST's figure no longer hangs in the air after a jump or after getting out of the car.
- A wheel of the car no longer stays under the ground on the FRIEND's computer.
- The uninstaller works to the end when Engine.ini is read-only.

## Remove

Close the game and run `2_UNINSTALL.bat`. The saves stay as they are. The HOST also runs `HOST_3_undo.cmd`.

## Credits

Author of the mod: n1shtyak69.

UE4SS (`files/dwmapi.dll`, `files/ue4ss`) is distributed under the MIT License, see [files/ue4ss/LICENSE](files/ue4ss/LICENSE).
