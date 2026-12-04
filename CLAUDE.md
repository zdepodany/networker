# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Networker je osobní monitor domácí sítě pro macOS (později i iOS): mapa zařízení, jejich identifikace, historie připojení a monitoring internetu. Kód, komentáře a UI texty jsou česky. `README.md` je anglicky.

## Commity

Od prosince 2026 používáme [Conventional Commits](https://www.conventionalcommits.org/) psané **anglicky**: `typ(scope): popis` v rozkazovacím způsobu, malým písmenem, bez tečky na konci. Typy: `feat`, `fix`, `refactor`, `perf`, `test`, `docs`, `build`, `chore`. Scope je volitelný a označuje oblast (`scan`, `matter`, `wifi`, `speedtest`, `ui` …), např. `feat(wifi): show signal history for nearby networks`. Starší commity jsou česky ve stylu `Oblast: popis`.

## Příkazy

```sh
scripts/rebuild.sh                          # xcodegen + podepsaný Debug build + restart běžící appky (hlavní cesta)
scripts/release.sh                          # Release build podepsaný Developer ID, notarizovaný .dmg
cd Packages/NetworkerCore && swift test     # testy jádra (Swift Testing, ne XCTest)
swift test --filter ParsingTests            # jedna sada; konkrétní test: --filter "ParsingTests/ipv4RoundTrip"
python3 -I scripts/update_device_data.py    # přegeneruje Resources/oui.tsv a apple-models.tsv
```

Ruční build: `xcodegen generate && xcodebuild -project Networker.xcodeproj -scheme Networker -derivedDataPath build/DerivedData -allowProvisioningUpdates build`, výsledek v `build/DerivedData/Build/Products/Debug/Networker.app`.

- `Networker.xcodeproj` je generovaný a v `.gitignore` – nastavení targetu (Info.plist klíče, podepisování, `NSBonjourServices`) se mění v `project.yml`, nikdy v projektu.
- `NSBonjourServices` v `project.yml` musí odpovídat `BonjourDiscovery.serviceTypes`; při přidání typu služby upravit obojí.
- Swift 6 (strict concurrency), deployment target macOS 15 / iOS 18.

## Oprávnění a ověřování skenů

- Od macOS 27 systém bez entitlementu `com.apple.developer.networking.topology-observation` skrývá MAC adresy (prázdná ARP tabulka, rozhraní vrací `02:00:00:00:00:00`). Entitlement vyžaduje provisioning profil → automatické podepisování s týmem.
- Oprávnění (lokální síť, topologie) se vážou k procesu podepsané appky; `swift test`, CLI binárky ani podprocesy je nemají. Chování skenování (MAC, výrobci, extendery) proto ověřovat jen ve spuštěné appce, ne v testech/CLI. Proto se ARP čte přímo přes `sysctl` (`ARPTable`), ne přes `/usr/sbin/arp`.
- Povolení polohy je potřeba jen kvůli BSSID připojeného Wi-Fi AP (`LocationAuthorizer`, `WiFiScanner`).
- `DNSServiceQueryRecord` v appce selže s -65555 (NoAuth) i s typem v `NSBonjourServices` – TXT záznamy `_device-info` se proto čtou přes `/usr/bin/dns-sd` subprocess (`Shell.run`).
- Stejně tak `NWBrowser` pro `_matterc._udp` (Matter v režimu párování) v appce skončí NoAuth – prochází se přes `dns-sd -B`, hostname a TXT přes `dns-sd -L` (`BonjourDiscovery.commissionableType`). V terminálu/CLI `NWBrowser` funguje, takže to jde ověřit jen v appce (log: `DNSServiceBrowse failed: NoAuth`).
- Aplikace je bez sandboxu, ale s hardened runtime (nutný pro notarizaci). Release: `scripts/release.sh` (Developer ID → notarizace → `.dmg` v `build/release/`). Potřebuje certifikát Developer ID Application a notarytool profil `networker-notary`.

## Architektura

Dvě části: Swift package `Packages/NetworkerCore` (veškerá logika, sdílená pro macOS/iOS) a tenká SwiftUI appka `Apps/macOS/Networker`.

**Tok jednoho skenu:**
1. `AppModel` (`@MainActor @Observable`) plánuje automatické skeny (každých 120 s + při změně sítě přes `NWPathMonitor`), drží `InternetMonitor` a `SpeedTester` a vlastní SwiftData `ModelContainer`. Automatický sken proběhne **jen v síti označené jako „Moje síť“** (`trustedNetworks`, první viděná síť se označí sama). Jinak se přes `NetworkScanner.identifyNetwork()` jen pasivně zjistí síť (route + ARP, žádné pakety) a skenuje se jen ručně. Ping sweep a HTTP sondy v cizí síti by mohly porušit její pravidla nebo spustit IDS.
2. `NetworkScanner` (actor) orchestruje: souběžně ICMP ping sweep, Bonjour a SSDP/UPnP → pak čtení ARP, reverse DNS, detekce extenderů, výrobce podle OUI. Výsledek je `ScanResult` s hodnotovými `DiscoveredHost`. Velké sítě se skenují jen v /22 kolem vlastní adresy.
3. `DeviceStore.apply` sloučí `ScanResult` do perzistentních `Device` / `PresenceEvent` (SwiftData) a vrátí `ApplySummary` (nová / online / offline zařízení → notifikace). Offline až po `offlineAfterMissedScans` vynechaných skenech.
4. `DeviceClassifier` odvozuje `DeviceKind` z vendoru, Bonjour služeb, UPnP a hostname; `OSVersion` odhaduje verzi OS (TXT záznamy, verze AirPlay/Rapport, Samsung `ProductCap`).

**Identita zařízení (důležité při změnách `DeviceStore`):**
- Zařízení patří síti `networkKey` = MAC brány (dokud není známá, dočasně podsíť; záznamy se pak převedou).
- Identita = MAC, bez MAC = IP. Záznam bez MAC na stejné IP se po zjištění MAC sloučí („ghost“) a smaže.
- Jedna MAC na více IP = jedno zařízení (`otherIPAddresses`) – **kromě** extenderu: Wi-Fi repeater překládá MAC klientů na svou, takže klienti za ním mají identitu `extenderClientKey` = `MAC|IP` (při změně IP dohledání podle jména). Extender se detekuje přes `ExtenderDetector` (webové rozhraní), výsledky cachované v `NetworkScanner`.
- Matter uzly (`_matter._tcp`): hostname a adresy se dohledávají přes `dns-sd -L`/`-G` (`MatterDiscovery`). Uzel s IPv4, MAC v hostname nebo IPv6 shodnou s border routerem (`_meshcop._udp`) se přidá jako služba k IPv4 zařízení; zbytek (Thread) se ukládá jako samostatné `Device` s `matterHostname`, identita = instance `<fabric>-<node>` v `matterInstances`, `ipAddress` je IPv6. Na mapě visí na border routeru. Výrobce/produkt/typ přichází jen z `_matterc._udp` (režim párování) se stejným hostname a ukládá se natrvalo (`matterVendorID` …).
- Nové vlastnosti `@Model Device` přidávat s výchozí hodnotou (`= nil` / `= false`), aby prošla lehká migrace existujícího úložiště.

**PlayStation:** zařízením s výrobcem Sony Interactive (včetně starých ARP záznamů – konzole v klidu nereaguje na ping) posílá `PlayStationDiscovery` DDP dotaz na UDP 9302/987. `620 Server Standby` → zařízení je online s `Device.isAsleep` (měsíc na ikoně, „Klidový režim“). Funguje jen se zapnutým „Zůstat připojeno k internetu“ v klidovém režimu konzole.

**Akce (`Actions/`):** `WakeOnLAN` posílá magic packet broadcastem podsítě i 255.255.255.255 (ne pro zařízení za extenderem – jejich MAC patří extenderu). `WebInterface` při otevření detailu zkouší TCP porty 80/443/8080/8443 a nabídne odkaz.

**Předvolby:** okno Nastavení (`SettingsView`) – běh na pozadí po zavření okna (`AppDelegate` přepíná `activationPolicy` mezi `.regular` a `.accessory`), spouštění po přihlášení (`SMAppService`; při spuštění jako login item se hlavní okno hned zavře).

**Ostatní stav:** surová měření latence jen v paměti (poslední hodina); výpadky (1 rok) a 5minutové souhrny latence (30 dní) `InternetMonitor` ukládá do `~/Library/Application Support/Networker/internet-history.json` (`InternetHistoryStore`, výpadek otevřený při ukončení appky se po startu uzavře časem posledního uložení), historie signálu okolních Wi-Fi AP jen v paměti (10 min, `WiFiSignalHistory`; tab „Sítě v dosahu“ skenuje živě po 10 s, jinak se okolí skenuje jednou za 5 min), historie testů rychlosti v UserDefaults (`speedtest.history`, každé měření nese `networkKey` a SSID; UI ukazuje jen aktuální síť, ostatní přes filtr), důvěryhodné sítě a poslední `networkKey` v UserDefaults. Test rychlosti používá `speed.cloudflare.com` (`__down`/`__up`, max. 50 MB na požadavek).

**Data:** `Resources/oui.tsv` (MAC prefix 6/7/9 hex znaků pro MA-L/MA-M/MA-S → výrobce, zdroj Wireshark `manuf`) , `apple-models.tsv` (model identifier → marketingový název) a `matter-vendors.tsv` / `matter-products.tsv` (Matter vendor ID a `VID:PID` → výrobce, produkt, device type; zdroj CSA DCL). Ruční doplňky Apple modelů jsou v `APPLE_EXTRA` ve skriptu – soubory needitovat ručně.

## Kontext

- Router TP-Link Archer VR300 nemá použitelné API – vše se zjišťuje skenováním z Macu.
- `BACKLOG.md` obsahuje rozpracované nápady, které je třeba před implementací ověřit na skutečném zařízení.
