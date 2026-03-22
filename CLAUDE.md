# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Open-source macOS (10.14+) CoreMIDI universal 64-bit device driver for M-Audio MIDISPORT USB MIDI interfaces, being ported to NeXTSTEP/OpenStep.

- `midisport-macos/` — Original macOS driver (CoreMIDI plugin + firmware downloader daemon)
- `USBMidisport/` — **NeXTSTEP port** (IODevice-based kernel driver, modeled on USBPrinter)
- `examples/UsbOHCI/` — USB OHCI host controller driver (running on the target system)
- `examples/USBPrinter/` — Reference USB device driver used as structural template for the port
- `docs/` — DriverKit documentation

## Build Commands

Build everything (driver + firmware downloader + installer package):
```bash
cd midisport-macos
xcodebuild -project MIDISPORT.xcodeproj -target Package -configuration Deployment install
```

Debug build (produces log at `/tmp/MIDISPORT_debug_XXX.log`):
```bash
cd midisport-macos
xcodebuild -project MIDISPORT.xcodeproj -target MIDISPORT -configuration Development install
```

Individual targets: `MIDISPORT` (driver plugin), `MIDISPORTFirmwareDownloader` (firmware loader), `Package` (installer .pkg).

There is no automated test suite. Testing is done manually via Audio MIDI Setup.app.

## Architecture

The system has two cooperating components:

### CoreMIDI Driver Plugin (`MIDISPORT/`)
- `MIDISPORTUSBDriver` → `USBMIDIDriverBase` → `MIDIDriver` class hierarchy
- Implements CoreFoundation Plugin Interface (CFPlugIn) for CoreMIDI
- Handles MIDI I/O over USB bulk endpoints using 4-byte packet format
- Installs to `/Library/Audio/MIDI Drivers/MIDISPORT.plugin`

### Firmware Downloader Daemon (`MIDISPORTFirmwareDownloader/`)
- Runs as a launchd system daemon, monitors USB bus for MIDISPORT devices in "cold boot" state
- Downloads Intel Hex firmware to Cypress EZ-USB 8051 microcontroller via USB control transfers
- Device re-enumerates with new product ID after firmware load, then the CoreMIDI driver takes over
- `MIDISPORT_devices.xml` defines device product IDs, port counts, and firmware paths
- `EZLoader` implements the firmware download protocol; `HardwareConfiguration` parses the XML config

### Key Design Decisions
- Firmware files are not bundled (licensing); users download separately from usb-midi-fw.sourceforge.net
- `USBMIDIDriverBase` is designed as a reusable base for other USB MIDI drivers
- Devices have distinct cold-boot and warm-boot USB product IDs (vendor 0x0763)

## Version Bumps

Update all three locations:
1. `MIDISPORT.xcodeproj/project.pbxproj` — `CURRENT_PROJECT_VERSION`
2. `MIDISPORT/Info-MIDISPORT.plist` — `CFBundleShortVersionString`
3. `MIDISPORT/en.lproj/InfoPlist.strings` — localized version string

## NeXTSTEP Driver (USBMidisport/)

### Structure (mirrors USBPrinter exactly)
- `USBMidisport.h/.m` — Main driver (IODevice subclass, OHCI_Interface protocol)
- `EZLoader.h/.m` — EZ-USB firmware download protocol (vendor-specific USB control transfers)
- `IntelHexFile.h/.m` — Intel HEX file parser for firmware images
- `USBMidisportIOCTL.h` — IOCTL command definitions
- `usbmidi.h` — USB descriptor structures (long config descriptor)
- `PostLoad.tproj/` — Creates `/dev/usbmidi*` device nodes after driver loads
- `USBMidisport_reloc.tproj/` — Kernel relocatable driver build
- `Default.table` — NeXTSTEP driver bundle configuration
- Symlinks to `usb.h` and `UsbOHCIInterface.h` from the OHCI driver

### Build (on NeXTSTEP)
```bash
cd USBMidisport
make install
```

### Key Differences from macOS Version
- Uses `OHCI_Interface` protocol (`doRequestOnAddress:`, `doIOonAddress:`) instead of IOKit
- Firmware download integrated into driver (not a separate daemon)
- Character device interface (`/dev/usbmidi0`) instead of CoreMIDI plugin
- Objective-C instead of C++; no STL containers
- Synchronous blocking I/O (no async callbacks/CFRunLoop)

### Device Matching
MIDISPORT devices are vendor-specific (USB class 0xFF). Driver connects via `connect:toDeviceClass:0xFF subClass:0`, then verifies vendor ID 0x0763 and looks up product ID in a hardcoded device table.

## Languages & Frameworks

macOS: C++11, Objective-C, Python 3. Frameworks: CoreMIDI, CoreAudio, CoreFoundation, IOKit.
NeXTSTEP: Objective-C. Frameworks: DriverKit (IODevice, IODirectDevice), OHCI USB stack.
