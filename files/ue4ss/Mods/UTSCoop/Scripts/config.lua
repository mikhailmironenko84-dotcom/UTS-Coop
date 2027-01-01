-- UTSCoop settings. Friend: HostSteamId is the host's SteamID64 (17 digits).
-- Steam replaces this file with every update of the mod. Your own values: %LOCALAPPDATA%\UnderTheSandREDUX\Saved\utscoop_config.txt, one in each line, as here: NightLight = 0.2
return {
  Language = "en",               -- the texts on the screen: "ru" = Russian, "en" = English
  HostSteamId = "",
  Direct = true,                 -- v0.5.2: connect by IP (virtual LAN); false = Steam P2P
  MainMenu = true,               -- v0.14.0: "play together" and "join the friend" in the main menu; false = only the keys and the console
  ListenMap = "/Game/_MAPS/MAP_Game",
  CoopSlot = "UTSR_SaveSlot_3",  -- friend: host's world is copied into THIS save slot (slot 3 in the menu)
  ReplicateCarMovement = true,   -- only used when Seats = false
  SmoothRemotePlayers = true,
  SyncWorldOnJoin = true,        -- friend gets a copy of the host's save, then rejoins automatically
  Seats = true,                  -- passenger seat (G), friend can drive, one driver per car
  PassengerView = true,          -- v0.12.0: the passenger looks out of the windscreen, the look turns with the car
  FriendTrailer = true,          -- v0.12.0: the friend can tow a trailer at full speed
  TrailerSync = true,            -- v0.17.0: a trailer is told to the other PC in the same way as the car before it; false = as in 0.16: over 60 km/h both may fly up there
  TwoCars = true,                -- v0.12.0: each drives a car of his own, also two of the same model
  CarContact = true,             -- v0.12.0: two cars that run into each other are not thrown into the air
  SameOrder = true,              -- v0.17.0: on the way both see their cars in the same order, the other one's is shown where it is and not where it was 0.3 s ago; needs CarContact
  NightLight = 0.10,             -- v0.13.0: how light the ground is at night, 0.02 to 1; 1 = as in the game. The host's value counts for both
  NightSky = 0.10,               -- v0.13.0: the same for the picture of the sky. In the game: the console command "coop night 0.1 0.1"
  NightLamps = 1.5,              -- v0.13.0: lamps and lit rooms stand out so many times as much at night; 1 = as in the game. v0.17.0: 1.5 instead of 3, without a stronger halo
  HeadlightReach = 3,            -- v0.13.0: the headlights reach so many times as far; 1 = as in the game
  HeadlightNear = 0.5,           -- v0.17.0: how bright they are close to the car at night, 0.1 to 1; 1 = as in the game, but then what stands 20 m away is burnt white
  MaxGraphics = true,            -- v0.13.0: better shadows and fog, only at the highest quality level of the menu
  ShadowReach = 1,               -- v0.13.0: the shadows of the sun reach so many times as far, with MaxGraphics. v0.20.0: 1 = as in the game; 2 looks better and costs pictures
  SleepIdle = true,              -- v0.15.0: cars and wheels that nobody is near work 5 times a second
  DashLight = 1,                 -- v0.15.1: weak lamps on the instruments of a car at night, 0.1 to 10 times as strong; false = off
  LiveParts = true,              -- the friend sees at once what the host puts on a car or takes off
  LoadingScreen = true,          -- v0.17.0: the friend sees the loading screen of the game while he comes in, also after a tunnel
  JamForBoth = true,             -- v0.17.0: a jammed wheel is jammed for both, and turns again when it has been repaired to 25 of 100
  AutoSaveMinutes = 15,          -- v0.19.0: host: the world is saved by itself every so many minutes while the server is open; false = only the game saves
  GiveMoney = "N",               -- v0.19.0: the key to give the other one money, then 1, 2 or 3; false = off
  Gestures = "B",                -- v0.19.0: the key for waving, thumb up, dances, then a digit; false = off
  Smoke = "K",                   -- v0.19.0: the key for a cigarette, once more = enough; false = off. v0.19.1: at the wheel and beside the driver too
  Hints = true,                  -- v0.20.0: the player reads on the screen that there is a second seat and how to sit down there and get out; false = off
  HelpKey = "F1",                -- v0.20.0: the sign in the corner: this key opens the list of the keys of the mod and closes it; false = no sign
  SyncItems = true,              -- things, shop shelves and vending machines are the same for both
  CarSync = "plugin",            -- "plugin" = vehicle plugin netcode (needed for friend driving), "engine" = UE movement replication
}
