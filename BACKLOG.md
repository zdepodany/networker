# Backlog

## Verze OS

### PS5 – verze systémového softwaru
DDP dotaz (`PlayStationDiscovery`) už běží a slouží k detekci klidového režimu (`620 Server Standby`).
Pole `system-version` se ukládá surově do `Device.playStationSystemVersion` a v detailu se ukazuje jako
„Systémový software“.

- 27. 11. 2026 konzole v klidovém režimu poslala `system-version:14230000`.
- **Ověřit:** porovnat s verzí v menu PS5 (Nastavení → Systém → Systémový software) a podle toho
  hodnotu převádět na čitelnou verzi (a případně ji zapisovat do `osVersion` / `osName = "PS5"`).

### Samsung TV – číslo verze softwaru
Tizen se už zjišťuje z UPnP `sec:ProductCap` (`Tizen,Y2025` → Tizen 9.0). AirPlay TXT navíc obsahuje
`fv=p20.T-KSU2ECDEUC-0090-2230.0` – `2230.0` vypadá jako verze softwaru z menu TV.
Ověřit v TV (Nastavení → Podpora → O této TV → Verze softwaru) a pokud sedí, zobrazit ji.

## Bluetooth zařízení v dosahu

Nový tab „Bluetooth zařízení“ – přehled BT zařízení v okolí bez párování. Sken ve výchozím stavu
**ručně** (tlačítko Skenovat, ~10 s), volitelně interval jako u Sítí v dosahu
(`bluetooth.scanInterval` v UserDefaults, `runLiveBluetoothScan()` obdobně jako `runLiveWiFiScan()`).

### Co jde zjistit bez spárování
- **Pasivní BLE sken** (`CBCentralManager.scanForPeripherals`): RSSI, TX power (hrubý odhad vzdálenosti),
  local name, manufacturer data s Company ID (výrobce – `company_identifiers.yaml` od Bluetooth SIG →
  `company-ids.tsv` přes `update_device_data.py`), service UUIDs (typ zařízení), connectable.
- **Dekódovatelné payloady:**
  - Apple Continuity (0x004C) – AirPods (model, baterie L/P/pouzdro, víko), Nearby Info (typ zařízení,
    zamčeno/aktivní), AirDrop, Handoff, iBeacon.
  - Find My (0x004C, typ 0x12) – AirTagy / zařízení oddělená od majitele.
  - Google Fast Pair (0xFE2C) – model ID sluchátek; Microsoft Swift Pair / CDP (0x0006).
  - BTHome (0xFCD2), Xiaomi MiBeacon (0xFE95, jen nešifrované / pvvx firmware), Govee – teplota, vlhkost, baterie.
  - Matter commissioning (0xFFF6) – VID/PID → existující `matter-vendors.tsv` / `matter-products.tsv`.
  - Tile (0xFEED), Samsung SmartTag (0xFD5A), iBeacon, Eddystone.
- **GATT bez párování, jen na vyžádání** (tlačítko „Zjistit podrobnosti“, nikdy automaticky):
  Device Information 0x180A (výrobce, model, firmware → `OSVersion`), Battery 0x180F, Generic Access (jméno).
- **Klasický BT (IOBluetooth):** `IOBluetoothDeviceInquiry` najde jen viditelná zařízení (párovací režim),
  ale vrací skutečnou MAC (→ OUI) a Class of Device. Spárovaná zařízení Macu + baterie Apple příslušenství
  přes `system_profiler SPBluetoothDataType -json`.

### Limity
- macOS neukazuje MAC BLE zařízení; `CBPeripheral.identifier` je UUID specifické pro Mac a telefony/hodinky
  rotují adresu cca po 15 min → jedno zařízení se objeví vícekrát. **Neukládat do SwiftData**, jen paměťová
  historie (10 min, obdoba `WiFiSignalHistory`), slučování heuristicky podle otisku.
- `NSBluetoothAlwaysUsageDescription` v `project.yml`; oprávnění jen v podepsané appce → sken ověřovat v appce,
  dekodéry testovat v `swift test` na zachycených bajtech.
- iOS: sken bez filtru služeb jen v popředí.

### Architektura (návrh)
- NetworkerCore `Discovery/Bluetooth/`: `BluetoothScanner` (`scan(duration:)`, live `AsyncStream`),
  hodnotový `BluetoothDevice`, `AdvertisementDecoder` + dílčí dekodéry (čisté funkce nad `Data`),
  `BluetoothClassifier` (kind → stejné ikony jako síťová zařízení), `GATTInspector`, `BluetoothSignalHistory`.
- App: `AppModel.nearbyBluetooth`, `liveBluetoothInterval`, `NearbyBluetoothView`.

### UI
- Toolbar: Skenovat + picker Ručně / 10 s / 30 s / průběžně.
- Filtry: typ (sluchátka, telefony, senzory, sledovače, ostatní), skrýt anonymní, minimální RSSI.
- Řádek: ikona, jméno nebo „Apple iPhone (anonymní)“, výrobce, signál + vzdálenost, hodnoty senzorů, baterie AirPods.
- Detail: graf RSSI, raw advertisement (hex), „Zjistit podrobnosti“ (GATT).
- Sekce „Spárovaná s tímto Macem“.

### Fáze
1. MVP – oprávnění, scanner, Company ID, tab, ruční sken + interval, RSSI historie.
2. Dekodéry – Apple Continuity, Find My, Fast Pair, Microsoft, Matter BLE, klasifikace + ikony.
3. Senzory – BTHome, MiBeacon, Govee.
4. GATT podrobnosti + spárovaná zařízení.
5. Extra – hledání zařízení (horko/zima podle RSSI), upozornění na cizí sledovač, propojení s mapou sítě
   (BLE jméno = hostname/Bonjour → badge „Bluetooth v dosahu“), Matter v párovacím režimu přes BLE.

### Otevřené otázky
- Anonymní šum (desítky „Apple, bez jména“) ve výchozím stavu skrýt?
- Jsou doma BLE teploměry (Xiaomi, Govee…)? Pokud ano, posunout fázi 3 dopředu.
- Spárovaná zařízení Macu v tomto tabu, nebo zvlášť?
