/*
 * EZLoader.m - EZ-USB firmware downloader for NeXTSTEP
 *
 * Ported from the macOS MIDISPORT firmware downloader.
 * Uses the OHCI_Interface protocol for USB vendor-specific control transfers.
 */

#define KERNEL 1
#import <driverkit/generalFuncs.h>
#import <driverkit/IODevice.h>
#import "UsbOHCIInterface.h"
#import "EZLoader.h"

int EZLoader_Reset8051(id directDevice, int usbAddress, unsigned char resetBit, int timeOut)
{
    standardRequest_t devRequest;
    unsigned char *data;
    int usberr;

    data = IOMalloc(1);
    if (data == NULL)
        return -1;

    data[0] = resetBit;

    devRequest.bmRequestType = UT_WRITE_VENDOR_DEVICE;
    devRequest.bRequest = ANCHOR_LOAD_INTERNAL;
    devRequest.wValue.word = CPUCS_REG;
    devRequest.wIndex = 0;
    devRequest.wLength = 1;

    usberr = [directDevice doRequestOnAddress:usbAddress
                                     endpoint:0
                                      request:&devRequest
                                         data:data
                                      timeOut:timeOut
                                         from:nil];

    IOFree(data, 1);
    return usberr;
}

int EZLoader_DownloadFirmwareToRAM(id directDevice, int usbAddress,
                                   INTEL_HEX_RECORD *firmware, int recordCount,
                                   BOOL internalRAM, int timeOut)
{
    int i;
    int usberr = 0;

    for (i = 0; i < recordCount && firmware[i].Type == 0; i++) {
        BOOL isInternal = INTERNAL_RAM_ADDRESS(firmware[i].Address);

        if ((internalRAM && isInternal) || (!internalRAM && !isInternal)) {
            standardRequest_t loadRequest;
            unsigned char *data;

            data = IOMalloc(firmware[i].Length);
            if (data == NULL)
                return -1;

            /* Copy firmware data to wired kernel buffer */
            memcpy(data, firmware[i].Data, firmware[i].Length);

            loadRequest.bmRequestType = UT_WRITE_VENDOR_DEVICE;
            loadRequest.bRequest = internalRAM ? ANCHOR_LOAD_INTERNAL : ANCHOR_LOAD_EXTERNAL;
            loadRequest.wValue.word = firmware[i].Address;
            loadRequest.wIndex = 0;
            loadRequest.wLength = firmware[i].Length;

            usberr = [directDevice doRequestOnAddress:usbAddress
                                             endpoint:0
                                              request:&loadRequest
                                                 data:data
                                              timeOut:timeOut
                                                 from:nil];

            IOFree(data, firmware[i].Length);

            if (usberr != 0) {
                IOLog("EZLoader: Download failed at record %d, address 0x%04x, error %d\n",
                      i, firmware[i].Address, usberr);
                return usberr;
            }
        }
    }
    return 0;
}

BOOL EZLoader_DownloadFirmware(id directDevice, int usbAddress,
                               INTEL_HEX_RECORD *firmware, int recordCount, int timeOut)
{
    int status;

    /*
     * The download must be performed in two passes.  First pass loads all
     * external RAM addresses, second pass loads internal RAM addresses.
     * This is because downloading to internal addresses will probably wipe
     * out firmware that knows how to receive external RAM downloads.
     */

    /* First download all records that go in external RAM */
    status = EZLoader_DownloadFirmwareToRAM(directDevice, usbAddress,
                                            firmware, recordCount, NO, timeOut);
    if (status != 0)
        return NO;

    /* Now download all records in internal RAM. Stop the 8051 first. */
    EZLoader_Reset8051(directDevice, usbAddress, 1, timeOut);
    status = EZLoader_DownloadFirmwareToRAM(directDevice, usbAddress,
                                            firmware, recordCount, YES, timeOut);
    return (status == 0) ? YES : NO;
}

BOOL EZLoader_StartDevice(id directDevice, int usbAddress,
                          INTEL_HEX_RECORD *loader, int loaderCount,
                          INTEL_HEX_RECORD *appFirmware, int appCount,
                          int timeOut)
{
    /* Step 1: Download bootstrap loader */
    IOLog("EZLoader: Downloading bootstrap loader\n");

    if (EZLoader_Reset8051(directDevice, usbAddress, 1, timeOut) != 0)
        return NO;

    if (!EZLoader_DownloadFirmware(directDevice, usbAddress, loader, loaderCount, timeOut)) {
        IOLog("EZLoader: Failed to download bootstrap loader\n");
        return NO;
    }

    if (EZLoader_Reset8051(directDevice, usbAddress, 0, timeOut) != 0)
        return NO;

    /* Step 2: Download application firmware */
    IOLog("EZLoader: Downloading application firmware\n");

    if (!EZLoader_DownloadFirmware(directDevice, usbAddress, appFirmware, appCount, timeOut)) {
        IOLog("EZLoader: Failed to download application firmware\n");
        return NO;
    }

    /* Step 3: Reset and release */
    if (EZLoader_Reset8051(directDevice, usbAddress, 1, timeOut) != 0)
        return NO;

    if (EZLoader_Reset8051(directDevice, usbAddress, 0, timeOut) != 0)
        return NO;

    IOLog("EZLoader: Device started successfully\n");
    return YES;
}
