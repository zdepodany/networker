# Networker

A native macOS app for keeping an eye on your home network. It maps every device on the LAN, works out what each one is, tracks when it comes and goes, and monitors the quality of your internet connection. Everything runs locally on the Mac, with no router API, cloud account or agent on the devices.

> The UI is currently in Czech. An iOS version is planned and will share the same core package.

## Download

Grab the latest signed and notarized build from [Releases](https://github.com/zdepodany/networker/releases/latest). It requires macOS 15 or later.

## Features

- **Network map:** an interactive topology of the router, Wi-Fi extenders, access points and Thread border routers with their devices. You can drag nodes to arrange them.
- **Device identification:** vendor from the MAC address (IEEE OUI), device type and model from Bonjour, UPnP and hostnames, and an OS version estimate (Apple devices, Samsung TVs). Matter and Thread devices are listed too.
- **Presence history:** remembers every device, shows when it was online, and sends a notification when an unknown device joins your network.
- **Internet monitor:** latency, jitter and packet loss to the router, Cloudflare and Google, plus an outage log kept for one year.
- **Speed test:** download, upload and latency under load, graded for bufferbloat. History is kept per network.
- **Nearby Wi-Fi:** access points in range with signal history, channels, Wi-Fi standards and security warnings.
- **Device actions:** Wake-on-LAN, and a quick link to a device's web interface.
- **Menu bar mode:** runs in the background with network status in the menu bar and can launch at login.

**Safe on networks that aren't yours.** Networker only scans automatically on networks you've marked as *My network*. Anywhere else, such as work or café Wi-Fi, it scans only when you ask.

## Tech stack

- **Swift 6** with strict concurrency (actors, `async`/`await`, `Sendable`)
- **SwiftUI** with **Observation** (`@Observable`), **Swift Charts** and `MenuBarExtra`
- **SwiftData** for devices and presence history, with lightweight migrations
- **Network.framework** (`NWPathMonitor`, `NWConnection`) and BSD sockets:
  - raw ICMP ping sweep
  - SSDP/UPnP discovery
  - the ARP table read straight from the kernel through `sysctl`
- **Bonjour / mDNS** (`NWBrowser`, `dns-sd`) to discover services, Matter and Thread
- **CoreWLAN** and **CoreLocation** to scan Wi-Fi and read the access point's BSSID
- **UserNotifications** and **ServiceManagement** for alerts and launch at login
- **Swift Testing** for the core package's unit tests
- **XcodeGen**, so the Xcode project is generated from `project.yml`
- **Python** script that builds the vendor and model databases from Wireshark `manuf`, Apple device identifiers and the CSA Matter DCL

## Architecture

```
Packages/NetworkerCore/      # all logic, platform-independent Swift package
  Discovery/                 # ping sweep, ARP, Bonjour, SSDP, Matter, Wi-Fi, extender detection
  Models/                    # discovered hosts, device classification, OS version heuristics
  Store/                     # SwiftData models and merging scans into persistent devices
  Monitoring/                # internet monitor, outage history, speed test
  Actions/                   # Wake-on-LAN, web interface lookup
Apps/macOS/Networker/        # thin SwiftUI app: map, device list, detail, internet, speed, settings
scripts/                     # build helper and device data generator
```

One scan runs the ICMP sweep, Bonjour and SSDP concurrently. It then reads the ARP table, resolves hostnames and identifies devices. Finally the result is merged into SwiftData. A device's identity is its MAC address. The merge also handles devices behind Wi-Fi extenders, which hide their clients behind the extender's own MAC.

## Building

Requires macOS 15+, a recent Xcode (developed with Xcode 27) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
scripts/rebuild.sh                            # generate project, build signed Debug app, (re)launch it
cd Packages/NetworkerCore && swift test       # core unit tests
```

Starting with macOS 27, the system hides MAC addresses from apps that lack the `com.apple.developer.networking.topology-observation` entitlement. That entitlement needs a provisioning profile, so set `DEVELOPMENT_TEAM` in `project.yml` to your own team before you build.

On first launch, macOS asks for permissions:

- **Local Network** is required to scan the network.
- **Location** is optional. Without it, macOS hides the Wi-Fi network's name and the access point's BSSID. Networker never reads your location.

## Privacy

Scan results stay on your Mac. Networker contacts only these outside services: `speed.cloudflare.com` for speed tests, `api.ipify.org` to show your public IP, and ICMP pings to `1.1.1.1` and `8.8.8.8` to measure latency.

## License

[MIT](LICENSE)
