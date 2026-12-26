-- UTSCoop settings. Friend: HostSteamId is the host's SteamID64 (17 digits).
return {
  Language = "en",               -- the texts on the screen: "ru" = Russian, "en" = English
  HostSteamId = "",
  Direct = true,                 -- v0.5.2: connect by IP (virtual LAN); false = Steam P2P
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
  LiveParts = true,              -- the friend sees at once what the host puts on a car or takes off
  SyncItems = true,              -- things, shop shelves and vending machines are the same for both
  CarSync = "plugin",            -- "plugin" = vehicle plugin netcode (needed for friend driving), "engine" = UE movement replication
}
