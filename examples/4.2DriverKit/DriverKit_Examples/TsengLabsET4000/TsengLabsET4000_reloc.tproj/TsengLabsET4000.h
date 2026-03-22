/* 	Copyright (c) 1992 NeXT Computer, Inc.  All rights reserved. 
 *
 * TsengLabsET4000.h -- interface for TsengLabsET4000 driver.
 *
 */


#import <driverkit/IOSVGADisplay.h>
#import "SVGAConstants.h"

@interface TsengLabsET4000:IOSVGADisplay
{
    int readPlaneMask;
    int writePlaneMask;
    int readSegment;
    int writeSegment;
    int selectedMode;

    /* The physical address of framebuffer. */
    unsigned long videoRamAddress;
}

@end
