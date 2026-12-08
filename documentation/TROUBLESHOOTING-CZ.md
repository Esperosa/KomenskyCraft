# Řešení problémů

| Příznak | Příčina | Řešení |
|---|---|---|
| Prohlížeč hlásí „nezabezpečené připojení“ | zařízení nemá certifikát KomenskyCraft CA | Stáhnout a nainstalovat `ca.crt` (portál → Nápověda) |
| Po otevření hry černá obrazovka, „Luanti exited“ | pád klienta, nebo se hráč připojuje podruhé s tím samým jménem | Obnovit stránku (F5); počkat ~30 s, než server starou relaci uzavře |
| „Prázdná hesla nejsou povolena“ | nebylo zadáno heslo | Na portálu vyplnit heslo (min. 4 znaky) |
| „Přístup odepřen / neplatné heslo“ | špatné heslo k existujícímu účtu | Zadat správné heslo; učitel nemůže hesla číst, jen nový účet vytvořit |
| Hráči se nepřipojí, server běží | firewall, izolace klientů na Wi-Fi, jiná síť | Síť → *Povolit v síti (UAC)*; zařízení do stejné sítě; školní Wi-Fi s izolací klientů nejde obejít |
| Odkaz přestal fungovat | změnila se IP adresa počítače | Aplikace to pozná do 10 s a obnoví odkazy a certifikát; pošli nový odkaz |
| Port obsazen | jiný program používá 8080/8443/7777/7778/30000 | Změnit port v *Nastavení* a restartovat aplikaci |
| Server se opakovaně restartuje | chyba herního modu / poškozený svět | Logy → Pády; aplikace po 5 pádech za 2 min restarty zastaví; obnovit zálohu |
| Hra se sekne na slabém počítači | vysoká dohlednost | Hráč: `?q=low` v odkazu nebo ve hře snížit *vzdálenost vykreslování*; učitel: profil *Slabý* |
| Žák nemůže nic dělat | je zapnutý registrační kód | Napsat do chatu `/kod KÓD` |
| `crossOriginIsolated=false`, hra se nenačte | stránka otevřena přes `http://` | Používat vždy `https://…:8443` |
| Windows SmartScreen | aplikace není podepsaná | *Další informace → Přesto spustit* |
