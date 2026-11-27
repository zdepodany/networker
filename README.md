# Networker

Přehled domácí sítě pro macOS (později i iOS): mapa zařízení, jejich identifikace a monitoring internetu.

## Struktura

```
project.yml                      # XcodeGen – z něj se generuje Networker.xcodeproj
Packages/NetworkerCore/          # sdílené jádro (macOS + iOS)
  Discovery/                     # ICMP ping sweep, ARP (sysctl), Bonjour, SSDP/UPnP, OUI výrobci
  Models/                        # DiscoveredHost, DeviceKind, DeviceClassifier
  Store/                         # SwiftData modely (Device, PresenceEvent) + slučování skenů
  Monitoring/                    # InternetMonitor – latence, ztrátovost, výpadky; SpeedTester – měření rychlosti (Cloudflare)
  Resources/oui.tsv              # IEEE MA-L registr (MAC prefix → výrobce)
Apps/macOS/Networker/            # SwiftUI aplikace (mapa, seznam, detail, internet, menu bar)
```

## Build

```sh
xcodegen generate
xcodebuild -project Networker.xcodeproj -scheme Networker -derivedDataPath build/DerivedData -allowProvisioningUpdates build
open build/DerivedData/Build/Products/Debug/Networker.app
```

Testy jádra: `cd Packages/NetworkerCore && swift test`

## Oprávnění (důležité)

- **Lokální síť** – při prvním spuštění macOS zobrazí dialog; bez povolení aplikace vidí jen router.
- **Network Topology Observation** (`com.apple.developer.networking.topology-observation`) – od macOS 27 bez
  tohoto entitlementu systém aplikacím skrývá MAC adresy (ARP tabulka je prázdná, rozhraní vrací `02:00:00:00:00:00`).
  Vyžaduje provisioning profil → automatické podepisování s týmem.
- Oprávnění se vážou k procesu aplikace – podprocesy (`/usr/sbin/arp`) ani CLI binárky je nedědí, proto se ARP čte přímo přes `sysctl`.

## Poznámky

- Aplikace je bez sandboxu, jen pro osobní použití.
- Router TP-Link Archer VR300 nemá použitelné API – vše se zjišťuje skenováním z Macu.
- Historie latence je zatím jen v paměti (poslední hodina), zařízení a historie připojení jsou ve SwiftData.
- Test rychlosti používá `speed.cloudflare.com` (`__down` / `__up`, max. 50 MB na požadavek); historie měření je v UserDefaults (`speedtest.history`).
