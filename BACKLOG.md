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
