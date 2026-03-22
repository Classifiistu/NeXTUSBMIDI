/*
 * EZLoader.h - EZ-USB firmware downloader for NeXTSTEP
 *
 * Ported from the macOS MIDISPORT firmware downloader.
 * Uses the OHCI_Interface protocol for USB control transfers.
 *
 * The MIDISPORT devices contain a Cypress EZ-USB (AN2131Q) microcontroller.
 * Before the device can operate as a MIDI interface, firmware must be
 * downloaded via USB vendor-specific control transfers.
 */

#ifndef EZLoader_h
#define EZLoader_h

#import "IntelHexFile.h"

/*
 * Vendor specific request code for Anchor Upload/Download.
 * ANCHOR_LOAD_INTERNAL is implemented in the EZ-USB core.
 */
#define ANCHOR_LOAD_INTERNAL  0xA0

/*
 * ANCHOR_LOAD_EXTERNAL requires firmware that implements this command.
 */
#define ANCHOR_LOAD_EXTERNAL  0xA3

/*
 * Highest internal RAM address for the AN2131Q.
 */
#define MAX_INTERNAL_ADDRESS  0x1B3F

#define INTERNAL_RAM_ADDRESS(address) ((address <= MAX_INTERNAL_ADDRESS) ? 1 : 0)

/*
 * EZ-USB CPU Control and Status Register. Bit 0 controls 8051 reset.
 */
#define CPUCS_REG    0x7F92

/*
 * Reset the 8051 processor.
 *   directDevice: the OHCI host controller (must conform to OHCI_Interface)
 *   usbAddress:   USB address of the EZ-USB device
 *   resetBit:     1 = hold in reset, 0 = release from reset
 *   timeOut:      timeout in seconds
 *
 * Returns: 0 on success, non-zero on error
 */
int EZLoader_Reset8051(id directDevice, int usbAddress, unsigned char resetBit, int timeOut);

/*
 * Download firmware records to device RAM.
 *   directDevice: the OHCI host controller
 *   usbAddress:   USB address of the EZ-USB device
 *   firmware:     array of Intel HEX records
 *   recordCount:  number of records in the array
 *   internalRAM:  YES = download to internal RAM, NO = download to external RAM
 *   timeOut:      timeout in seconds
 *
 * Returns: 0 on success, non-zero on error
 */
int EZLoader_DownloadFirmwareToRAM(id directDevice, int usbAddress,
                                   INTEL_HEX_RECORD *firmware, int recordCount,
                                   BOOL internalRAM, int timeOut);

/*
 * Download firmware to the EZ-USB device (both external and internal RAM passes).
 *   directDevice: the OHCI host controller
 *   usbAddress:   USB address of the EZ-USB device
 *   firmware:     array of Intel HEX records
 *   recordCount:  number of records in the array
 *   timeOut:      timeout in seconds
 *
 * Returns: YES on success, NO on error
 */
BOOL EZLoader_DownloadFirmware(id directDevice, int usbAddress,
                               INTEL_HEX_RECORD *firmware, int recordCount, int timeOut);

/*
 * Full device start sequence:
 *   1. Download bootstrap loader
 *   2. Release CPU to run loader
 *   3. Download application firmware
 *   4. Reset and release CPU
 *
 *   directDevice: the OHCI host controller
 *   usbAddress:   USB address of the EZ-USB device
 *   loader:       bootstrap loader firmware records
 *   loaderCount:  number of loader records
 *   appFirmware:  application firmware records
 *   appCount:     number of application firmware records
 *   timeOut:      timeout in seconds
 *
 * Returns: YES on success, NO on error
 */
BOOL EZLoader_StartDevice(id directDevice, int usbAddress,
                          INTEL_HEX_RECORD *loader, int loaderCount,
                          INTEL_HEX_RECORD *appFirmware, int appCount,
                          int timeOut);

#endif /* EZLoader_h */
