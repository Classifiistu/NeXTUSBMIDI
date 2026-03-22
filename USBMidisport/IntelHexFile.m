/*
 * IntelHexFile.m - Intel HEX file parser for NeXTSTEP
 *
 * Ported from the macOS MIDISPORT driver by Leigh Smith.
 */

#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import "IntelHexFile.h"

/*
 * Parse a two-character hex string at position pos in line.
 * Returns the byte value.
 */
static int parseHexByte(const char *line, int pos)
{
    char buf[3];
    buf[0] = line[pos];
    buf[1] = line[pos + 1];
    buf[2] = '\0';
    return (int)strtol(buf, NULL, 16);
}

/*
 * Parse a four-character hex string at position pos in line.
 * Returns the 16-bit value.
 */
static int parseHexWord(const char *line, int pos)
{
    char buf[5];
    buf[0] = line[pos];
    buf[1] = line[pos + 1];
    buf[2] = line[pos + 2];
    buf[3] = line[pos + 3];
    buf[4] = '\0';
    return (int)strtol(buf, NULL, 16);
}

int ReadFirmwareFromHexFile(const char *fileName, INTEL_HEX_RECORD *firmware, int *recordCount)
{
    FILE *fp;
    char line[256];
    int count = 0;

    fp = fopen(fileName, "r");
    if (fp == NULL) {
        fprintf(stderr, "IntelHexFile: Cannot open %s\n", fileName);
        return 0;
    }

    while (fgets(line, sizeof(line), fp) != NULL) {
        INTEL_HEX_RECORD *rec;
        int calculatedChecksum = 0;
        int checksum;
        int cursor, dataIndex, readLocation;

        /* Strip trailing newline */
        int len = strlen(line);
        while (len > 0 && (line[len-1] == '\n' || line[len-1] == '\r'))
            line[--len] = '\0';

        if (len == 0)
            continue;

        /* Skip comment lines */
        cursor = 0;
        while (cursor < len && line[cursor] == ' ')
            cursor++;
        if (line[cursor] == '#')
            continue;

        /* Verify ':' is the first character */
        if (line[0] != ':') {
            fprintf(stderr, "IntelHexFile: Missing ':' as first character, not an Intel hex file?\n");
            fclose(fp);
            return 0;
        }

        if (count >= MAX_HEX_RECORDS) {
            fprintf(stderr, "IntelHexFile: Too many records (max %d)\n", MAX_HEX_RECORDS);
            fclose(fp);
            return 0;
        }

        rec = &firmware[count];

        /* Parse Length (2 hex chars at position 1) */
        rec->Length = parseHexByte(line, 1);
        calculatedChecksum += rec->Length;

        /* Parse Address (4 hex chars at position 3) */
        rec->Address = parseHexWord(line, 3);
        calculatedChecksum += ((rec->Address >> 8) & 0xff) + (rec->Address & 0xff);

        /* Parse Type (2 hex chars at position 7) */
        rec->Type = parseHexByte(line, 7);
        calculatedChecksum += rec->Type;

        if (rec->Length > MAX_INTEL_HEX_RECORD_LENGTH) {
            fprintf(stderr, "IntelHexFile: Record too long (%d > %d)\n",
                    rec->Length, MAX_INTEL_HEX_RECORD_LENGTH);
            fclose(fp);
            return 0;
        }

        /* Parse data bytes */
        readLocation = 9;
        for (dataIndex = 0; dataIndex < rec->Length; dataIndex++) {
            rec->Data[dataIndex] = parseHexByte(line, readLocation + dataIndex * 2);
            calculatedChecksum += rec->Data[dataIndex];
        }

        /* Verify checksum */
        checksum = parseHexByte(line, 9 + dataIndex * 2);
        calculatedChecksum = (-calculatedChecksum) & 0xff;
        if (checksum != calculatedChecksum) {
            fprintf(stderr, "IntelHexFile: Checksum 0x%02x did not match calculated 0x%02x\n",
                    checksum, calculatedChecksum);
            fclose(fp);
            return 0;
        }

        count++;
    }

    fclose(fp);
    *recordCount = count;
    return 1;
}
