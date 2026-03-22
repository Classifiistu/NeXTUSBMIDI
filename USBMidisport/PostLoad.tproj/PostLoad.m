#import <driverkit/IODeviceMaster.h>
#import <driverkit/IODevice.h>
#import <driverkit/IOConfigTable.h>
#import <errno.h>
#import <libc.h>
#import <stdio.h>
#ifdef Use_syslog
# import <syslog.h>
#else
# undef LOG_CRIT
# define LOG_CRIT	stderr
# undef LOG_WARNING
# define LOG_WARNING	stderr
# undef LOG_DEBUG
# define LOG_DEBUG	stderr
# undef syslog
# define syslog		fprintf
#endif

#define DEVICENAME "usbmidi"

int main(int argc, char **argv)
{
    id 			deviceMaster = [IODeviceMaster new];
    IOObjectNumber 	objectNum;
    IOString 		kind;
    IOReturn 		rtn;
    unsigned 		array[5], count = 5, majorNum;
    int				i, instances, dev;
    char			nodename[512];


    rtn = [deviceMaster lookUpByDeviceName : DEVICENAME "0"
	   objectNumber : &objectNum
	   deviceKind : &kind];

    if (rtn) {
	syslog(LOG_CRIT,"Error contacting %s (%s)\n",
	       DEVICENAME "0", [IODevice stringFromReturn : rtn]);
	exit(1);
    }

    rtn = [deviceMaster getIntValues : array
	   forParameter : "GeneralInfo"
	   objectNumber : objectNum
	   count : &count];

    if(rtn || count < 3) {
	syslog(LOG_WARNING,"Error performing Parameter request (%s)\n",
	       [IODevice stringFromReturn : rtn]);
	exit(1);
    }

    majorNum = array[0];
    instances = array[2];

    for(i=0;i<instances;i++){
	sprintf(nodename, "/dev/usbmidi%d", i);
	unlink(nodename);
	dev = makedev(majorNum, i);
	if(mknod(nodename, (0666 | S_IFCHR), dev))
	    syslog(LOG_WARNING,"Can\'t create %s\r\n", nodename);
	/* Lets just rub it in ... */
	if(chmod(nodename,0666))
	    syslog(LOG_WARNING,"Can\'t ensure %s is +rw\r\n", nodename);
    }

    return 0;
}
