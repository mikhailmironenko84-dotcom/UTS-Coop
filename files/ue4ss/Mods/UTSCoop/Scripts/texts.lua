-- UTSCoop: the texts on the screen in other languages. The key is the Russian text in main.lua, "\n" is a new line, %s is a name or a number.
return {
  en = {
    ["Чтобы попасть в новый биом, хост должен сам сесть за руль."] =
      "To enter the next biome, the host must drive the car.",
    ["Вы за рулём. Сначала выйдите из машины, потом нажмите G."] =
      "You are driving. Get out of the car first, then press G.",
    ["Подойдите к машине ближе."] =
      "Come closer to the car.",
    ["G: сесть пассажиром"] =
      "G: sit beside the driver",
    ["[E] сесть пассажиром"] =
      "[E] sit beside the driver",
    ["[G] сесть пассажиром"] =
      "[G] sit beside the driver",
    ["G: выйти, C: вид снаружи"] =
      "G: get out, C: view from outside",
    ["G: выйти"] =
      "G: get out",
    ["Связь с хостом потеряна. Возвращаюсь к нему."] =
      "Connection to the host lost. Going back.",
    ["Мир ещё загружается. Нажмите Ctrl+F5 через несколько секунд."] =
      "The world is still loading. Press Ctrl+F5 in a few seconds.",
    ["Пример: coop 26.1.2.3"] =
      "Example: coop 26.1.2.3",
    ["Сервер открыт, но VPN не включён: другу некуда подключаться."] =
      "The server is open, but no VPN is on: the friend has no address to connect to.",
    ["Сервер открыт. Друг вводит в консоли: coop "] =
      "The server is open. The friend types in the console: coop ",
    ["\nVPN не включён: этот адрес годится только внутри одной домашней сети."] =
      "\nNo VPN is on: this address works only inside one home network.",
    ["\nВ брандмауэре нет правила UTS-Coop, друг может не войти."] =
      "\nThe firewall has no rule UTS-Coop, the friend may not get in.",
    ["\nБрандмауэр не пустит друга по адресу "] =
      "\nThe firewall will not let the friend in at ",
    ["Порт игры 7777 занят программой "] =
      "The game port 7777 is taken by ",
    [", друг не войдёт.\nЗакройте её и нажмите Ctrl+F5 ещё раз."] =
      ", the friend cannot join.\nClose that program and press Ctrl+F5 again.",
    ["Не удалось войти к хосту. Ctrl+F9: ещё раз.\n"] =
      "Could not join the host. Ctrl+F9: try again.\n",
    ["У вас нет адреса VPN, как у хоста ("] =
      "You have no VPN address like the host's (",
    ["). Включите VPN и войдите в его сеть."] =
      "). Turn on the VPN and join its network.",
    ["Хост не отвечает: он ещё не открыл игру для друга или порт UDP 7777 закрыт на его роутере."] =
      "The host does not answer: the game there is not open for a friend yet, or UDP port 7777 is closed on the host's router.",
    ["Компьютер хоста не отвечает. Проверьте адрес и VPN у обоих.\nWindows иногда просто не отвечает на такую проверку, попробуйте ещё раз: Ctrl+F9."] =
      "The host's computer does not answer. Check the address and the VPN on both sides.\nSometimes Windows just does not answer this check, try again: Ctrl+F9.",
    ["Компьютер хоста на связи, но игра на нём молчит: хост ещё не открыл её для друга или мешает его брандмауэр."] =
      "The host's computer is online, but the game on it is silent: it is not open for a friend yet, or the firewall blocks it.",
    ["\nРаботает zapret: если связи не будет, добавьте адрес хоста в его исключения."] =
      "\nzapret is running: if there is no connection, add the host's address to its exceptions.",
    ["Загружаю мир хоста. Игра загрузит его дважды."] =
      "Loading the host's world. The game will load it twice.",
    ["Загружаю мир хоста: "] =
      "Loading the host's world: ",
    ["Вхожу в мир хоста."] =
      "Entering the host's world.",
    ["Хост проехал туннель. Загружаю новый мир."] =
      "The host has gone through the tunnel. Loading the new world.",
    ["Хост возвращается домой. Загружаю мир."] =
      "The host is going back home. Loading the world.",
    ["Мир хоста пришёл повреждённым. Ctrl+F9: ещё раз."] =
      "The host's world arrived damaged. Ctrl+F9: try again.",
    ["Разные версии мода: у %s %s, у вас %s.\nУ кого старее: перезапустите Steam и игру. Не помогло: запустите новую установку."] =
      "Different mod versions: %s has %s, you have %s.\nThe older one: restart Steam and the game. Still the same: run the new installer.",
    ["В файле utscoop_config.txt не поняты строки: %s. Они пропущены. Пример строки: NightLight = 0.2"] =
      "Lines not understood in the file utscoop_config.txt: %s. They are skipped. Example of a line: NightLight = 0.2",
    ["У хоста уже играет другой друг. Мод рассчитан на двоих."] =
      "The host already plays with another friend. The mod is made for two.",
    ["друга"] =
      "the friend",
    ["хоста"] =
      "the host",
    ["У вас другая версия игры. Мод на ней ещё не проверен, возможны ошибки."] =
      "This is another version of the game. The mod has not been tested with it yet, there may be errors.",
    ["У вас разные версии игры. Обновите её в Steam у обоих."] =
      "You have different versions of the game. Update it in Steam on both PCs.",
    ["Хост отказал: похоже, разные версии игры. Обновите её в Steam у обоих."] =
      "The host refused: probably different versions of the game. Update it in Steam on both PCs.",
    ["Друг подключился."] =
      "The friend has joined.",
    ["Нет ответа от хоста "] =
      "No answer from the host for ",
    ["Нет ответа от друга "] =
      "No answer from the friend for ",
    [" с"] =
      " s",
    ["Ночь задаёт хост: команду вводит он."] =
      "The host sets the night: the command is for him.",
    ["Пример: coop night 0.1 (земля) или coop night 0.1 0.1 (земля и небо).\nОт 0.02 до 1, где 1 = как в игре. Сейчас: "] =
      "Example: coop night 0.1 (ground) or coop night 0.1 0.1 (ground and sky).\nFrom 0.02 to 1, 1 = as in the game. Now: ",
    ["Свет ночью, земля и небо: "] =
      "Light at night, ground and sky: ",
    ["Играть вдвоём (хост)"] =
      "Play together (host)",
    ["Войти к другу"] =
      "Join a friend",
    ["IP хоста"] =
      "the host's IP",
    ["Подключаюсь…"] =
      "Connecting…",
    ["Это не адрес. Введите IP хоста, например 26.1.2.3"] =
      "This is not an address. Type the host's IP, for example 26.1.2.3",
    ["\nВключите Radmin VPN, ZeroTier или Tailscale и нажмите Ctrl+F5."] =
      "\nSwitch on Radmin VPN, ZeroTier or Tailscale and press Ctrl+F5.",
    ["Адрес "] =
      "The address ",
    [" скопирован, отправьте его другу."] =
      " is copied, send it to your friend.",
    [": отправьте его другу."] =
      ": send it to your friend.",
    ["\nЭто ваш настоящий адрес, отправляйте только другу."] =
      "\nThis is your real address, send it only to your friend.",
    ["Мир сохранён."] =
      "World saved.",
    ["Мир не сохранён: на диске нет места."] =
      "The world is not saved: the disk is full.",
    ["Вам передали "] =
      "You were given ",
    ["Вы отдали "] =
      "You gave ",
    [". Теперь у вас "] =
      ". Now you have ",
    [". Осталось "] =
      ". Left: ",
    ["Чтобы передать деньги, подойдите друг к другу."] =
      "To give money, come closer to each other.",
    ["Прошлый перевод ещё идёт, подождите пару секунд."] =
      "The last transfer is still on its way, wait a few seconds.",
    ["Столько денег у вас нет."] =
      "You do not have that much money.",
    ["Передать деньги: 1 = 100, 2 = 500, 3 = 1000"] =
      "Give money: 1 = 100, 2 = 500, 3 = 1000",
    ["Жесты: 1 помахать, 2 подозвать, 3 палец вверх, 4 диско, 5 твист, 6 вприсядку"] =
      "Gestures: 1 wave, 2 come here, 3 thumb up, 4 disco, 5 twist, 6 squat dance",
    ["За рулём руки заняты."] =
      "Your hands are on the wheel.",
    ["Танцевать можно только стоя на месте."] =
      "You can only dance while you stand still.",
    [": клавиши мода"] =
      ": keys of the mod",
    [": убрать подсказки"] =
      ": hide the keys",
    ["открыть игру для друга"] =
      "open the game for a friend",
    ["Когда играете вдвоём:"] =
      "While you play together:",
    ["сесть пассажиром в машину рядом, ещё раз: выйти"] =
      "take the passenger seat of the car next to you, once more: get out",
    ["глядя на машину, с пустыми руками: тоже сесть пассажиром"] =
      "look at the car with an empty hand: the passenger seat too",
    ["пассажиром или с сигаретой: вид со стороны"] =
      "as the passenger or with a cigarette: look from outside",
    ["жесты и танцы, потом цифра"] =
      "gestures and dances, then a digit",
    ["закурить, ещё раз: бросить"] =
      "smoke, once more: enough",
    ["передать деньги, потом цифра"] =
      "give money, then a digit",
    ["открыть игру для друга заново"] =
      "open the game for the friend again",
    ["войти к хосту ещё раз"] =
      "join the host again",
    ["записать сведения для журнала, если что-то сломалось"] =
      "write details to the log when something is wrong",
  },
}
