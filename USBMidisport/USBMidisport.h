/*
 * USBMidisport.h - NeXTSTEP/OpenStep USB MIDI driver for M-Audio MIDISPORT interfaces
 *
 * Based on the USBPrinter driver structure by Howard R. Cole
 * and the macOS MIDISPORT driver by Leigh Smith.
 *
 * Copyright (c) 2000 tomandandy music inc. All Rights Reserved.
 * Permission is granted to use and modify this code for commercial and
 * non-commercial purposes so long as the author attribution and this
 * copyright message remains intact and accompanies all derived code.
 */

#import <stdio.h>
#import <sys/errno.h>
#import <sys/uio.h>
#import <kernserv/prototypes.h>
#import <driverkit/generalFuncs.h>
#import <driverkit/IODevice.h>
#import <driverkit/IODirectDevice.h>
#import <sys/ioctl.h>

#import "UsbOHCIInterface.h"
#import "USBMidisportIOCTL.h"
#import "usbmidi.h"
#import "EZLoader.h"

/* M-Audio/MIDIMan vendor ID */
#define MIDIMAN_VENDOR_ID       0x0763

/* MIDISPORT product IDs - cold boot (pre-firmware) */
#define MIDISPORT_1x1_COLD      0x1010
#define MIDISPORT_2x2_COLD      0x1001
#define MIDISPORT_4x4_COLD      0x1020
#define MIDISPORT_8x8_COLD      0x1030
#define MIDISPORT_2x4_COLD      0x1040

/* MIDISPORT product IDs - warm boot (firmware loaded) */
#define MIDISPORT_1x1_WARM      0x1011
#define MIDISPORT_2x2_WARM      0x1002
#define MIDISPORT_4x4_WARM      0x1021
#define MIDISPORT_8x8_WARM      0x1031
#define MIDISPORT_2x4_WARM      0x1041

/* MIDISPORT 4-byte packet format */
#define MIDIPACKETLEN           4
#define CMDINDEX                (MIDIPACKETLEN - 1)

/* Maximum number of MIDI ports per device */
#define MAX_MIDI_PORTS          9

/* Read/write buffer sizes */
#define READ_BUF_SIZE           64
#define WRITE_BUF_SIZE          64

/* MIDI port information */
typedef struct {
    int numberOfInputPorts;
    int numberOfOutputPorts;
    unsigned short coldBootProductID;
    unsigned short warmBootProductID;
    int readBufSize;
    int writeBufSize;
} MidisportDeviceInfo;

@interface USBMidisport : IODevice
{
    int instance;
    int usbAddress;
    int controlEP;
    int numBulkEndpoints;
    int bulkInEP;
    int bulkOutEP1;        /* Odd-numbered ports (1,3,5,7) */
    int bulkOutEP2;        /* Even-numbered ports (2,4,6,8) */
    int interruptInEP;     /* Interrupt endpoint for MIDI input */
    int maxPacket;
    unsigned short productID;
    MidisportDeviceInfo deviceInfo;
    BOOL firmwareLoaded;

    /* MIDI receive state - per port */
    BOOL inSysex[MAX_MIDI_PORTS];
    unsigned char runningStatus[MAX_MIDI_PORTS];
    int remainingBytesInMsg[MAX_MIDI_PORTS];
    unsigned char completeMessage[MAX_MIDI_PORTS][MIDIPACKETLEN];
    int numCompleted[MAX_MIDI_PORTS];

    /* Read buffer */
    unsigned char *readBuffer;
    int readBufSize;
}

+ (IODeviceStyle)deviceStyle;
+ (Protocol **)requiredProtocols;
+ (BOOL)probe:deviceDescription;

- initFromDeviceDescription:deviceDescription;
- (void)setInstance:(int)inst;
- (int)usbAddress;
- (int)maxPacket;
- (int)bulkOut1;
- (int)bulkOut2;
- (int)bulkIn;
- (int)interruptIn;

- (char *)getDescription;
- (char *)getStringDescriptor:(int)sindex onEndpoint:(int)endpoint;
- setConfiguration;

/* Firmware download */
- (BOOL)downloadFirmware;
- (BOOL)matchMidisportDevice;

/* MIDI I/O helpers */
- (int)readMIDI:(unsigned char *)buffer length:(int)length;
- (int)writeMIDI:(unsigned char *)buffer length:(int)length port:(int)port;
- (int)midiDataBytesForStatus:(unsigned char)status;

@end
