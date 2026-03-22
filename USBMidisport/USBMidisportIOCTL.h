#import <sys/ioctl.h>
#import "usb.h"

/* IOCTL commands for USBMidisport driver */

#define USBMIDI_GET_DEVDESC     _IOR('m', 0, deviceDescriptor_t)      /* Get Device Descriptor              */
#define USBMIDI_GET_CONFDESC    _IOR('m', 1, configDescriptor_t)      /* Get Short Configuration Descriptor */
#define USBMIDI_GET_PORTCOUNT   _IOR('m', 2, int)                     /* Get number of MIDI ports           */
#define USBMIDI_SET_TIMEOUT     _IOW('m', 3, int)                     /* Set I/O timeout in seconds         */
#define USBMIDI_GET_FWSTATUS    _IOR('m', 4, int)                     /* Get firmware status (0=cold,1=warm)*/
