# Známá omezení a stav požadavků

Tento dokument je záměrně upřímný: co je ověřeno, co ne.

## Neověřeno / nesplněno

- **Otevřené nálezy revize:** firewallový skript leží před spuštěním s UAC v uživatelské složce, kořenová CA není omezená na jména, souběh záloh, přerušení zálohy při plném disku, neobnovující se panel Minihry při pozdním načtení, chybějící popisky formulářů pro čtečky, potomci (luanti/proxy) nejsou svázáni s aplikací při jejím pádu (po pádu je nutné je ukončit ručně).

- **30 aktivních hráčů:** v simulaci server nespadne ani nikoho neodpojí, ale není úplně plynulý (medián p95 kroku 147–159 ms, špičky 0,5–1,4 s). Doporučeno do 15–20 aktivních hráčů na slabším počítači. Zhoršená síť (ztráty, latence) a dlouhý provoz (hodiny) nebyly testovány.
- **Firewall:** pravidlo (jen programy KomenskyCraft, TCP 8080/8443/7778, jen místní podsíť, všechny profily sítě) vyžaduje UAC. Syntaxi a výsledek v samotném Windows Firewallu jsem na tomto počítači nemohl otestovat bez zvýšených oprávnění; stav pravidla ukazuje administrace.
- **Tlačítka „Důvěřovat certifikátu na tomto PC“ a „Hrát na tomto PC“** vyvolávají okno Windows/prohlížeč; nezkoušeno.

- **Čistý Windows (VM).** Testováno jen na vývojovém počítači (Windows 11, i7-13700K, 64 GB). Testy na čistých VM (bod 20 zadání) a jejich screenshoty **nebyly provedeny**. Hyper-V je v systému, ale VM s čistými Windows nejsou připraveny.
- **Slabý hardware.** Cíl „60 FPS v prohlížeči na HP micro“ **není ověřen**. Na vývojovém počítači klient drží ~57 FPS (strop okna 60) v profilech low i high. Skutečný výsledek na HP micro závisí hlavně na jeho GPU.
- **Zátěž (simulace v Dockeru, viz TESTING.md §3).** Server při 30 simulovaných hráčích a 1 jádru: krok p95 153 ms, špičky do 0,8 s. Neověřeno na HP micro; boti nekopou ani nebojují.
- **Dlouhodobá stabilita.** Testy 60 min / 8 h ze zadání nebyly provedeny v plné délce; viz `TESTING.md` pro skutečně provedené (kratší) testy a naměřené hodnoty. Test na referenčním slabém serveru (4 jádra, 8 GB) nebyl proveden: servery i boti běžely na jednom silném počítači.
- **Síťové problémy, násilné ukončení Windows, restart hostitele** (testy G, H): provedeno jen násilné ukončení herního procesu (dohled ho obnovil). Simulace latence/ztrát paketů a obnovy po restartu systému nebyly provedeny.
- **Bezpečnost:** provedena kontrola zvenčí (24 kontrol, viz TESTING.md §4); penetrační test a test DoS ne. Server nabízí jen TLS 1.3.
- **Podpis aplikace**: není. SmartScreen bude varovat.
- **Jediný EXE**: `KomenskyCraft.exe` je jediný soubor (119 MB) a při prvním spuštění se rozbalí do `%LOCALAPPDATA%\KomenskyCraft` (trvá 1 až 3 minuty). Je nepodepsaný, SmartScreen varuje. Přenosný ZIP je jako alternativa.
- **Tray ikona**: není; zavření okna ukončí aplikaci (bezpečně uloží svět).

## Odlišnosti od zadání

- Hra není vlastní: jde o **VoxeLibre v Luanti** (rozhodnutí uživatele) – grafika, fyzika a mechaniky jsou jeho. Grafické efekty (AO, měkké stíny, déšť/sníh, částice) odpovídají možnostem Luanti; některé jsou pro výkon vypnuté v profilu *low*.
- **Minihry a týmy** jsou implementovány (kc_games), ale chybí **ochrana pozemků, soukromé zprávy a vlastní obchody**; obchod zajišťují vesničané (smaragdy). Mapy miniher jsou generované kódem (3 hotové), vlastní mapy se nahrávat nedají. Měna „mince“ je jednoduchá (za úkoly).
- **Chrání-li se svět před poškozením**: server ukládá každých 30 s; při násilném ukončení může být ztraceno posledních ≤30 s.
- **Mapa** ukazuje jen oblasti, kolem kterých hráči byli (mod kreslí dlaždice kolem hráčů); volba „celý svět“ není. Souřadnice a výška jsou 2D, ne izometrie. Barvy bloků jsou odhadnuté podle názvu bloku.
- **Statistika „objevené oblasti“, „obchodní transakce“, „aktivita týmů“** se nezaznamenává.
- **Role** (Owner…Spectator) jsou sady práv Luanti; Owner/Administrator mohou měnit práva ve hře příkazy.
- **Registrační kód** funguje jako brána v chatu (`/kod`), nikoli v přihlašovacím formuláři.
- **HTTPS vyžaduje instalaci certifikátu** na každém zařízení (nebo hromadné nasazení správcem). Bez toho klient nenaběhne.
- **Žádná podpora Chromebooků ověřena**; teoreticky stačí Chrome 110+ a přijetí certifikátu.
- WASM klient je pomalejší než nativní Luanti; první načtení stahuje ~20 MB (poté cache).
