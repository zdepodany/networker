#!/usr/bin/env python3
"""Přegeneruje přibalená data o zařízeních v NetworkerCore/Resources.

- oui.tsv          – výrobci podle prefixu MAC: IEEE MA-L (24 bit), MA-M (28 bit), MA-S + IAB (36 bit).
                     Zdroj: Wireshark `manuf` (generovaný z registrů IEEE; IEEE samo automatické
                     stahování blokuje). Klíč = prefix jako hex bez oddělovačů (6, 7 nebo 9 znaků).
- apple-models.tsv – Apple model identifier → marketingový název (`MacBookPro18,3` → „MacBook Pro …“).
                     Zdroj: github.com/kyle-seongwoo-jun/apple-device-identifiers (MIT) + ruční doplňky.
- matter-vendors.tsv  – Matter vendor ID (desítkově) → výrobce.
- matter-products.tsv – `VID:PID` (desítkově) → název produktu, typ zařízení (Matter device type ID).
                     Zdroj: CSA Distributed Compliance Ledger (on.dcl.csa-iot.org, veřejné REST API).

Spuštění:  python3 -I scripts/update_device_data.py
"""

import gzip
import json
import pathlib
import sys
import urllib.parse
import urllib.request

RESOURCES = pathlib.Path(__file__).resolve().parent.parent / "Packages/NetworkerCore/Sources/NetworkerCore/Resources"
MANUF_URL = "https://www.wireshark.org/download/automated/data/manuf.gz"
APPLE_BASE = "https://raw.githubusercontent.com/kyle-seongwoo-jun/apple-device-identifiers/main/"
APPLE_FILES = ["ios", "mac", "tvos", "watchos", "visionos"]
DCL_BASE = "https://on.dcl.csa-iot.org/dcl/"

# Zařízení, která upstream seznam nemá (HomePod, AirPort).
APPLE_EXTRA = {
    "AudioAccessory1,1": "HomePod",
    "AudioAccessory1,2": "HomePod",
    "AudioAccessory5,1": "HomePod mini",
    "AudioAccessory6,1": "HomePod (2nd generation)",
    "AirPort6,1": "AirPort Extreme",
    "AirPort7,120": "AirPort Extreme (802.11ac)",
}

# Počet hex znaků klíče podle délky prefixu v bitech.
PREFIX_HEX_LENGTH = {24: 6, 28: 7, 36: 9}


def fetch(url: str) -> bytes:
    request = urllib.request.Request(url, headers={"User-Agent": "networker-data-update"})
    with urllib.request.urlopen(request, timeout=60) as response:
        return response.read()


def build_oui() -> int:
    text = gzip.decompress(fetch(MANUF_URL)).decode("utf-8")
    entries: dict[str, str] = {}
    for line in text.splitlines():
        if not line or line.startswith("#"):
            continue
        columns = [c.strip() for c in line.split("\t")]
        if len(columns) < 2:
            continue
        prefix, _, bits = columns[0].partition("/")
        bits = int(bits) if bits else 24
        if bits not in PREFIX_HEX_LENGTH:
            continue
        name = columns[2] if len(columns) > 2 and columns[2] else columns[1]
        if not name or name.lower().startswith("ieee registration authority"):
            continue
        key = prefix.replace(":", "").replace("-", "").upper()[: PREFIX_HEX_LENGTH[bits]]
        entries[key] = " ".join(name.split())
    lines = [f"{key}\t{name}" for key, name in sorted(entries.items())]
    (RESOURCES / "oui.tsv").write_text("\n".join(lines) + "\n", encoding="utf-8")
    return len(lines)


def build_apple_models() -> int:
    models: dict[str, str] = {}
    for platform in APPLE_FILES:
        data = json.loads(fetch(f"{APPLE_BASE}{platform}-device-identifiers.json"))
        for identifier, name in data.items():
            if "," not in identifier:  # simulátory (i386, arm64 …)
                continue
            if isinstance(name, list):
                # Více variant (např. 21,5″ a 27″ iMac) – společný základ, jinak všechny.
                unique = list(dict.fromkeys(name))
                name = unique[0] if len(unique) == 1 else " / ".join(unique)
            models[identifier] = name
    models.update(APPLE_EXTRA)
    lines = [f"{key}\t{name}" for key, name in sorted(models.items())]
    (RESOURCES / "apple-models.tsv").write_text("\n".join(lines) + "\n", encoding="utf-8")
    return len(lines)


def clean(value: str) -> str:
    """Jeden řádek bez tabulátorů – hodnoty v DCL bývají s mezerami a konci řádků navíc."""
    return " ".join(str(value).split())


def fetch_dcl(path: str, key: str) -> list[dict]:
    """Stáhne všechny stránky seznamu z DCL (stránkování přes `pagination.next_key`)."""
    items: list[dict] = []
    next_key = ""
    while True:
        query = {"pagination.limit": "1000"}
        if next_key:
            query["pagination.key"] = next_key
        data = json.loads(fetch(f"{DCL_BASE}{path}?{urllib.parse.urlencode(query)}"))
        items.extend(data.get(key, []))
        next_key = (data.get("pagination") or {}).get("next_key") or ""
        if not next_key:
            return items


def build_matter() -> tuple[int, int]:
    vendors: dict[int, str] = {}
    for vendor in fetch_dcl("vendorinfo/vendors", "vendorInfo"):
        name = clean(vendor.get("companyPreferredName") or vendor.get("vendorName") or "")
        if name:
            vendors[int(vendor["vendorID"])] = name
    lines = [f"{vid}\t{name}" for vid, name in sorted(vendors.items())]
    (RESOURCES / "matter-vendors.tsv").write_text("\n".join(lines) + "\n", encoding="utf-8")

    products: dict[tuple[int, int], tuple[str, int]] = {}
    for model in fetch_dcl("model/models", "model"):
        name = clean(model.get("productName") or model.get("productLabel") or "")
        if name:
            products[(int(model["vid"]), int(model["pid"]))] = (name, int(model.get("deviceTypeId") or 0))
    product_lines = [f"{vid}:{pid}\t{name}\t{device_type}" for (vid, pid), (name, device_type) in sorted(products.items())]
    (RESOURCES / "matter-products.tsv").write_text("\n".join(product_lines) + "\n", encoding="utf-8")
    return len(lines), len(product_lines)


def main() -> int:
    print(f"oui.tsv: {build_oui()} prefixů")
    print(f"apple-models.tsv: {build_apple_models()} modelů")
    vendor_count, product_count = build_matter()
    print(f"matter-vendors.tsv: {vendor_count} výrobců, matter-products.tsv: {product_count} produktů")
    return 0


if __name__ == "__main__":
    sys.exit(main())
