# Yokoi Linux/Portmaster Device Notes

Install types, setup steps and quirks for each firmware and device. Find your
firmware in the table for your device's architecture, then check its notes below.

## PortMaster (64-bit)

Choose the [install type](#install-types) for your firmware.

| Firmware | Tested on | Install type | What else you need to do |
| --- | --- | --- | --- |
| [Stock Linux on RGDS/RGDS Plus](#stock-linux-on-rgds) | RGDS | Normal | Set Controller layout to RGDS |
| [Knulli](#knulli) | RG40XX-H | Normal | Install PortMaster, then switch A/B and X/Y |
| [SpruceOS](#spruceos) | TrimUI Brick, TrimUI Smart Pro S | Normal | Set Controller Mode to Nintendo |
| [MustardOS (muOS)](#mustardos-muos) | RG CubeXX, RG40XX-H (older version) | Split |  |
| [ArkOS](#arkos) | RG351, RGB30 | Normal |  |
| [dArkOS](#darkos) | RGB30 | Normal | Install PortMaster |
| [ROCKNIX](#rocknix) | RG ARC-S | Normal |  |
| [sdOS](#sdos) | RG ARC-S | Normal |  |
| [BananaOS](#bananaos) | RGDS, RGDS Plus | Normal | Install PortMaster from the Store |

## Linux (32-bit)

These devices have no PortMaster. They use a separate 32-bit build, packaged per
firmware.

| Firmware | Tested on | Install type | What else you need to do |
| --- | --- | --- | --- |
| [SpruceOS](#spruceos-on-miyoo-mini) | Miyoo Mini, Mini Plus | App |  |
| [OnionOS](#onionos) | Miyoo Mini, Mini Plus | Port | Install Ports Collection |

## Install types

These are for PortMaster devices. Both types need your own rompack. Generate an
**Android/RGDS rompack** as described in [CONVERT_ROM/README.md](../CONVERT_ROM/README.md), then copy
`yokoi_pack_rgds.ykp` into the `yokoi/` folder. Yokoi won't start without it, and
a 3DS rompack won't work. You can also use the hi-res ROM pack for devices with high resolution screens.

### Normal

`Yokoi.sh` and the `yokoi/` folder both go in the same `ports/` folder:

```text
ports/
├── Yokoi.sh
└── yokoi/
    └── yokoi_pack_rgds.ykp
```

### Split

`Yokoi.sh` and the `yokoi/` folder go in two different folders. On MustardOS,
both are on the same card:

```text
ROMS/
└── Ports/
    └── Yokoi.sh
ports/
└── yokoi/
    └── yokoi_pack_rgds.ykp
```

## Stock Linux on RGDS / RGDS Plus

Tested on an Anbernic RGDS / RGDS Plus.

The game folder is `/mnt/mmc/Ports/yokoi`. A launcher copied into
`/mnt/mmc/Roms/APPS` finds that same folder. If your device has both menu entries,
update both launcher copies.

SDL display 0 is the physical top panel and display 1 is the bottom panel. This
differs from Android's default display ordering but produces the same physical
top/bottom layout.

For a full shell trace over SSH:

```sh
bash -x /mnt/mmc/Ports/Yokoi.sh > /tmp/yokoi-launch.log 2>&1
cat /tmp/yokoi-launch.log
```

### Controller layout

The generic PortMaster mapping can interpret physical Select as SDL Guide and
physical Menu as SDL Back. Open settings with **R1** (or Select before correcting
this mapping), then set **Controller layout** to **RGDS**. The choice is saved
automatically; no file editing or launcher changes are needed.

RGDS layout exchanges the controller's SDL Back/Guide meanings so physical
**Menu opens settings**, **Select is Game B**, and **Start+Select saves and exits**.
Start, face buttons, shoulders, sticks and keyboard bindings remain unchanged.
This is an opt-in correction for the stock mapping: keep **Default** on other
handhelds, or on an RGDS whose firmware already maps Select/Menu correctly.
PortMaster's controller database is not modified.

## Knulli

Tested on an Anbernic RG40XX-H with the `scarab` build.

Knulli uses the [Normal](#normal) install type. Its `ports/` folder is `roms/ports`
on the `SHARE` partition, which is `/userdata/roms/ports` on the device.

**Install PortMaster first.** A freshly flashed card has PortMaster's installer but
not PortMaster itself, and nothing runs the installer for you. If `log.txt` says
`Missing PortMaster control.txt`, this step is still needed. Run **Install PortMaster**
from the **Additional Software** section of the Knulli menus.

**Switch the face buttons.** The controls are reversed until you change this
game option:

1. In the Ports list, highlight Yokoi.
2. Press and hold your confirm button (A or B) to open the per-game options.
3. Select **Advanced Game Options**.
4. Turn on **Switch A/B and X/Y**.

## SpruceOS

Tested on a TrimUI Brick and a TrimUI Smart Pro S. For the Miyoo Mini and Mini
Plus, see [SpruceOS on Miyoo Mini](#spruceos-on-miyoo-mini) instead.

SpruceOS uses the [Normal](#normal) install type. Its `ports/` folder is `Roms/ports`
on the card, which is `/mnt/SDCARD/Roms/ports` on the device.

Spruce's Ports controller mode defaults to X360. In Spruce's Ports list,
highlight Yokoi without launching it, press **X** to open its configuration,
then choose **Controller Mode → Nintendo** to match all printed face-button
labels. Yokoi uses the supplied SDL mapping without an additional button swap.

## MustardOS (muOS)

Tested on an Anbernic RG CubeXX and an Anbernic RG40XX-H (older MustardOS version).

MustardOS uses the [Split](#split) install type: `Yokoi.sh` goes in `ROMS/Ports`
and the game folder goes in `ports/yokoi`, including your rompack. The launcher
finds the game folder from there.

No extra setup needed.

## ArkOS

Tested on an Anbernic RG351 and a PowKiddy RGB30.

ArkOS uses the [Normal](#normal) install type. Its `ports/` folder is `/roms/ports`
on the device, or `/roms2/ports` if your games are on a second SD card.

No extra setup needed.

## dArkOS

Tested on a PowKiddy RGB30.

dArkOS uses the [Normal](#normal) install type. Its `ports/` folder is `ports` in
the `roms` folder.

**Install PortMaster first.** Run the PortMaster install from the Options menu,
then copy Yokoi across.

## ROCKNIX

Tested on an Anbernic RG ARC-S.

ROCKNIX uses the [Normal](#normal) install type. Its `ports/` folder is `roms/ports`,
which is `/storage/roms/ports` on the device.

ROCKNIX keeps PortMaster under `/storage` and may have no `/roms` path. The launcher
checks the `/storage` locations and a `PortMaster` folder alongside itself.

No extra setup needed.

## sdOS

Tested on an Anbernic RG ARC-S.

[sdOS](https://staticdivisions.com/sdos/) uses the [Normal](#normal) install type and
works the same way as [ROCKNIX](#rocknix).

No extra setup needed.

## BananaOS

Tested on an Anbernic RGDS Plus.

[BananaOS](https://github.com/JorreFog/BananaLinux) uses the [Normal](#normal) install
type. Its `ports/` folder is `roms/ports` on the card, which is `/data/roms/ports` on
the device.

**Install PortMaster first.** PortMaster is not built in: install it from the
BananaOS Store, then copy Yokoi across.

BananaOS turns off the bottom panel's backlight when it starts a port, because it
expects ports to use only the top panel. The launcher turns that backlight back on so
Yokoi can use both screens, and BananaOS turns it off again when Yokoi exits. If the
bottom screen stays dark, check `log.txt` for a `BananaOS:` line.

Use **Controller layout** setting **RGDS**. **Select** or **R1** opens settings.

## SpruceOS on Miyoo Mini

Tested on a Miyoo Mini and a Mini Plus.

Unzip `Yokoi_Game_Watch_emulator_Miyoo_spruce.zip` onto the root of the card and
put your `yokoi_pack_rgds.ykp` (the Android/RGDS rompack from
[CONVERT_ROM/README.md](../CONVERT_ROM/README.md)) in `App/Yokoi/`. Yokoi appears
under **Apps → Yokoi**.

On the Mini, spruceOS has no Ports system or PortMaster (it shows those only on
64-bit devices), so Yokoi is installed as an app. The app is listed only on the
Mini family, so a card shared with 64-bit devices shows it only on the Mini; those
devices keep using `Roms/ports/Yokoi.sh`.

The Mini's buttons need no setup: **MENU** or **R1** opens settings and
**START+SELECT** saves and exits. L2 and R2 are unused.

Sound plays through the firmware's `audioserver` when it is running, so the system
volume applies; otherwise Yokoi drives the audio device directly. Launch output,
including the audio route, is in `log.txt` in `App/Yokoi/`.

## OnionOS

Tested on a Miyoo Mini and a Mini Plus with Onion 4.3.1.

Unzip `Yokoi_Game_Watch_emulator_Miyoo_Onion.zip` onto the root of the card and
put your `yokoi_pack_rgds.ykp` (the Android/RGDS rompack from
[CONVERT_ROM/README.md](../CONVERT_ROM/README.md)) in `Roms/PORTS/Games/Yokoi/`.
Yokoi appears under **Ports → Emulators → Yokoi**.

**Install Ports Collection first.** Onion's Ports system comes from the
**Ports Collection** package in the Package Manager.

**Import the port.** After copying Yokoi onto the card, open the **Ports** section
and select **Import ports** once. Yokoi then appears in the list.

The Mini's buttons need no setup: **MENU** or **R1** opens settings and
**START+SELECT** saves and exits. L2 and R2 are unused.

Sound plays through Onion's `audioserver`, so the system volume applies. Launch
output, including the audio route, is in `log.txt` in `Roms/PORTS/Games/Yokoi/`.
