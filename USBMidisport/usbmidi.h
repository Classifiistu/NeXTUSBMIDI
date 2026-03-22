/*
 * Long configuration descriptor for USB MIDI devices.
 * MIDISPORT devices typically have 1 interface with up to 3 endpoints
 * (1 interrupt IN + 1-2 bulk OUT).
 */
#define LG_CF_DESC_LENGTH (CF_DESC_LENGTH + IF_DESC_LENGTH + 3*EP_DESC_LENGTH)
typedef struct {
        unsigned char configDesc[LG_CF_DESC_LENGTH];
    } longConfigDescriptor_t;
