# Backlog

## Verze OS

### PS5 – verze systémového softwaru
PS5 odpovídá na discovery protokol Remote Play (DDP) a podle open-source klientů (chiaki, pyremoteplay)
posílá v odpovědi pole `system-version`.

- Dotaz: UDP unicast na port **9302** (PS4: 987), payload
  `SRCH * HTTP/1.1\ndevice-discovery-protocol-version:00030010\n`.
- Očekávaná odpověď: `HTTP/1.1 200 Ok` (zapnutá) / `620 Server Standby` (klidový režim) + řádky `host-type:PS5`,
  `host-name:…`, `system-version:…`.
- **Před implementací ověřit na skutečné konzoli:** formát `system-version` (např. `07020001`) a jak se převádí
  na verzi v menu PS5 (Nastavení → Systém → Systémový software). Porovnat s tím, co konzole ukazuje.
- 27. 11. 2026 konzole (192.168.1.114, MAC Sony Interactive) neodpovídala ani na ping – byla vypnutá nebo
  v klidovém režimu bez síťových funkcí. Zkusit znovu se zapnutou konzolí.
- Zařadit dotaz jen pro zařízení s výrobcem Sony Interactive (MAC OUI), ne broadcast na celou síť.

### Samsung TV – číslo verze softwaru
Tizen se už zjišťuje z UPnP `sec:ProductCap` (`Tizen,Y2025` → Tizen 9.0). AirPlay TXT navíc obsahuje
`fv=p20.T-KSU2ECDEUC-0090-2230.0` – `2230.0` vypadá jako verze softwaru z menu TV.
Ověřit v TV (Nastavení → Podpora → O této TV → Verze softwaru) a pokud sedí, zobrazit ji.
