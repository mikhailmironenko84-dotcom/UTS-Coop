# UTS-Coop

A co-op mod that lets **two players** travel through **UNDER the SAND** together, in one world, in one car or in two.

The game itself is made for one player. With the mod one player opens their world and the other one joins it over the internet. From then on both see each other, drive the same car, open the same doors, pick up the same things and shop in the same store.

**[Download UTS-Coop_v0.21.0_EN.zip](download/UTS-Coop_v0.21.0_EN.zip?raw=true)**: the same archive for both players. Version 0.21.0, a test version.

**Update 0.21.0.** Steam now updates the mod by itself for everybody who is subscribed in the [Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3864766777): [what is new](#new-in-0210). If you have 0.20 or older in the game, both players close the game and run the new `1_INSTALL.bat` once more.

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

1. **Both:** close the game, extract the whole archive, run `1_INSTALL.bat`. It makes a copy of the saves first. Or subscribe in the Steam Workshop and run `1_INSTALL.bat` there once: after that Steam keeps the mod up to date.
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
| F1 | both | show the list of all keys of the mod, F1 again closes it |
| G | both | next to a car: take the passenger seat. G again: get out |
| E, with an empty hand | both | look at the car: the passenger seat as well, when the other player is at the wheel or you stand at the right side of the car |
| C | passenger, or anybody who smokes | look from outside and back, as the driver does |
| B, then 1 to 6 | both | wave, come here, thumb up, disco, twist, squat dance |
| K | both | smoke a cigarette: on foot, at the wheel, as the passenger. Once more = enough |
| N, then 1 to 3 | both | give 100, 500 or 1000 to the player next to you |
| F6 | both | write details to the log |

## Good to know

- Both players need the same version of the mod and of the game. With different versions the mod shows a message.
- On the FRIEND's computer "File 3" in the menu is used for the HOST's world. Do not keep an own world there. "File 1" and "File 2" are not touched.
- The HOST drives into the tunnel to a new biome. The world loads again behind a loading screen and the FRIEND comes back without doing anything.
- Two cars can go: when the HOST drives in, the FRIEND must sit at the wheel of the second one. Otherwise it goes home to the garage.
- The game has been updated? The main menu says when the mod has not been tested with that version yet.
- Something gets in the way? Night, headlights, menu buttons and other parts can be changed or turned off in a settings file of your own, which stays when the mod is updated, see [details](DETAILS.txt).
- The game itself saves the world rarely, so the mod saves it every 15 minutes and keeps the save before as a copy.
- After a lost connection, a crash or a restart of the HOST's game the mod tries to bring the FRIEND back for up to 15 minutes.
- `HOST_2_without_VPN.cmd` opens a port to the internet, for the FRIEND's address only or for everybody. Run it only when no VPN works, and `HOST_3_undo.cmd` after playing.
- Texts in Russian: `Language = "ru"` in your own settings, see [details](DETAILS.txt).

## Known issues

- A long push into the side of the other car with full throttle can turn it over. "Restore the car" in the pause menu helps.
- Two cars of the same model may swap their drivers in a tunnel. Nothing is lost.
- Load the car while nobody sits at the wheel. Things laid in while somebody sits there may jump out of the bed when the driver gets out.
- The in-game voice has not been tested. Use Discord or Telegram.
- The driver cannot get out of a car that lies on its side, as in the game itself. "Restore the car" in the pause menu helps.
- After an interrupted line of several seconds the car of the other player is put where it really is at once: it jumps on the screen.
- Version 0.16 was played between two homes for two hours, in two cars. What went wrong there is corrected since version 0.17. Two other players have played a version from the Workshop together, and the changes in 0.20 come from their reports. Version 0.21.0 has been tested only in two copies of the game on one computer with a simulated bad connection, not between two homes yet.

Something went wrong: leave the game and, without starting it again, run `3_COLLECT_LOG.bat`. The log contains the VPN addresses of the players.

## New in 0.21.0

- **Steam updates the mod.** The game now reads the mod from the folder of the Steam Workshop. The installer is needed once, after that a new version comes by itself. From this archive the mod is copied into the game as before.
- **Your own settings stay.** They stand in a small text file of your own, and no update overwrites it. See [details](DETAILS.txt).
- **A thing held still in the air** stays in the air for the other player. Before, it could lie on the ground there.
- **A thing you grab follows your hand**, also when the other player is holding it or the mod has fastened it. Before, it could stay where it was until the other player let it go.
- **What you lay into the car last** goes along when the FRIEND drives off. Before, it could stay on the road after a world had been loaded.
- **With different versions** the message says what to do.

## New in 0.20

Players of the Workshop version reported that they could not find the passenger seat, that things jump and that the game is slow. The first five points come from that.

- **All keys on the screen.** The sign "F1: keys of the mod" stays in the upper left corner. F1 opens the list, F1 again closes it.
- **The passenger seat is easy to find.** A hint near the car shows the key. G works as before, and E is new: look at the car with an empty hand and press it when the other player is at the wheel, or when you stand at the right side of the car.
- **Things no longer jump.** Near the players their places are compared four times a second. Before, it was once in 3 to 4 seconds. The FRIEND sees them glide to their place. When the FRIEND throws or drags one thing against others, these stay where they come to rest.
- **The mod is lighter.** Its own work takes about half the processor time it took before. Where the graphics card is the limit you will notice little of it.
- **Lighter shadows at the highest quality level.** The shadows of the sun reach as far as in the game itself, no longer twice as far. `ShadowReach = 2` in `config.lua` brings that back.
- **The car stays where it is** when the FRIEND gets out after a ride as the passenger. Before, the FRIEND could see it up to 3 m aside for a minute or two.
- **The installer** no longer stops when Steam remembers a library on a disk that is not connected.
- **Smoking is seen through your own eyes**: the hand, the cigarette and the smoke, also in a car. You can walk, drive and be the passenger meanwhile. C shows you from outside.
- **Wave, come here and thumb up show you from the front** while they last.

## New in 0.19

- **Gestures and dances** (B, then a digit): wave, come here, thumb up, disco, twist, squat dance. **Smoking** with smoke: K.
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
- At the highest quality level of the menu the shadows of the sun reach twice as far. Since 0.20 they reach as far as in the game again.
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
