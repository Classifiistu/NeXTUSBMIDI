/* 	Copyright (c) 1992 NeXT Computer, Inc.  All rights reserved. 
 *
 * CirrusLogicGD542X.h -- interface for CirrusLogicGD542X driver.
 *
 */


#import <driverkit/IOSVGADisplay.h>
#import "SVGAConstants.h"

@interface CirrusLogicGD542X:IOSVGADisplay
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
