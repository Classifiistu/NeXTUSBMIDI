/*
 * USBMidisport.m - NeXTSTEP/OpenStep USB MIDI driver for M-Audio MIDISPORT interfaces
 *
 * Based on the USBPrinter driver structure by Howard R. Cole
 * and the macOS MIDISPORT driver by Leigh Smith.
 *
 * This driver follows the exact structure of the USBPrinter driver,
 * adapted for MIDI I/O with MIDISPORT-specific USB packet format.
 *
 * The MIDISPORT devices use a proprietary 4-byte packet format:
 *   Bytes 0-2: MIDI data
 *   Byte 3 (cmd): upper nibble = port number, lower 2 bits = valid byte count
 *
 * Input uses an interrupt endpoint; output uses bulk endpoints.
 * Odd-numbered ports route to bulk endpoint 1, even to bulk endpoint 2.
 *
 * Firmware must be downloaded to the EZ-USB microcontroller before
 * the device can operate as a MIDI interface.
 *
 * Copyright (c) 2000 tomandandy music inc. All Rights Reserved.
 * Permission is granted to use and modify this code for commercial and
 * non-commercial purposes so long as the author attribution and this
 * copyright message remains intact and accompanies all derived code.
 */

#define KERNEL 1
#import "USBMidisport.h"

static int  usbmidi_open(dev_t dev, int flag, int mode);
static int  usbmidi_close(dev_t dev, int flag, int mode);
static int  usbmidi_read(dev_t dev, struct uio *uio, int flag);
static int  usbmidi_write(dev_t dev, struct uio *uio, int flag);
static int  usbmidi_ioctl(dev_t dev, int cmd, caddr_t data, int flag);

#define MAX_INSTANCE 64
#define DEVICENAME "usbmidi"
#define DEVICEKIND "USB"

static char DeviceName[] = DEVICENAME;
static char DeviceKind[] = DEVICEKIND;
static int  instances = 0;
static id   directDriver[MAX_INSTANCE];
static id   indirectDriver[MAX_INSTANCE];
static BOOL inUse[MAX_INSTANCE];
static int  DevMajor;
static int  timeOut;

static Protocol *requiredProts[] = {
    @protocol(OHCI_Interface),
    NULL
};

/*
 * Known MIDISPORT devices: maps cold-boot product ID to device info.
 * The OHCI driver matches by vendor class, but MIDISPORT devices are
 * vendor-specific (class 0xFF), so we match by vendor/product ID after
 * connection.
 */
static MidisportDeviceInfo knownDevices[] = {
    /* numberOfInputPorts, numberOfOutputPorts, coldBootProductID, warmBootProductID, readBufSize, writeBufSize */
    { 1, 1, MIDISPORT_1x1_COLD, MIDISPORT_1x1_WARM, 64, 64 },
    { 2, 2, MIDISPORT_2x2_COLD, MIDISPORT_2x2_WARM, 64, 64 },
    { 4, 4, MIDISPORT_4x4_COLD, MIDISPORT_4x4_WARM, 64, 64 },
    { 8, 8, MIDISPORT_8x8_COLD, MIDISPORT_8x8_WARM, 64, 64 },
    { 2, 4, MIDISPORT_2x4_COLD, MIDISPORT_2x4_WARM, 64, 64 },
    { 0, 0, 0, 0, 0, 0 }  /* sentinel */
};

/* Find device info by warm-boot product ID */
static MidisportDeviceInfo *findDeviceByWarmID(unsigned short warmProductID)
{
    int i;
    for (i = 0; knownDevices[i].coldBootProductID != 0; i++) {
        if (knownDevices[i].warmBootProductID == warmProductID)
            return &knownDevices[i];
    }
    return NULL;
}

/* Find device info by cold-boot product ID */
static MidisportDeviceInfo *findDeviceByColdID(unsigned short coldProductID)
{
    int i;
    for (i = 0; knownDevices[i].coldBootProductID != 0; i++) {
        if (knownDevices[i].coldBootProductID == coldProductID)
            return &knownDevices[i];
    }
    return NULL;
}


/*
 * Return the number of data bytes expected after a MIDI status byte.
 * Used for message assembly on input and output framing.
 */
static int midiDataBytesForStatus(unsigned char status)
{
    if (status < 0x80) return 0;
    switch (status & 0xF0) {
        case 0x80: return 2;  /* Note Off */
        case 0x90: return 2;  /* Note On */
        case 0xA0: return 2;  /* Poly Pressure */
        case 0xB0: return 2;  /* Control Change */
        case 0xC0: return 1;  /* Program Change */
        case 0xD0: return 1;  /* Channel Pressure */
        case 0xE0: return 2;  /* Pitch Bend */
        case 0xF0:
            switch (status) {
                case 0xF0: return 0;  /* SysEx Start (variable length) */
                case 0xF1: return 1;  /* MTC Quarter Frame */
                case 0xF2: return 2;  /* Song Position */
                case 0xF3: return 1;  /* Song Select */
                case 0xF6: return 0;  /* Tune Request */
                case 0xF7: return 0;  /* SysEx End */
                case 0xF8: return 0;  /* Clock */
                case 0xFA: return 0;  /* Start */
                case 0xFB: return 0;  /* Continue */
                case 0xFC: return 0;  /* Stop */
                case 0xFE: return 0;  /* Active Sensing */
                case 0xFF: return 0;  /* System Reset */
                default:   return 0;
            }
    }
    return 0;
}


@implementation USBMidisport

+ (IODeviceStyle)deviceStyle
{
    return IO_IndirectDevice;
}


+ (Protocol **)requiredProtocols
{
    return requiredProts;
}


+ (BOOL)probe:deviceDescription
{
    USBMidisport *driver;
    IODevice  *desc;
    id directDevice;

    if (instances >= MAX_INSTANCE) {
        IOLog("%s%d: too many instances\n", DeviceName, instances);
        return NO;
    }

    /* Allocate an instance */
    driver = [self alloc];
    if (driver == nil) {
        IOLog("%s%d: Failed to allocate an instance\n", DeviceName, instances);
        return NO;
    }

    IOLog("MIDISPORT USB MIDI Driver v0.1\n");

    [driver setInstance:instances];

    /* Check the direct device to see if it's the right type */
    directDevice = [deviceDescription directDevice];

    if (![directDevice respondsTo:@selector(isUSBHost)]) {
        IOLog("\n\n%s%d:  Direct device not USB\n", DeviceName, instances);
        return NO;
    }

    indirectDriver[instances] = driver;
    directDriver[instances] = directDevice;

    desc = [driver initFromDeviceDescription:deviceDescription];
    if (desc == nil) {
        IOLog("%s%d: Failed to init Device\n", DeviceName, instances);
        [driver free];
        return NO;
    }

    instances++;
    return YES;
}


- initFromDeviceDescription:deviceDescription
{
    IODevice  *desc;
    char my_name[sizeof(DeviceName)+8];
    char *descripString;
    int i;

    timeOut = 2;
    controlEP = 0;
    bulkInEP = 0;
    bulkOutEP1 = 0;
    bulkOutEP2 = 0;
    interruptInEP = 0;
    firmwareLoaded = NO;
    readBuffer = NULL;
    readBufSize = READ_BUF_SIZE;
    for (i = 0; i < MAX_INSTANCE; i++) inUse[i] = NO;

    /* Initialize MIDI state for all ports */
    for (i = 0; i < MAX_MIDI_PORTS; i++) {
        inSysex[i] = NO;
        runningStatus[i] = 0x90;
        remainingBytesInMsg[i] = 0;
        numCompleted[i] = 0;
        memset(completeMessage[i], 0, MIDIPACKETLEN);
    }

    /*
     * Connect to the USB device.
     * MIDISPORT devices are vendor-specific (class 0xFF), not a standard class.
     * We use class 0xFF, subclass 0 to match vendor-specific devices,
     * then verify the vendor/product ID ourselves.
     */
    usbAddress = [[deviceDescription directDevice] connect:self toDeviceClass:0xFF subClass:0];
    if (usbAddress == 0) {
        IOLog("%s%d - no device on usb bus is available for connection\n", DeviceName, instances);
        return nil;
    }

    /* Initialize some data for the superclass */
    sprintf(my_name, "%s%1d", DeviceName, instance);

    [self setName:my_name];
    [self setDeviceKind:DeviceKind];
    [self setUnit:instance];
    [self setLocation:NULL];

    /* Make Unix Entry points */
    if (instance == 0) {
        DevMajor = IOAddToCdevsw(
            (IOSwitchFunc)usbmidi_open,        /* IOSwitchFunc openFunc         */
            (IOSwitchFunc)usbmidi_close,       /* IOSwitchFunc closeFunc        */
            (IOSwitchFunc)usbmidi_read,        /* IOSwitchFunc readFunc         */
            (IOSwitchFunc)usbmidi_write,       /* IOSwitchFunc writeFunc        */
            (IOSwitchFunc)usbmidi_ioctl,       /* IOSwitchFunc ioctlFunc        */
            nodev,                             /* IOSwitchFunc stopFunc         */
            nulldev,                           /* IOSwitchFunc resetFunc        */
            nulldev,                           /* IOSwitchFunc selectFunc       */
            nodev,                             /* IOSwitchFunc mmapFunc         */
            nodev,                             /* IOSwitchFunc getcFunc         */
            nodev);                            /* IOSwitchFunc putcFunc         */

        if (DevMajor == -1) {
            IOLog("%s%d failed to place into Cdevsw\n", DeviceName, instance);
            return nil;
        }
    }

    desc = [super initFromDeviceDescription:deviceDescription];
    if (desc == nil) {
        IOLog("%s%d superclass init failed\n", DeviceName, instance);
        return nil;
    }

    /* Get text description and inform user we're here */
    descripString = [self getDescription];

    if (descripString)
        IOLog("%s%d: %s at usb address %d\n", DeviceName, instance, descripString, usbAddress);
    else {
        IOLog("%s%d: device not responding.\n", DeviceName, instance);
        return nil;
    }

    /* Identify the MIDISPORT model */
    if (![self matchMidisportDevice]) {
        IOLog("%s%d: Not a recognized MIDISPORT device\n", DeviceName, instance);
        return nil;
    }

    /* Set Device Configuration and discover endpoints */
    if ([self setConfiguration] == nil) {
        IOLog("%s%d:  Can't set configuration\n", DeviceName, instance);
        return nil;
    }

    /* Allocate the read buffer */
    readBufSize = deviceInfo.readBufSize;
    readBuffer = IOMalloc(readBufSize);
    if (readBuffer == NULL) {
        IOLog("%s%d: Can't allocate read buffer\n", DeviceName, instance);
        return nil;
    }

    /* Register and get out */
    [self registerDevice];

    return self;
}


- (void)setInstance:(int)inst
{
    instance = inst;
}

- (int)usbAddress
{
    return usbAddress;
}

- (int)maxPacket
{
    return maxPacket;
}

- (int)bulkOut1
{
    return bulkOutEP1;
}

- (int)bulkOut2
{
    return bulkOutEP2;
}

- (int)bulkIn
{
    return bulkInEP;
}

- (int)interruptIn
{
    return interruptInEP;
}


/*
 * Check the device descriptor to verify this is a MIDISPORT device
 * and fill in the deviceInfo structure.
 */
- (BOOL)matchMidisportDevice
{
    standardRequest_t devRequest;
    unsigned char *reqData;
    int usberr;
    unsigned short vendorID, prodID;
    MidisportDeviceInfo *info;

    devRequest.bmRequestType = UT_READ_DEVICE;
    devRequest.bRequest = UR_GET_DESCRIPTOR;
    devRequest.wValue.field.low = 0;
    devRequest.wValue.field.high = DEVICE_DESC;
    devRequest.wIndex = 0;
    devRequest.wLength = DV_DESC_LENGTH;

    reqData = IOMalloc(DV_DESC_LENGTH);
    if (reqData == NULL) return NO;

    memset(reqData, 0, DV_DESC_LENGTH);

    usberr = [directDriver[instances] doRequestOnAddress:usbAddress
                                                endpoint:0
                                                 request:&devRequest
                                                    data:reqData
                                                 timeOut:timeOut
                                                    from:self];
    if (usberr != 0) {
        IOFree(reqData, DV_DESC_LENGTH);
        return NO;
    }

    vendorID = ((deviceDescriptor_t *)reqData)->vendorID;
    prodID = ((deviceDescriptor_t *)reqData)->productID;
    productID = prodID;

    IOFree(reqData, DV_DESC_LENGTH);

    if (vendorID != MIDIMAN_VENDOR_ID) {
        IOLog("%s%d: Not a MIDIMan device (vendor 0x%04x)\n", DeviceName, instance, vendorID);
        return NO;
    }

    /* Check if this is a warm-boot (firmware loaded) device */
    info = findDeviceByWarmID(prodID);
    if (info != NULL) {
        deviceInfo = *info;
        firmwareLoaded = YES;
        IOLog("%s%d: MIDISPORT device (warm boot) product 0x%04x, %d in / %d out\n",
              DeviceName, instance, prodID,
              deviceInfo.numberOfInputPorts, deviceInfo.numberOfOutputPorts);
        return YES;
    }

    /* Check if this is a cold-boot device (needs firmware) */
    info = findDeviceByColdID(prodID);
    if (info != NULL) {
        deviceInfo = *info;
        firmwareLoaded = NO;
        IOLog("%s%d: MIDISPORT device (cold boot) product 0x%04x - firmware download required\n",
              DeviceName, instance, prodID);

        /* Attempt firmware download */
        if ([self downloadFirmware]) {
            firmwareLoaded = YES;
            IOLog("%s%d: Firmware downloaded successfully\n", DeviceName, instance);
            /*
             * After firmware download, the device re-enumerates with a new
             * product ID. The OHCI host controller will detect it as a new
             * device and probe will be called again. We return NO here so
             * this cold-boot instance is not registered.
             */
            return NO;
        }
        else {
            IOLog("%s%d: Firmware download failed\n", DeviceName, instance);
            return NO;
        }
    }

    IOLog("%s%d: Unknown MIDISPORT product ID 0x%04x\n", DeviceName, instance, prodID);
    return NO;
}


/*
 * Download firmware to a cold-boot MIDISPORT device.
 * The firmware files must be present on disk.
 */
- (BOOL)downloadFirmware
{
    /* TODO: Load Intel HEX firmware files from disk and use EZLoader to download.
     *
     * In the macOS version, the firmware downloader is a separate daemon.
     * For NeXTSTEP, we integrate it into the driver itself.
     *
     * The firmware path would typically be something like:
     *   /usr/local/etc/midisport_firmware/
     *
     * For now, this is a placeholder. The actual firmware download requires:
     * 1. Reading the bootstrap loader .hex file
     * 2. Reading the application firmware .hex file
     * 3. Calling EZLoader_StartDevice()
     *
     * Example:
     *   INTEL_HEX_RECORD loader[MAX_HEX_RECORDS];
     *   INTEL_HEX_RECORD appFirmware[MAX_HEX_RECORDS];
     *   int loaderCount, appCount;
     *
     *   if (!ReadFirmwareFromHexFile("/usr/local/etc/midisport_firmware/loader.hex",
     *                                loader, &loaderCount))
     *       return NO;
     *   if (!ReadFirmwareFromHexFile("/usr/local/etc/midisport_firmware/midisport2x2.hex",
     *                                appFirmware, &appCount))
     *       return NO;
     *
     *   return EZLoader_StartDevice(directDriver[instances], usbAddress,
     *                               loader, loaderCount,
     *                               appFirmware, appCount, timeOut);
     */
    IOLog("%s%d: Firmware download not yet configured - need firmware .hex files\n",
          DeviceName, instance);
    return NO;
}


- (char *)getDescription
{
    standardRequest_t devRequest;
    unsigned char *reqData;
    unsigned char *productDesc;
    int i, usberr;
    int productIndex;

    /* Get a device descriptor */
    devRequest.bmRequestType = UT_READ_DEVICE;
    devRequest.bRequest = UR_GET_DESCRIPTOR;
    devRequest.wValue.field.low = 0;
    devRequest.wValue.field.high = DEVICE_DESC;
    devRequest.wIndex = 0;
    devRequest.wLength = DV_DESC_LENGTH;

    reqData = IOMalloc(DV_DESC_LENGTH);
    if (reqData == NULL) {
        IOLog("%s%d:  Kernel error allocating memory buffer for Device Descriptor\n", DeviceName, instance);
        return NULL;
    }

    for (i = 0; i < DV_DESC_LENGTH; i++) reqData[i] = 0;

    usberr = [directDriver[instances] doRequestOnAddress:usbAddress
                                                endpoint:0
                                                 request:&devRequest
                                                    data:reqData
                                                 timeOut:timeOut
                                                    from:self];

    if (usberr != 0) {
        IOFree(reqData, DV_DESC_LENGTH);
        return NULL;
    }

    productIndex = ((deviceDescriptor_t *)reqData)->productIndex;
    productDesc = NULL;

    if (productIndex > 0)
        productDesc = [self getStringDescriptor:(int)productIndex onEndpoint:0];

    IOFree(reqData, DV_DESC_LENGTH);

    return productDesc;
}


- (char *)getStringDescriptor:(int)sindex onEndpoint:(int)endpoint
{
    standardRequest_t devRequest;
    unsigned int reqLength, strLength;
    unsigned char *reqData;
    unsigned char *result;
    int i, usberr;
    unsigned short langID;

    if (sindex == 0) return NULL;

    /* First, get the language ID */
    reqLength = 4;

    devRequest.bmRequestType = UT_READ_DEVICE;
    devRequest.bRequest = UR_GET_DESCRIPTOR;
    devRequest.wValue.field.low = 0;
    devRequest.wValue.field.high = STRING_DESC;
    devRequest.wIndex = 0;
    devRequest.wLength = reqLength;

    reqData = IOMalloc(reqLength);
    if (reqData == NULL) return NULL;

    for (i = 0; i < reqLength; i++) reqData[i] = 0;

    usberr = [directDriver[instances] doRequestOnAddress:usbAddress
                                                endpoint:0
                                                 request:&devRequest
                                                    data:reqData
                                                 timeOut:timeOut
                                                    from:self];

    if (usberr != 0) {
        IOFree(reqData, reqLength);
        return NULL;
    }

    langID = *((unsigned short *)(reqData + 2));

    /* Now, get the length of the desired string */
    devRequest.bmRequestType = UT_READ_DEVICE;
    devRequest.bRequest = UR_GET_DESCRIPTOR;
    devRequest.wValue.field.low = sindex;
    devRequest.wValue.field.high = STRING_DESC;
    devRequest.wIndex = langID;
    devRequest.wLength = reqLength;

    for (i = 0; i < reqLength; i++) reqData[i] = 0;

    usberr = [directDriver[instances] doRequestOnAddress:usbAddress
                                                endpoint:0
                                                 request:&devRequest
                                                    data:reqData
                                                 timeOut:timeOut
                                                    from:self];

    if (usberr != 0) {
        IOFree(reqData, reqLength);
        return NULL;
    }

    strLength = reqData[0];

    IOFree(reqData, reqLength);

    /* Now, get the string */
    reqData = IOMalloc(strLength);
    if (reqData == NULL) return NULL;

    for (i = 0; i < strLength; i++) reqData[i] = 0;

    devRequest.bmRequestType = UT_READ_DEVICE;
    devRequest.bRequest = UR_GET_DESCRIPTOR;
    devRequest.wValue.field.low = sindex;
    devRequest.wValue.field.high = STRING_DESC;
    devRequest.wIndex = langID;
    devRequest.wLength = strLength;

    usberr = [directDriver[instances] doRequestOnAddress:usbAddress
                                                endpoint:0
                                                 request:&devRequest
                                                    data:reqData
                                                 timeOut:timeOut
                                                    from:self];

    if (usberr != 0) {
        IOFree(reqData, strLength);
        return NULL;
    }

    /* Convert from UTF-16 to ASCII */
    result = (unsigned char *)malloc(2 + strLength / 2);
    if (result == NULL) {
        IOFree(reqData, strLength);
        return NULL;
    }

    for (i = 0; i < (strLength - 2) / 2; i++)
        result[i] = reqData[2 * i + 2];
    result[i] = '\0';

    IOFree(reqData, strLength);

    return result;
}


- setConfiguration
{
    standardRequest_t devRequest;
    unsigned char *reqData;
    int i, usberr;
    int configValue;
    int interfaceOffset, endpointOffset;
    int endpointDir, endpointNum, endpointAttr;

    /* Get a Long Configuration descriptor */
    devRequest.bmRequestType = UT_READ_DEVICE;
    devRequest.bRequest = UR_GET_DESCRIPTOR;
    devRequest.wValue.field.low = 0;
    devRequest.wValue.field.high = CONFIG_DESC;
    devRequest.wIndex = 0;
    devRequest.wLength = LG_CF_DESC_LENGTH;

    reqData = IOMalloc(LG_CF_DESC_LENGTH);
    if (reqData == NULL) {
        IOLog("%s%d:  Kernel error allocating memory buffer for Configuration Descriptor\n", DeviceName, instance);
        return nil;
    }

    for (i = 0; i < LG_CF_DESC_LENGTH; i++) reqData[i] = 0;

    usberr = [directDriver[instances] doRequestOnAddress:usbAddress
                                                endpoint:0
                                                 request:&devRequest
                                                    data:reqData
                                                 timeOut:timeOut
                                                    from:self];

    if (usberr != 0) {
        IOFree(reqData, LG_CF_DESC_LENGTH);
        return nil;
    }

    configValue = ((configDescriptor_t *)reqData)->configValue;

    /* Set device to this configuration */
    devRequest.bmRequestType = UT_WRITE_DEVICE;
    devRequest.bRequest = UR_SET_CONFIG;
    devRequest.wValue.word = configValue;
    devRequest.wIndex = 0;
    devRequest.wLength = 0;

    usberr = [directDriver[instances] doRequestOnAddress:usbAddress
                                                endpoint:0
                                                 request:&devRequest
                                                    data:NULL
                                                 timeOut:timeOut
                                                    from:self];

    if (usberr != 0) {
        IOFree(reqData, LG_CF_DESC_LENGTH);
        return nil;
    }

    /*
     * Parse the configuration descriptor to find endpoints.
     * MIDISPORT devices have:
     *   - 1 interrupt IN endpoint (for MIDI input)
     *   - 1-2 bulk OUT endpoints (for MIDI output)
     *
     * The 8x8 has: interrupt IN (ep1), bulk OUT (ep2), bulk OUT (ep4)
     * Simpler models: interrupt IN (ep1), bulk OUT (ep2)
     */
    interfaceOffset = ((configDescriptor_t *)reqData)->length;
    numBulkEndpoints = ((interfaceDescriptor_t *)(reqData + interfaceOffset))->numEndpoints;

    endpointOffset = interfaceOffset + reqData[interfaceOffset];

    for (i = 0; i < numBulkEndpoints && endpointOffset < LG_CF_DESC_LENGTH; i++) {
        endpointDir = reqData[endpointOffset + 2] & 0x80;
        endpointNum = reqData[endpointOffset + 2] & 0x0F;
        endpointAttr = reqData[endpointOffset + 3] & 0x03;

        if (endpointAttr == 0x03) {
            /* Interrupt endpoint */
            if (endpointDir != 0) {
                interruptInEP = endpointNum;
                IOLog("%s%d: Interrupt IN endpoint %d\n", DeviceName, instance, endpointNum);
            }
        }
        else if (endpointAttr == 0x02) {
            /* Bulk endpoint */
            if (endpointDir == 0) {
                /* Bulk OUT */
                if (bulkOutEP1 == 0)
                    bulkOutEP1 = endpointNum;
                else
                    bulkOutEP2 = endpointNum;
                IOLog("%s%d: Bulk OUT endpoint %d\n", DeviceName, instance, endpointNum);
            }
            else {
                /* Bulk IN */
                bulkInEP = endpointNum;
                IOLog("%s%d: Bulk IN endpoint %d\n", DeviceName, instance, endpointNum);
            }
        }

        maxPacket = reqData[endpointOffset + 4] & 0x07FF;

        /* Advance to next endpoint descriptor */
        endpointOffset += reqData[endpointOffset];
    }

    /* Verify we found the minimum required endpoints */
    if (interruptInEP == 0 && bulkInEP == 0) {
        IOLog("%s%d: Can't find any input endpoint\n", DeviceName, instance);
        IOFree(reqData, LG_CF_DESC_LENGTH);
        return nil;
    }

    if (bulkOutEP1 == 0) {
        IOLog("%s%d: Can't find bulk OUT endpoint\n", DeviceName, instance);
        IOFree(reqData, LG_CF_DESC_LENGTH);
        return nil;
    }

    IOFree(reqData, LG_CF_DESC_LENGTH);
    return self;
}


/*
 * Read MIDI data from the device's input endpoint.
 * Reads raw 4-byte MIDISPORT packets from the interrupt endpoint
 * and returns the number of bytes read.
 */
- (int)readMIDI:(unsigned char *)buffer length:(int)length
{
    int usberr;
    int inputEP = (interruptInEP != 0) ? interruptInEP : bulkInEP;

    usberr = [directDriver[instance] doIOonAddress:usbAddress
                                          endpoint:inputEP
                                         direction:1      /* IN */
                                              data:buffer
                                             ndata:length
                                           timeOut:timeOut
                                              from:self];
    return usberr;
}


/*
 * Write MIDI data to the device's output endpoint.
 * Takes raw MIDI bytes from the caller, frames them into MIDISPORT
 * 4-byte packets, and sends them via the appropriate bulk endpoint.
 *
 * Port routing: odd-numbered ports -> bulkOutEP1, even -> bulkOutEP2
 */
- (int)writeMIDI:(unsigned char *)buffer length:(int)length port:(int)port
{
    unsigned char *outBuf;
    int outLen = 0;
    int usberr;
    int endpointNum;
    int maxOutLen;
    unsigned char cableNibble;
    int srcIndex;

    cableNibble = port << 4;
    endpointNum = (port & 0x01) ? bulkOutEP2 : bulkOutEP1;

    /* If only one output endpoint, always use it */
    if (bulkOutEP2 == 0)
        endpointNum = bulkOutEP1;

    /*
     * Worst case: every byte becomes a 4-byte packet, plus a null terminator.
     * In practice, 3 MIDI bytes become one 4-byte packet.
     */
    maxOutLen = (length + 2) / 3 * MIDIPACKETLEN + MIDIPACKETLEN;
    outBuf = IOMalloc(maxOutLen);
    if (outBuf == NULL) return -1;

    memset(outBuf, 0, maxOutLen);

    srcIndex = 0;
    while (srcIndex < length) {
        unsigned char c = buffer[srcIndex++];

        switch (c >> 4) {
        case 0x0: case 0x1: case 0x2: case 0x3:
        case 0x4: case 0x5: case 0x6: case 0x7:
        {
            /* Data byte - sysex continuation */
            int sysexLen = 1;
            outBuf[outLen++] = c;
            outBuf[outLen++] = (srcIndex < length) ? buffer[srcIndex++] : 0;
            if (srcIndex < length && buffer[srcIndex] < 0x80) {
                outBuf[outLen++] = buffer[srcIndex++];
                sysexLen = 3;
            }
            else {
                outBuf[outLen++] = 0;
                sysexLen = (outBuf[outLen - 2] != 0) ? 2 : 1;
            }
            outBuf[outLen++] = cableNibble | sysexLen;
            break;
        }
        case 0x8:   /* Note Off */
        case 0x9:   /* Note On */
        case 0xA:   /* Poly Pressure */
        case 0xB:   /* Control Change */
        case 0xE:   /* Pitch Bend */
            outBuf[outLen++] = c;
            outBuf[outLen++] = (srcIndex < length) ? buffer[srcIndex++] : 0;
            outBuf[outLen++] = (srcIndex < length) ? buffer[srcIndex++] : 0;
            outBuf[outLen++] = cableNibble | 0x03;
            break;
        case 0xC:   /* Program Change */
        case 0xD:   /* Channel Pressure */
            outBuf[outLen++] = c;
            outBuf[outLen++] = (srcIndex < length) ? buffer[srcIndex++] : 0;
            outBuf[outLen++] = 0;
            outBuf[outLen++] = cableNibble | 0x02;
            break;
        case 0xF:   /* System message */
            switch (c) {
            case 0xF0:  /* SysEx start */
                outBuf[outLen++] = c;
                outBuf[outLen++] = (srcIndex < length) ? buffer[srcIndex++] : 0;
                outBuf[outLen++] = (srcIndex < length) ? buffer[srcIndex++] : 0;
                outBuf[outLen++] = cableNibble | 0x03;
                break;
            case 0xF1:  /* MTC */
            case 0xF3:  /* Song Select */
                outBuf[outLen++] = c;
                outBuf[outLen++] = (srcIndex < length) ? buffer[srcIndex++] : 0;
                outBuf[outLen++] = 0;
                outBuf[outLen++] = cableNibble | 0x02;
                break;
            case 0xF2:  /* Song Position */
                outBuf[outLen++] = c;
                outBuf[outLen++] = (srcIndex < length) ? buffer[srcIndex++] : 0;
                outBuf[outLen++] = (srcIndex < length) ? buffer[srcIndex++] : 0;
                outBuf[outLen++] = cableNibble | 0x03;
                break;
            case 0xF6:  /* Tune Request */
            case 0xF7:  /* SysEx End */
            case 0xF8:  /* Clock */
            case 0xFA:  /* Start */
            case 0xFB:  /* Continue */
            case 0xFC:  /* Stop */
            case 0xFE:  /* Active Sensing */
            case 0xFF:  /* System Reset */
                outBuf[outLen++] = c;
                outBuf[outLen++] = 0;
                outBuf[outLen++] = 0;
                outBuf[outLen++] = cableNibble | 0x01;
                break;
            default:
                /* Unknown - skip until next status byte */
                while (srcIndex < length && buffer[srcIndex] < 0x80)
                    srcIndex++;
                break;
            }
            break;
        }
    }

    /* Append null terminator packet */
    outBuf[outLen++] = 0;
    outBuf[outLen++] = 0;
    outBuf[outLen++] = 0;
    outBuf[outLen++] = 0;

    /* Send to the USB endpoint */
    usberr = [directDriver[instance] doIOonAddress:usbAddress
                                          endpoint:endpointNum
                                         direction:0      /* OUT */
                                              data:outBuf
                                             ndata:outLen
                                           timeOut:timeOut
                                              from:self];

    IOFree(outBuf, maxOutLen);
    return usberr;
}


- (int)midiDataBytesForStatus:(unsigned char)status
{
    return midiDataBytesForStatus(status);
}


/*******************************  UNIX  ENTRY  POINTS   ***********************************/

static int  usbmidi_open(dev_t dev, int flag, int mode)
{
    id  self;
    int usbAddress;

    dev = minor(dev);
    if (dev < 0 || dev >= instances) {
        IOLog("%s%d: usbmidi_open: dev out of range\n", DeviceName, dev);
        return ENXIO;
    }

    self = indirectDriver[dev];
    usbAddress = [self usbAddress];

    if ([directDriver[dev] hardwareIsUp:usbAddress] == NO)
        return ENXIO;

    if (inUse[dev] == YES) return EBUSY;
    else inUse[dev] = YES;

    return 0;
}

/* ------------------------------------------------------------------------- */

static int  usbmidi_close(dev_t dev, int flag, int mode)
{
    dev = minor(dev);
    if (dev < 0 || dev >= instances) {
        IOLog("%s%d: usbmidi_close: dev out of range\n", DeviceName, dev);
        return ENXIO;
    }

    inUse[dev] = NO;

    return 0;
}

/* ------------------------------------------------------------------------- */

/*
 * Read MIDI input from the device.
 *
 * Reads raw 4-byte MIDISPORT packets from the interrupt/bulk input endpoint,
 * then parses them into standard MIDI bytes and copies to user space.
 *
 * The MIDISPORT 4-byte input packet format:
 *   Byte 0: MIDI data byte 0
 *   Byte 1: MIDI data byte 1
 *   Byte 2: MIDI data byte 2
 *   Byte 3 (cmd): 0xxx00yy
 *     xxx  = input port number (0-8)
 *     yy   = number of valid data bytes (0-3)
 *     0    = null packet (end of buffer)
 */
static int  usbmidi_read(dev_t dev, struct uio *uio, int flag)
{
    id self;
    int usbAddress;
    int usberr;
    unsigned char *rawBuf;
    unsigned char *midiBuf;
    int rawBufSize;
    int midiLen = 0;
    unsigned char *src, *srcend;

    dev = minor(dev);
    if (dev < 0 || dev >= instances) {
        IOLog("%s%d: usbmidi_read: dev out of range\n", DeviceName, dev);
        return ENXIO;
    }

    self = indirectDriver[dev];
    usbAddress = [self usbAddress];
    rawBufSize = READ_BUF_SIZE;

    /* Allocate buffers */
    rawBuf = IOMalloc(rawBufSize);
    if (rawBuf == NULL) return EIO;

    midiBuf = IOMalloc(rawBufSize);
    if (midiBuf == NULL) {
        IOFree(rawBuf, rawBufSize);
        return EIO;
    }

    memset(rawBuf, 0, rawBufSize);

    /* Read from the input endpoint */
    usberr = [self readMIDI:rawBuf length:rawBufSize];
    if (usberr != 0) {
        IOFree(rawBuf, rawBufSize);
        IOFree(midiBuf, rawBufSize);
        return EDEVERR;
    }

    /*
     * Parse MIDISPORT packets into raw MIDI bytes.
     * For the character device interface, we strip the port information
     * and return just the MIDI data bytes.
     */
    src = rawBuf;
    srcend = src + rawBufSize;
    midiLen = 0;

    for ( ; src < srcend; src += MIDIPACKETLEN) {
        int bytesInPacket = src[CMDINDEX] & 0x03;
        int i;

        if (bytesInPacket == 0)   /* null packet = end of buffer */
            break;

        for (i = 0; i < bytesInPacket && midiLen < rawBufSize; i++)
            midiBuf[midiLen++] = src[i];
    }

    /* Copy parsed MIDI data to user space */
    if (midiLen > 0) {
        int copyLen = (midiLen < uio->uio_resid) ? midiLen : uio->uio_resid;
        copyout(midiBuf, uio->uio_iov->iov_base, copyLen);
        uio->uio_offset += copyLen;
        uio->uio_resid -= copyLen;
    }

    IOFree(rawBuf, rawBufSize);
    IOFree(midiBuf, rawBufSize);

    return 0;
}

/* ------------------------------------------------------------------------- */

/*
 * Write MIDI data to the device.
 *
 * Takes raw MIDI bytes from user space, frames them into MIDISPORT
 * 4-byte packets, and sends them to the appropriate bulk endpoint.
 *
 * The minor device number determines the MIDI port.
 * For multi-port devices, use /dev/usbmidi0 for port 0,
 * /dev/usbmidi1 for port 1, etc.
 */

#define OUTBUFSIZE 1024

static int  usbmidi_write(dev_t dev, struct uio *uio, int flag)
{
    long    ndata;
    int     usberr;
    id      self;
    int     localOffset;
    int     port;
    char    *userbase, *dest;

    dev = minor(dev);

    if (dev < 0 || dev >= instances) {
        IOLog("%s%d: usbmidi_write: dev out of range\n", DeviceName, dev);
        return ENXIO;
    }

    self = indirectDriver[dev];
    port = 0;  /* Default to port 0; multi-port support via ioctl */

    if (uio->uio_iovcnt != 1) {       /* single requests only */
        IOLog("%s%d: usbmidi_write: failure.  multiple blocks\n", DeviceName, dev);
        return EINVAL;
    }

    if (uio->uio_iov->iov_len == 0) {
        return 0;           /* nothing to do */
    }

    userbase = uio->uio_iov->iov_base;
    ndata = uio->uio_iov->iov_len;

    /* Make a kernel data buffer */
    dest = IOMalloc(OUTBUFSIZE);
    if (dest == NULL) {
        IOLog("%s%d: usbmidi_write: failure.  Kernel Error allocating data buffer\n", DeviceName, dev);
        return EIO;
    }

    /* Process MIDI data in chunks */
    localOffset = 0;

    while (uio->uio_resid >= OUTBUFSIZE) {
        copyin(userbase + localOffset, dest, OUTBUFSIZE);
        usberr = [self writeMIDI:(unsigned char *)dest length:OUTBUFSIZE port:port];

        if (usberr != 0) {
            IOLog("%s%d: usbmidi_write: failure with error %d\n", DeviceName, dev, usberr);
            IOFree(dest, OUTBUFSIZE);
            return EDEVERR;
        }

        localOffset += OUTBUFSIZE;
        uio->uio_offset += OUTBUFSIZE;
        uio->uio_resid -= OUTBUFSIZE;
    }

    /* Handle remaining data */
    if (uio->uio_resid > 0) {
        copyin(userbase + localOffset, dest, uio->uio_resid);
        usberr = [self writeMIDI:(unsigned char *)dest length:uio->uio_resid port:port];

        if (usberr != 0) {
            IOLog("%s%d: usbmidi_write: doIO failure with error %d\n", DeviceName, dev, usberr);
            IOFree(dest, OUTBUFSIZE);
            return EDEVERR;
        }

        uio->uio_offset += uio->uio_resid;
        uio->uio_resid = 0;
    }

    IOFree(dest, OUTBUFSIZE);

    return 0;
}


/* ------------------------------------------------------------------------- */

static int usb2ioctl_error(int usberr)
{
    switch (usberr) {
        case 0:  return 0;
        case 1:
        case 2:
        case 3:
        case 6:
        case 7:
        case 8:
        case 9:
        case 10:
        case 11:
        case 12:
        case 13: return EDEVERR;

        case 4:               /* Endpoint stall        */
        case 5:  return EBUSY; /* Device not responding */
    }

    return EDEVERR;
}

static int  usbmidi_ioctl(dev_t dev, int cmd, caddr_t reqData, int flag)
{
    standardRequest_t devReq;
    int usberr;
    id self;
    int usbAddress;

    dev = minor(dev);
    self = indirectDriver[dev];
    usbAddress = [self usbAddress];

    if (dev < 0 || dev >= instances) {
        IOLog("%s%d: usbmidi_ioctl: dev out of range\n", DeviceName, dev);
        return ENXIO;
    }

    switch (cmd) {

        /* Get Device Descriptor */
        case USBMIDI_GET_DEVDESC:

            devReq.bmRequestType = UT_READ_DEVICE;
            devReq.bRequest = UR_GET_DESCRIPTOR;
            devReq.wValue.field.low = 0;
            devReq.wValue.field.high = DEVICE_DESC;
            devReq.wIndex = 0;
            devReq.wLength = DV_DESC_LENGTH;

            usberr = [directDriver[dev] doRequestOnAddress:usbAddress
                                                  endpoint:0
                                                   request:&devReq
                                                      data:reqData
                                                   timeOut:timeOut
                                                      from:self];

            if (usberr != 0) {
                IOLog("%s%d: usbmidi_ioctl: failure with error %d\n", DeviceName, dev, usberr);
                return usb2ioctl_error(usberr);
            }
            break;

        /* Get Short Configuration Descriptor */
        case USBMIDI_GET_CONFDESC:

            devReq.bmRequestType = UT_READ_DEVICE;
            devReq.bRequest = UR_GET_DESCRIPTOR;
            devReq.wValue.field.low = 0;
            devReq.wValue.field.high = CONFIG_DESC;
            devReq.wIndex = 0;
            devReq.wLength = CF_DESC_LENGTH;

            usberr = [directDriver[dev] doRequestOnAddress:usbAddress
                                                  endpoint:0
                                                   request:&devReq
                                                      data:reqData
                                                   timeOut:timeOut
                                                      from:self];

            if (usberr != 0) {
                IOLog("%s%d: usbmidi_ioctl: failure with error %d\n", DeviceName, dev, usberr);
                return usb2ioctl_error(usberr);
            }
            break;

        /* Get number of MIDI ports */
        case USBMIDI_GET_PORTCOUNT:
            /* Return max of input/output ports */
            {
                int maxPorts = 0;
                /* TODO: access deviceInfo from the instance */
                *((int *)reqData) = maxPorts;
            }
            break;

        /* Set I/O timeout */
        case USBMIDI_SET_TIMEOUT:
            timeOut = *((unsigned int *)reqData);
            break;

        /* Get firmware status */
        case USBMIDI_GET_FWSTATUS:
            /* TODO: access firmwareLoaded from the instance */
            *((int *)reqData) = 1;  /* assume warm if we're here */
            break;

        default:
            IOLog("%s%d: usbmidi_ioctl: Invalid IOCTL cmd: %08x\n", DeviceName, dev, (unsigned int)cmd);
            return EINVAL;
    }

    return 0;
}


/*
 * This method is an interface to the Post-Loader. The Post-Loader can ask
 * for integer-arrays by name. The only name supported is 'GeneralInfo':
 * it returns the major-devicenumber, our instance-number and the number of
 * instances.
 */
- (IOReturn) getIntValues:(unsigned int *)values
             forParameter:(IOParameterName) parameter
                    count:(unsigned int *)count
{
    int     i, maxCount = *count;

    if (maxCount == 0)
        maxCount = IO_MAX_PARAMETER_ARRAY_LENGTH;

    if (strcmp(parameter, "GeneralInfo") == 0) {
        i = 0;
        if (i < maxCount) values[i++] = DevMajor;
        if (i < maxCount) values[i++] = instance;
        if (i < maxCount) values[i++] = instances;
        *count = i;
        return IO_R_SUCCESS;
    }

    return [super getIntValues:values
                  forParameter:parameter
                         count:&maxCount];
}


@end
