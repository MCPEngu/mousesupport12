#ifndef MS12_PROTOCOL_H
#define MS12_PROTOCOL_H

#include <stdint.h>

#define MS12_UDP_PORT        41212
#define MS12_INPUT_SOCK_PATH "/var/tmp/ms12_input.sock"
#define MS12_MAGIC           0x4D533132U /* 'MS12' */

typedef NS_OPTIONS(uint32_t, MS12PacketFlags) {
    MS12PacketFlagRelative      = (1U << 0),
    MS12PacketFlagAbsolute      = (1U << 1),
    MS12PacketFlagDeviceAdded   = (1U << 2),
    MS12PacketFlagDeviceRemoved = (1U << 3),
    MS12PacketFlagPing          = (1U << 4),
    MS12PacketFlagScreenshot    = (1U << 5),
};

#pragma pack(push, 1)
typedef struct {
    uint32_t magic;       /* MS12_MAGIC */
    uint32_t flags;       /* MS12PacketFlags */
    float    dx;          /* relative X delta (or normalized 0..1 if Absolute) */
    float    dy;          /* relative Y delta (or normalized 0..1 if Absolute) */
    float    wheelY;      /* vertical wheel ticks (+up, -down) */
    float    wheelX;      /* horizontal pan ticks (+right, -left) */
    uint32_t buttons;     /* bit0=Left, bit1=Right, bit2=Middle, bit3=Btn4, bit4=Btn5 */
} MS12Packet;
#pragma pack(pop)

#endif /* MS12_PROTOCOL_H */
