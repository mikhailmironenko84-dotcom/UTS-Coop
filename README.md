# UTS-Coop

A co-op mod that lets **two players** travel through **UNDER the SAND** together, in one world, in one car or in two.

The game itself is made for one player. With the mod one player opens their world and the other one joins it over the internet. From then on both see each other, drive the same car, open the same doors, pick up the same things and shop in the same store.

**[Download UTS-Coop_v0.19.0_EN.zip](download/UTS-Coop_v0.19.0_EN.zip?raw=true)**: the same archive for both players. Version 0.19.0, a test version.

Unofficial, not connected with the developer of the game. Both players need their own copy of the game on Steam.

## How it works

There are two roles. Any player can take either of them.

- **HOST**: the player whose world is played. The progress is stored in the HOST's save.
- **FRIEND**: the player who joins the HOST.

1. The HOST opens a world with a button in the main menu.
2. The FRIEND enters the address of the HOST in the main menu. The mod sends the HOST's world to the FRIEND and loads it there.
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
4. **HOST:** in the main menu press **Play together (host)** and choose a world. When it has loaded, the address is on the screen and already copied: paste it into the chat with the FRIEND.
5. **FRIEND:** in the main menu paste that address (Ctrl+V) into the line next to **Join a friend** and press the button. The world loads twice, this takes up to three minutes.

Next time the address is already in the line, **Join a friend** is enough.

If the menu does not work: the HOST loads a world, waits half a minute and presses **Ctrl+F5**. The FRIEND presses **F10** in the main menu, types `coop 26.1.2.3` with the address of the HOST and presses Enter.

Step by step: [guide for the HOST](HOST_GUIDE.txt), [guide for the FRIEND](FRIEND_GUIDE.txt), [details and all texts on the screen](DETAILS.txt).

| Key | Who | What it does |
|---|---|---|
| Ctrl+F5 | HOST | open the game for the FRIEND, save the world |
| Ctrl+F9 | FRIEND | join again |
| G | both | take or leave the passenger seat |
| C | passenger | look at the car from outside and back, as the driver does |
| B, then 1 to 6 | both | wave, come here, thumb up, disco, twist, squat dance |
| K | both | smoke a cigarette, once more = enough |
| N, then 1 to 3 | both | give 100, 500 or 1000 to the player next to you |
| F6 | both | write details to the log |

## Good to know

- Both players need the same version of the mod and of the game. With different versions the mod shows a message.
- On the FRIEND's computer "File 3" in the menu is used for the HOST's world. Do not keep an own world there. "File 1" and "File 2" are not touched.
- The HOST drives into the tunnel to a new biome. The world loads again behind a loading screen and the FRIEND comes back without doing anything.
- Two cars can go: when the HOST drives in, the FRIEND must sit at the wheel of the second one. Otherwise it goes home to the garage.
- The game has been updated? The main menu says when the mod has not been tested with that version yet.
- Something gets in the way? Night, headlights, menu buttons and other parts can be changed or turned off in `config.lua`, see [details](DETAILS.txt).
- The game itself saves the world rarely, so the mod saves it every 15 minutes and keeps the save before as a copy.
- After a lost connection, a crash or a restart of the HOST's game the mod tries to bring the FRIEND back for up to 15 minutes.
- `HOST_2_without_VPN.cmd` opens a port to the internet, for the FRIEND's address only or for everybody. Run it only when no VPN works, and `HOST_3_undo.cmd` after playing.
- Texts in Russian: `Language = "ru"` in `ue4ss/Mods/UTSCoop/Scripts/config.lua`.

## Known issues

- A long push into the side of the other car with full throttle can turn it over. "Restore the car" in the pause menu helps.
- Two cars of the same model may swap their drivers in a tunnel. Nothing is lost.
- The in-game voice has not been tested. Use Discord or Telegram.
- The driver cannot get out of a car that lies on its side, as in the game itself. "Restore the car" in the pause menu helps.
- After an interrupted line of several seconds the car of the other player is put where it really is at once: it jumps on the screen.
- Version 0.16 was played between two homes for two hours, in two cars. What went wrong there is corrected since version 0.17. Version 0.19.0 has been tested only in two copies of the game on one computer with a simulated bad connection, not between two homes yet.

Something went wrong: leave the game and, without starting it again, run `3_COLLECT_LOG.bat`. The log contains the VPN addresses of the players.

## New in 0.19.0

- **Gestures and dances** (B, then a digit): wave, come here, thumb up, disco, twist, squat dance. **Smoking** with smoke: K. You see yourself from outside.
- **Give money** to the other player: N, then 1, 2 or 3.
- **Automatic save** every 15 minutes while you play together. The save before stays as a copy.
- **The passenger can look at the car from outside**, with the same key as the driver.

## New in 0.17

- **Cars with a trailer no longer fly up.** The other player's trailer is now moved in the same way as the car in front of it. Tested up to 110 km/h, with interruptions of the line and through tunnels.
- **The load stays in the car** at both players when a wheel is changed and after a tunnel.
- **The same order on the road.** The other player's car is shown where it is now, not where it was 0.3 s ago. At 100 km/h it was 8 to 11 m too far back, and each player saw himself in front.
- **Wheels jam for both** at the same moment, and are free for both after the repair. Before, a whole wheel could stand still for one player only.
- **Lights no longer blind at night.** The moon, lamps and the headlights of the other car have the same halo as in the game, and the own headlights are weaker near the car.
- **A loading screen for the FRIEND** covers the main menu while the world loads, also after every tunnel.
- The FRIEND gets back to the wheel after a tunnel on a slow computer too.

## New in 0.16

- **Buttons in the main menu.** The HOST opens the game with "Play together (host)" and the address is copied by itself. The FRIEND pastes it next to "Join a friend". The console is no longer needed.
- **Dark nights.** Ground and sky are ten times darker than in the game, the same for both players. Lamps and lit rooms stand out more. The HOST changes it while playing with the console command `coop night 0.1 0.1`; `coop night 1 1` is the night of the game itself.
- **Headlights** reach three times as far, about 60 to 70 m.
- **Instruments** of a car are weakly lit at night.
- **More frames with the same picture.** Cars and wheels that nobody is near work five times a second, and at the highest quality level the fog is calculated less finely. Measured on one PC: about a third more frames in a tunnel, a quarter more in a house, almost no difference on the road.
- At the highest quality level of the menu the shadows of the sun reach twice as far.
- The FRIEND who gets out of a moving car is no longer pulled back to it.
- The mod says when the two players have different versions of the game, or when it has not been tested with the installed one.

## New in 0.12

- A player who gets out of a leaning, overturned or moving car stands upright. Before, the player could go on lying and "falling" for ever.
- Out of a car that lies on its side the passenger steps out next to it, not into it.
- The free camera of the game can be switched off with the same command and no longer confuses the mod.
- G at the wheel says that you have to get out first.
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
