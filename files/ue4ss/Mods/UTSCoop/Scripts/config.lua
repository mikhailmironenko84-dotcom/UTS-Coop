-- UTSCoop settings. Friend: HostSteamId is the host's SteamID64 (17 digits).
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
  TwoCars = true,                -- v0.12.0: each drives a car of his own, also two of the same model
  CarContact = true,             -- v0.12.0: two cars that run into each other are not thrown into the air
  NightLight = 0.10,             -- v0.13.0: how light the ground is at night, 0.02 to 1; 1 = as in the game. The host's value counts for both
  NightSky = 0.10,               -- v0.13.0: the same for the picture of the sky. In the game: the console command "coop night 0.1 0.1"
  NightLamps = 3,                -- v0.13.0: lamps and lit rooms stand out so many times as much at night, headlights shine as in the game; 1 = as in the game
  HeadlightReach = 3,            -- v0.13.0: the headlights reach so many times as far; 1 = as far as in the game
  MaxGraphics = true,            -- v0.13.0: better shadows and fog, only at the highest quality level of the menu
  ShadowReach = 2.0,             -- v0.13.0: the shadows of the sun reach so many times as far, with MaxGraphics
  SleepIdle = true,              -- v0.15.0: cars and wheels that nobody is near work 5 times a second
  DashLight = 1,                 -- v0.15.1: weak lamps on the instruments of a car at night, 0.1 to 10 times as strong; false = off
  LiveParts = true,              -- the friend sees at once what the host puts on a car or takes off
  SyncItems = true,              -- things, shop shelves and vending machines are the same for both
  CarSync = "plugin",            -- "plugin" = vehicle plugin netcode (needed for friend driving), "engine" = UE movement replication
}
