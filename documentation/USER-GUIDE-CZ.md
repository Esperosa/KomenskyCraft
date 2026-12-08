# Uživatelská příručka (učitel)

## 1. Spuštění

1. Rozbal složku `KomenskyCraft` kamkoli (např. `C:\KomenskyCraft`). Nepotřebuješ nic instalovat.
2. Spusť `KomenskyCraft.exe`. Windows SmartScreen může upozornit „Neznámý vydavatel“ (aplikace není podepsaná): klikni *Další informace → Přesto spustit*.
3. Otevře se okno **Správa**. Poprvé tě provede průvodce:
   1. **Kontrola systému** – ukáže procesor, paměť, disk a síť a doporučí profil.
   2. **Správce** – jméno a přezdívka (správa je jen v tomto okně).
   3. **Svět** – název, seed, velikost, obtížnost, Survival/Creative, PvP, počet hráčů, profil (Slabý/Vyvážený/Výkonný/Vlastní), registrační kód, záloha.
   4. **Hotovo** – server se spustí a ukáže odkazy.
4. První start vygeneruje svět (až minuta).

## 2. Pozvání žáků

- V **Přehledu** zkopíruj odkaz **Pošli žákům** (začíná `http://`, port 8080) nebo promítni QR kód. Tento odkaz je jediný, který žáci potřebují.
- Otevře se **průvodce připojením**: 1) stažení certifikátu `KomenskyCraft-CA.crt` (přímý odkaz `http://IP:8080/ca.crt`), 2) instalace podle zařízení (Windows, Chromebook, Android, iPad/iPhone, macOS – průvodce rozpozná zařízení), 3) tlačítko **Pokračovat ke hře** (`https://IP:8443`). Certifikát se instaluje **jen jednou na zařízení** a potom se po restartu prohlížeče už žáci rovnou připojují na adresu `https://IP:8443`.
- Proč certifikát: hra běží v prohlížeči a ten ji spustí jen přes šifrované spojení (HTTPS). Server si vytváří vlastní certifikační autoritu; soubor `ca.crt` je veřejný a neobsahuje žádné soukromé klíče. Školní správce ho může rozeslat hromadně (GPO, Google Admin).
- Žák zadá **přezdívku** (ne skutečné jméno) a **heslo** (vymyslí si ho; při prvním vstupu se účet vytvoří) a klikne *Vstoupit do hry*.
- Počítače musí být ve stejné síti a síť nesmí izolovat klienty. Pokud se nepřipojí, použij v části **Síť** tlačítko *Povolit v síti (UAC)* pro pravidlo Windows Firewallu (aplikace firewall nevypíná).

## 3. Hra

Hraje se VoxeLibre (Minecraft-like): těžba, stavění, crafting, truhly, pece, zvířata, vesnice s vesničany a železnými golemy, jeskyně a dungeony, Nether a End přes portály, lodě, obchod se smaragdy. Na spawnu je **startovní truhla** s vybavením. Příkazy: `/ukoly` (úkoly a příběh), `/staty` (osobní statistiky), `/kod KÓD` (registrační kód). Sedm úkolů (Dřevorubec → Mistr kraje) dává odměny a mince.


## 3b. Minihry (PvP), týmy, výbavy, lobby a duch

Server obsahuje lobby (platforma vysoko nad světem) a tři hotové mapy, které se postaví samy při prvním startu (a lze je znovu postavit v *Minihry → Znovu postavit*):

| Mapa | Popis |
|---|---|
| **Kolosseum** | kruhová aréna, pilíře, truhly s kořistí, **zmenšující se hranice** |
| **Nebeské ostrovy** | střední ostrov + 8 ostrovů nad propastí, kdo spadne, je venku |
| **Pevnost týmů** | dvě pevnosti (červená, modrá) a plocha mezi nimi |

**Průběh:** žáci napíšou do chatu (`T`) `/hry` nebo `/lobby` a čekají v lobby. V administraci *Minihry (PvP)* nastavíš režim (**všichni proti všem** / **týmy**, 2–4 týmy), mapu, **výbavu** (Rytíř, Lukostřelec, Tank, Stavitel, Diamantový, Holé ruce nebo vlastní), počet kol, odpočet, hranici a klikneš **Spustit hru**. Hráči se rozdělí do týmů (respektuje se ruční přiřazení), dostanou stejnou výbavu, odpočítá se a začne kolo. Kdo vypadne, nevidí obrazovku smrti, ale stane se **duchem** (neviditelný, létá) a může sledovat ostatní: `/spec` (další hráč), `/spec jméno`, `/spec off`. Po posledním kole se všem vrátí jejich původní inventář a vrátí se do lobby; výsledky jdou do **PvP žebříčku**.

**Učitel a creative:** role *Owner* (Hráči → Role) dává práva ke správě a zapne **creative** jen pro tohoto hráče (všechny předměty v inventáři, klávesa `I`). Ve hře lze přepínat `/gamemode creative` a `/gamemode survival`. Ostatní zůstávají v survivalu.

**Spuštění z chatu (učitel s rolí Moderátor a výš):** `/hrastart` (nebo `/hrastart teams sky`) dá do hry všechny online hráče, `/hrastop` hru ukončí, `/hry` otevře menu s tlačítky.

**Učitel jako duch:** v administraci zadej jméno svého herního účtu a vyber hráče → *Sledovat*. Ve hře také `/duch` (neviditelný), `/spec jméno`.

**Týmy mimo hru:** `/tym červený|modrý|zelený|žlutý|none`, týmový chat `/t zpráva`; jména mají barvu týmu. Učitel týmy přiřazuje nebo rozdělí náhodně v administraci.

**PvP ve světě:** standardně vypnuto; zapneš v *Minihry → PvP i ve světě* nebo v *Herní pravidla*. V lobby se nikomu nic nestane.

**Co vidí žáci veřejně:** pouze kdo je online, stav hry, kdo žije, týmy a PvP žebříček. Osobní statistiky (těžba, stavění, čas hraní, mince) vidí jen učitel v administraci. Tabule (`/display`) ukazuje **radar arény** s hranicí, týmy, časovač a žebříček; při běžící hře zůstane na herním přehledu.

## 4. Tabule (interaktivní tabule / projektor)

Otevři **Tabule** (`/display`) a stiskni `F` pro celou obrazovku. Režimy: velká mapa, statistiky, monitoring, společné úkoly, kombinovaný dashboard a automatická rotace (čas nastavíš v *Nastavení*). Klávesy `1`–`5` volí režim, `R` zapne rotaci. Stránka je jen pro čtení.

## 5. Správa (okno aplikace)

| Sekce | K čemu |
|---|---|
| Přehled | stav, hráči, CPU/RAM/disk/síť, odkazy, QR, start/stop/restart |
| Světy | nový svět (starý se uloží stranou), export a import ZIP |
| Hráči | vyhodit, ztlumit, ban, role (Player…Owner), dát předmět, na spawn |
| Živá mapa | prozkoumané oblasti a hráči |
| Statistiky | žebříčky |
| Herní pravidla | Creative, PvP, nepřátelé, obtížnost, registrace a kód |
| Ekonomika | mince hráčů |
| Události | oznámení, zpráva do chatu, čas dne |
| Monitoring | grafy, výukový režim s vysvětlivkami |
| Síť | adresy, odkazy, firewall, diagnostika |
| Zálohy | ruční a automatické, obnova |
| Logy | aplikace, server, pády |
| Nastavení | název, porty, profil, jazyk (čeština/English), motiv |

Zavření okna **bezpečně uloží svět a ukončí servery**.

## 6. Mapa pro žáky

Portál (`https://…:8443`) má živou mapu (jen prozkoumané oblasti, hráči a spawn), žebříčky, oznámení a úkoly. Hráči vidí jen veřejné údaje (přezdívky, pozice).
