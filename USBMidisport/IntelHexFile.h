/*
 * IntelHexFile.h - Intel HEX file parser for NeXTSTEP
 *
 * Ported from the macOS MIDISPORT driver by Leigh Smith.
 */

#ifndef IntelHexFile_h
#define IntelHexFile_h

#define MAX_INTEL_HEX_RECORD_LENGTH 16

typedef struct _INTEL_HEX_RECORD
{
    unsigned char  Length;
    unsigned short Address;
    unsigned char  Type;
    unsigned char  Data[MAX_INTEL_HEX_RECORD_LENGTH];
} INTEL_HEX_RECORD;

/*
 * Maximum number of records we support in a firmware image.
 * Typical MIDISPORT firmware is well under 1000 records.
 */
#define MAX_HEX_RECORDS 2048

/*
 * Read Intel HEX format firmware from a file.
 *
 * fileName:    Path to the .hex file
 * firmware:    Array of INTEL_HEX_RECORD to fill (caller allocates, size MAX_HEX_RECORDS)
 * recordCount: Output - number of records read
 *
 * Returns: 1 on success, 0 on error
 */
int ReadFirmwareFromHexFile(const char *fileName, INTEL_HEX_RECORD *firmware, int *recordCount);

#endif /* IntelHexFile_h */
