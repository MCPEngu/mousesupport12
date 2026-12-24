#ifndef MS12_BT_RESOLVER_H
#define MS12_BT_RESOLVER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#ifdef __APPLE__
#include <mach-o/loader.h>
#else
#ifndef MH_MAGIC_64
#define MH_MAGIC_64 0xfeedfacfU
#endif
#ifndef LC_SEGMENT_64
#define LC_SEGMENT_64 0x19U
#endif
#ifndef LC_UUID
#define LC_UUID 0x1bU
#endif
#ifndef LC_FUNCTION_STARTS
#define LC_FUNCTION_STARTS 0x26U
#endif
struct mach_header_64 {
    uint32_t magic;
    uint32_t cputype;
    uint32_t cpusubtype;
    uint32_t filetype;
    uint32_t ncmds;
    uint32_t sizeofcmds;
    uint32_t flags;
    uint32_t reserved;
};
struct load_command {
    uint32_t cmd;
    uint32_t cmdsize;
};
struct segment_command_64 {
    uint32_t cmd;
    uint32_t cmdsize;
    char segname[16];
    uint64_t vmaddr;
    uint64_t vmsize;
    uint64_t fileoff;
    uint64_t filesize;
    uint32_t maxprot;
    uint32_t initprot;
    uint32_t nsects;
    uint32_t flags;
};
struct section_64 {
    char sectname[16];
    char segname[16];
    uint64_t addr;
    uint64_t size;
    uint32_t offset;
    uint32_t align;
    uint32_t reloff;
    uint32_t nreloc;
    uint32_t flags;
    uint32_t reserved1;
    uint32_t reserved2;
    uint32_t reserved3;
};
struct uuid_command {
    uint32_t cmd;
    uint32_t cmdsize;
    uint8_t uuid[16];
};
struct linkedit_data_command {
    uint32_t cmd;
    uint32_t cmdsize;
    uint32_t dataoff;
    uint32_t datasize;
};
#endif

typedef struct {
    /* 17 hooks */
    uintptr_t isDeviceSupported;
    uintptr_t onConnectedSetProtocol;
    uintptr_t hasPairingAgent;
    uintptr_t dispatchPairingRequest;
    uintptr_t canDeliverWhilePaused;
    uintptr_t setA2dpAclSimultaneous;
    uintptr_t writeHiPrioConn;
    uintptr_t hciModeChange;
    uintptr_t oiLeConnect;
    uintptr_t oiLeAutoConnect;
    uintptr_t classicSyncCfg;
    uintptr_t leMasterUpdateParams;
    uintptr_t initCBQueue;
    uintptr_t attSessionCtor;
    uintptr_t getAutoConnScan;
    uintptr_t getObsScan;
    uintptr_t a2dpSetStreaming;

    /* 13 helpers */
    uintptr_t getClassOfDevice;
    uintptr_t getDeviceType;
    uintptr_t findPairingSession;
    uintptr_t getUIAlertManager;
    uintptr_t respondToPairing;
    uintptr_t isValidLEHandle;
    uintptr_t numAcl;
    uintptr_t iterAcl;
    uintptr_t numLE;
    uintptr_t iterLE;
    uintptr_t numSCO;
    uintptr_t exitSniffMode;
    uintptr_t getBTDriver;

    /* 5 globals */
    uintptr_t gLePairingManager;
    uintptr_t gLePairingManagerOnce;
    uintptr_t gLePairingManagerInitBlock;
    uintptr_t gLeConnecting;
    uintptr_t gCBQueueObj;

    /* metadata */
    bool usedStaticTable;
    uint8_t uuid[16];
} MS12BTResolvedOffsets;

typedef struct {
    const uint8_t *base;
    bool isFileImage;
    uintptr_t textVmAddr;

    const uint8_t *textPtr;
    uintptr_t textRva;
    size_t textSize;

    uintptr_t stubsRva;

    const uint8_t *cstrPtr;
    uintptr_t cstrRva;
    size_t cstrSize;

    const uint8_t *oslogPtr;
    uintptr_t oslogRva;
    size_t oslogSize;

    const uint8_t *dataConstPtr;
    uintptr_t dataConstRva;
    size_t dataConstSize;

    uintptr_t dataRva;
    size_t dataSize;

    uintptr_t bssRva;
    size_t bssSize;

    const uint8_t *funcStartsPtr;
    size_t funcStartsSize;

    uint32_t *funcs;
    size_t funcCount;

    uint8_t uuid[16];
} MS12BTImageView;

static inline bool MS12VerifyARM64Prologue(uintptr_t addr, const char *label) {
    (void)label;
    if (addr == 0 || (addr & 3U) != 0) {
        return false;
    }
    uint32_t insn = *(const uint32_t *)addr;
    /* SUB SP, SP, #imm */
    if ((insn & 0xffc003ffU) == 0xd10003ffU) {
        return true;
    }
    /* STP Rt1, Rt2, [SP, #imm]! (pre-index stack save) */
    if ((insn & 0xffc003e0U) == 0xa98003e0U) {
        return true;
    }
    /* PACIBSP / BTI */
    if (insn == 0xd503237fU || insn == 0xd503245fU || insn == 0xd503249fU) {
        return true;
    }
    /* STR Xn, [SP, #imm]! */
    if ((insn & 0xffc003e0U) == 0xf80003e0U) {
        return true;
    }
    return false;
}

static inline void MS12FillStatic16H81(MS12BTResolvedOffsets *out) {
    out->isDeviceSupported       = 0x2b0d94;
    out->onConnectedSetProtocol  = 0x2ae924;
    out->hasPairingAgent         = 0x372644;
    out->dispatchPairingRequest  = 0x3726f4;
    out->canDeliverWhilePaused   = 0x352a0c;
    out->setA2dpAclSimultaneous  = 0x1aa000;
    out->writeHiPrioConn         = 0x1ac3c4;
    out->hciModeChange           = 0x0b9efc;
    out->oiLeConnect             = 0x125780;
    out->oiLeAutoConnect         = 0x125e68;
    out->classicSyncCfg          = 0x126954;
    out->leMasterUpdateParams    = 0x1275ac;
    out->initCBQueue             = 0x24a824;
    out->attSessionCtor          = 0x0152a4;
    out->getAutoConnScan         = 0x33b9e4;
    out->getObsScan              = 0x34e2d0;
    out->a2dpSetStreaming        = 0x010654;

    out->getClassOfDevice        = 0x232290;
    out->getDeviceType           = 0x231bc4;
    out->findPairingSession      = 0x36f3fc;
    out->getUIAlertManager       = 0x1daae0;
    out->respondToPairing        = 0x35b64c;
    out->isValidLEHandle         = 0x0cfa38;
    out->numAcl                  = 0x0d0dc4;
    out->iterAcl                 = 0x0d0e40;
    out->numLE                   = 0x0d0f2c;
    out->iterLE                  = 0x0d0fa8;
    out->numSCO                  = 0x0d109c;
    out->exitSniffMode           = 0x0baec0;
    out->getBTDriver             = 0x1d9bec;

    out->gLePairingManager          = 0x4786c0;
    out->gLePairingManagerOnce      = 0x4786c8;
    out->gLePairingManagerInitBlock = 0x46b210;
    out->gLeConnecting              = 0x481eb6;
    out->gCBQueueObj                = 0x484e70;

    out->usedStaticTable = true;
}

static inline bool MS12BTMatches16H81UUID(const uint8_t uuid[16]) {
    static const uint8_t kUUID16H81[16] = {
        0x02, 0x24, 0xcb, 0x76, 0x96, 0x30, 0x37, 0x3d,
        0x81, 0x92, 0xed, 0x86, 0x0b, 0x44, 0x1b, 0xff
    };
    return memcmp(uuid, kUUID16H81, 16) == 0;
}

static inline const uint8_t *ms12_sect_ptr(const MS12BTImageView *img,
                                           const struct section_64 *sect) {
    if (img->isFileImage) {
        return img->base + sect->offset;
    }
    return img->base + (uintptr_t)(sect->addr - img->textVmAddr);
}

static inline bool MS12ParseBTImage(const uint8_t *base,
                                    bool isFileImage,
                                    MS12BTImageView *img) {
    memset(img, 0, sizeof(*img));
    if (!base) {
        return false;
    }
    const struct mach_header_64 *mh = (const struct mach_header_64 *)base;
    if (mh->magic != MH_MAGIC_64) {
        return false;
    }

    img->base = base;
    img->isFileImage = isFileImage;
    img->textVmAddr = 0x100000000ULL;

    uint64_t linkeditVmAddr = 0;
    uint64_t linkeditFileOff = 0;
    uint32_t funcStartsOff = 0;
    uint32_t funcStartsSize = 0;

    const uint8_t *lcPtr = base + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < mh->ncmds; i++) {
        const struct load_command *lc = (const struct load_command *)lcPtr;
        if (lc->cmdsize < sizeof(struct load_command)) {
            return false;
        }
        if (lc->cmd == LC_SEGMENT_64 && lc->cmdsize >= sizeof(struct segment_command_64)) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)lcPtr;
            if (strncmp(seg->segname, "__TEXT", 16) == 0) {
                img->textVmAddr = (uintptr_t)seg->vmaddr;
            } else if (strncmp(seg->segname, "__LINKEDIT", 16) == 0) {
                linkeditVmAddr = seg->vmaddr;
                linkeditFileOff = seg->fileoff;
            }
            const uint8_t *sectPtr = lcPtr + sizeof(struct segment_command_64);
            for (uint32_t s = 0; s < seg->nsects; s++) {
                const struct section_64 *sect = (const struct section_64 *)sectPtr;
                if (strncmp(sect->segname, "__TEXT", 16) == 0) {
                    if (strncmp(sect->sectname, "__text", 16) == 0) {
                        img->textPtr = ms12_sect_ptr(img, sect);
                        img->textRva = (uintptr_t)(sect->addr - img->textVmAddr);
                        img->textSize = (size_t)sect->size;
                    } else if (strncmp(sect->sectname, "__stubs", 16) == 0) {
                        img->stubsRva = (uintptr_t)(sect->addr - img->textVmAddr);
                    } else if (strncmp(sect->sectname, "__cstring", 16) == 0) {
                        img->cstrPtr = ms12_sect_ptr(img, sect);
                        img->cstrRva = (uintptr_t)(sect->addr - img->textVmAddr);
                        img->cstrSize = (size_t)sect->size;
                    } else if (strncmp(sect->sectname, "__oslogstring", 16) == 0) {
                        img->oslogPtr = ms12_sect_ptr(img, sect);
                        img->oslogRva = (uintptr_t)(sect->addr - img->textVmAddr);
                        img->oslogSize = (size_t)sect->size;
                    }
                } else if (strncmp(sect->segname, "__DATA", 16) == 0) {
                    if (strncmp(sect->sectname, "__const", 16) == 0) {
                        img->dataConstPtr = ms12_sect_ptr(img, sect);
                        img->dataConstRva = (uintptr_t)(sect->addr - img->textVmAddr);
                        img->dataConstSize = (size_t)sect->size;
                    } else if (strncmp(sect->sectname, "__data", 16) == 0) {
                        img->dataRva = (uintptr_t)(sect->addr - img->textVmAddr);
                        img->dataSize = (size_t)sect->size;
                    } else if (strncmp(sect->sectname, "__bss", 16) == 0) {
                        img->bssRva = (uintptr_t)(sect->addr - img->textVmAddr);
                        img->bssSize = (size_t)sect->size;
                    }
                }
                sectPtr += sizeof(struct section_64);
            }
        } else if (lc->cmd == LC_UUID && lc->cmdsize >= sizeof(struct uuid_command)) {
            const struct uuid_command *uc = (const struct uuid_command *)lcPtr;
            memcpy(img->uuid, uc->uuid, 16);
        } else if (lc->cmd == LC_FUNCTION_STARTS && lc->cmdsize >= sizeof(struct linkedit_data_command)) {
            const struct linkedit_data_command *fs = (const struct linkedit_data_command *)lcPtr;
            funcStartsOff = fs->dataoff;
            funcStartsSize = fs->datasize;
        }
        lcPtr += lc->cmdsize;
    }

    if (img->textPtr == NULL || img->textSize == 0) {
        return false;
    }

    /* Decode LC_FUNCTION_STARTS ULEB128 table */
    if (funcStartsOff != 0 && funcStartsSize != 0) {
        const uint8_t *fsPtr = NULL;
        if (isFileImage) {
            fsPtr = base + funcStartsOff;
        } else if (linkeditVmAddr != 0 && funcStartsOff >= linkeditFileOff) {
            fsPtr = base + (uintptr_t)(linkeditVmAddr - img->textVmAddr) + (uintptr_t)(funcStartsOff - linkeditFileOff);
        }
        if (fsPtr != NULL) {
            img->funcStartsPtr = fsPtr;
            img->funcStartsSize = funcStartsSize;
            size_t cap = 16384;
            uint32_t *arr = (uint32_t *)malloc(cap * sizeof(uint32_t));
            if (arr != NULL) {
                size_t count = 0;
                const uint8_t *p = fsPtr;
                const uint8_t *end = fsPtr + funcStartsSize;
                uint64_t cur = 0;
                while (p < end) {
                    uint64_t val = 0;
                    unsigned shift = 0;
                    while (p < end) {
                        uint8_t b = *p++;
                        val |= (uint64_t)(b & 0x7fU) << shift;
                        if ((b & 0x80U) == 0) {
                            break;
                        }
                        shift += 7;
                        if (shift >= 64) {
                            break;
                        }
                    }
                    if (val == 0) {
                        break;
                    }
                    cur += val;
                    if (count == cap) {
                        size_t newCap = cap * 2;
                        uint32_t *tmp = (uint32_t *)realloc(arr, newCap * sizeof(uint32_t));
                        if (!tmp) {
                            break;
                        }
                        arr = tmp;
                        cap = newCap;
                    }
                    arr[count++] = (uint32_t)cur;
                }
                img->funcs = arr;
                img->funcCount = count;
            }
        }
    }

    return true;
}

static inline void MS12FreeBTImage(MS12BTImageView *img) {
    if (img && img->funcs) {
        free(img->funcs);
        img->funcs = NULL;
        img->funcCount = 0;
    }
}

static inline uintptr_t ms12_read_insn(const MS12BTImageView *img, uintptr_t rva) {
    if (rva < img->textRva || rva + 4 > img->textRva + img->textSize) {
        return 0;
    }
    return *(const uint32_t *)(img->textPtr + (rva - img->textRva));
}

static inline uintptr_t ms12_decode_adrp(uint32_t insn, uintptr_t pcRva) {
    uint32_t immlo = (insn >> 29) & 0x3U;
    uint32_t immhi = (insn >> 5) & 0x7ffffU;
    int32_t imm = (int32_t)((immhi << 2) | immlo);
    if (imm & (1 << 20)) {
        imm -= (1 << 21);
    }
    return (uintptr_t)((int64_t)(pcRva & ~(uintptr_t)0xfffULL) + ((int64_t)imm << 12));
}

static inline uintptr_t ms12_decode_adr(uint32_t insn, uintptr_t pcRva) {
    uint32_t immlo = (insn >> 29) & 0x3U;
    uint32_t immhi = (insn >> 5) & 0x7ffffU;
    int32_t imm = (int32_t)((immhi << 2) | immlo);
    if (imm & (1 << 20)) {
        imm -= (1 << 21);
    }
    return (uintptr_t)((int64_t)pcRva + (int64_t)imm);
}

static inline uintptr_t ms12_decode_bl(uint32_t insn, uintptr_t pcRva) {
    int32_t imm26 = (int32_t)(insn & 0x03ffffffU);
    if (imm26 & (1 << 25)) {
        imm26 -= (1 << 26);
    }
    return (uintptr_t)((int64_t)pcRva + ((int64_t)imm26 << 2));
}

static inline ptrdiff_t ms12_func_index_of(const MS12BTImageView *img, uintptr_t rva) {
    if (!img->funcs || img->funcCount == 0) {
        return -1;
    }
    size_t lo = 0;
    size_t hi = img->funcCount;
    while (lo < hi) {
        size_t mid = lo + (hi - lo) / 2;
        if (img->funcs[mid] <= (uint32_t)rva) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return (lo == 0) ? -1 : (ptrdiff_t)(lo - 1);
}

static inline uintptr_t ms12_func_of(const MS12BTImageView *img, uintptr_t rva) {
    ptrdiff_t idx = ms12_func_index_of(img, rva);
    return (idx >= 0) ? (uintptr_t)img->funcs[idx] : 0;
}

static inline bool ms12_func_range(const MS12BTImageView *img, uintptr_t fnRva,
                                   uintptr_t *outStart, uintptr_t *outEnd) {
    if (!img->funcs || img->funcCount == 0 || fnRva == 0) {
        return false;
    }
    size_t lo = 0;
    size_t hi = img->funcCount;
    while (lo < hi) {
        size_t mid = lo + (hi - lo) / 2;
        if (img->funcs[mid] < (uint32_t)fnRva) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    if (lo >= img->funcCount || img->funcs[lo] != (uint32_t)fnRva) {
        return false;
    }
    *outStart = fnRva;
    if (lo + 1 < img->funcCount) {
        *outEnd = (uintptr_t)img->funcs[lo + 1];
    } else {
        *outEnd = img->textRva + img->textSize;
    }
    return true;
}

static inline uintptr_t ms12_search_cstr_sect(const uint8_t *ptr, uintptr_t baseRva,
                                              size_t sectSize, const char *needle) {
    if (!ptr || sectSize == 0 || !needle) {
        return 0;
    }
    size_t nlen = strlen(needle);
    if (nlen == 0 || nlen + 1 > sectSize) {
        return 0;
    }
    size_t limit = sectSize - nlen;
    for (size_t i = 0; i < limit; i++) {
        if ((i == 0 || ptr[i - 1] == '\0') &&
            ptr[i] == (uint8_t)needle[0] &&
            ptr[i + nlen] == '\0' &&
            memcmp(ptr + i, needle, nlen) == 0) {
            return baseRva + i;
        }
    }
    return 0;
}

static inline uintptr_t ms12_find_string_rva(const MS12BTImageView *img, const char *needle) {
    uintptr_t rva = ms12_search_cstr_sect(img->cstrPtr, img->cstrRva, img->cstrSize, needle);
    if (rva != 0) {
        return rva;
    }
    return ms12_search_cstr_sect(img->oslogPtr, img->oslogRva, img->oslogSize, needle);
}

static inline bool ms12_append_unique(uintptr_t *arr, size_t *count, size_t maxOut, uintptr_t val) {
    if (val == 0) {
        return false;
    }
    for (size_t i = 0; i < *count; i++) {
        if (arr[i] == val) {
            return false;
        }
    }
    if (*count < maxOut) {
        arr[(*count)++] = val;
        return true;
    }
    return false;
}

static inline size_t ms12_find_funcs_referencing_string(const MS12BTImageView *img,
                                                        const char *needle,
                                                        uintptr_t *outFuncs,
                                                        size_t maxOut) {
    uintptr_t targetRva = ms12_find_string_rva(img, needle);
    if (targetRva == 0 || !img->funcs || img->funcCount == 0) {
        return 0;
    }
    size_t count = 0;
    uintptr_t adrpPage[32];
    bool adrpValid[32];
    memset(adrpValid, 0, sizeof(adrpValid));
    uintptr_t prevFn = 0;

    for (size_t pos = 0; pos + 4 <= img->textSize; pos += 4) {
        uintptr_t rva = img->textRva + pos;
        uintptr_t fn = ms12_func_of(img, rva);
        if (fn != prevFn) {
            memset(adrpValid, 0, sizeof(adrpValid));
            prevFn = fn;
        }
        uint32_t insn = *(const uint32_t *)(img->textPtr + pos);
        if ((insn & 0x9f000000U) == 0x90000000U) {
            /* ADRP */
            uint32_t rd = insn & 0x1fU;
            adrpPage[rd] = ms12_decode_adrp(insn, rva);
            adrpValid[rd] = true;
        } else if ((insn & 0xffc00000U) == 0x91000000U) {
            /* ADD Xd, Xn, #imm12 (shift=0) */
            uint32_t rd = insn & 0x1fU;
            uint32_t rn = (insn >> 5) & 0x1fU;
            uint32_t imm12 = (insn >> 10) & 0xfffU;
            if (adrpValid[rn] && (adrpPage[rn] + imm12) == targetRva) {
                ms12_append_unique(outFuncs, &count, maxOut, fn);
            }
            if (rd != rn) {
                adrpValid[rd] = false;
            }
        } else if ((insn & 0x9f000000U) == 0x10000000U) {
            /* ADR */
            if (ms12_decode_adr(insn, rva) == targetRva) {
                ms12_append_unique(outFuncs, &count, maxOut, fn);
            }
        }
    }
    return count;
}

static inline uintptr_t ms12_find_unique_func_by_string(const MS12BTImageView *img,
                                                        const char *needle) {
    uintptr_t hits[4];
    size_t n = ms12_find_funcs_referencing_string(img, needle, hits, 4);
    return (n == 1) ? hits[0] : 0;
}

static inline size_t ms12_get_nonstub_bls(const MS12BTImageView *img, uintptr_t fnRva,
                                          uintptr_t *outBLs, size_t maxOut) {
    uintptr_t s = 0, e = 0;
    if (!ms12_func_range(img, fnRva, &s, &e)) {
        return 0;
    }
    size_t count = 0;
    for (uintptr_t rva = s; rva + 4 <= e; rva += 4) {
        uint32_t insn = (uint32_t)ms12_read_insn(img, rva);
        if ((insn & 0xfc000000U) == 0x94000000U) {
            uintptr_t tgt = ms12_decode_bl(insn, rva);
            if (tgt >= img->textRva && (img->stubsRva == 0 || tgt < img->stubsRva)) {
                ms12_append_unique(outBLs, &count, maxOut, tgt);
            }
        }
    }
    return count;
}

static inline size_t ms12_intersect_bls(const uintptr_t *a, size_t na,
                                        const uintptr_t *b, size_t nb,
                                        uintptr_t *out, size_t maxOut) {
    size_t count = 0;
    for (size_t i = 0; i < na; i++) {
        for (size_t j = 0; j < nb; j++) {
            if (a[i] == b[j]) {
                ms12_append_unique(out, &count, maxOut, a[i]);
                break;
            }
        }
    }
    return count;
}

static inline size_t ms12_find_callers_of(const MS12BTImageView *img, uintptr_t targetFn,
                                          uintptr_t *outCallers, size_t maxOut) {
    if (targetFn == 0) {
        return 0;
    }
    size_t count = 0;
    for (size_t pos = 0; pos + 4 <= img->textSize; pos += 4) {
        uint32_t insn = *(const uint32_t *)(img->textPtr + pos);
        if ((insn & 0xfc000000U) == 0x94000000U) {
            uintptr_t rva = img->textRva + pos;
            if (ms12_decode_bl(insn, rva) == targetFn) {
                uintptr_t fn = ms12_func_of(img, rva);
                ms12_append_unique(outCallers, &count, maxOut, fn);
            }
        }
    }
    return count;
}

static inline bool ms12_is_in_data_const(const MS12BTImageView *img, uintptr_t fnRva) {
    if (!img->dataConstPtr || img->dataConstSize < 8 || fnRva == 0) {
        return false;
    }
    uint64_t expected = img->isFileImage
        ? (uint64_t)(img->textVmAddr + fnRva)
        : (uint64_t)((uintptr_t)img->base + fnRva);
    for (size_t off = 0; off + 8 <= img->dataConstSize; off += 8) {
        uint64_t val = *(const uint64_t *)(img->dataConstPtr + off);
        if (val == expected) {
            return true;
        }
    }
    return false;
}

static inline bool ms12_func_contains_insn(const MS12BTImageView *img, uintptr_t fnRva,
                                           uint32_t expectedInsn) {
    uintptr_t s = 0, e = 0;
    if (!ms12_func_range(img, fnRva, &s, &e)) {
        return false;
    }
    for (uintptr_t rva = s; rva + 4 <= e; rva += 4) {
        if ((uint32_t)ms12_read_insn(img, rva) == expectedInsn) {
            return true;
        }
    }
    return false;
}

static inline uintptr_t ms12_abs_diff(uintptr_t a, uintptr_t b) {
    return (a >= b) ? (a - b) : (b - a);
}

static inline uintptr_t ms12_find_first_bss_access(const MS12BTImageView *img,
                                                   uintptr_t fnRva,
                                                   bool isStore64) {
    uintptr_t s = 0, e = 0;
    if (!ms12_func_range(img, fnRva, &s, &e) || img->bssSize == 0) {
        return 0;
    }
    uintptr_t adrpPage[32];
    bool adrpValid[32];
    memset(adrpValid, 0, sizeof(adrpValid));
    uintptr_t bssEnd = img->bssRva + img->bssSize;

    for (uintptr_t rva = s; rva + 4 <= e; rva += 4) {
        uint32_t insn = (uint32_t)ms12_read_insn(img, rva);
        if ((insn & 0x9f000000U) == 0x90000000U) {
            uint32_t rd = insn & 0x1fU;
            adrpPage[rd] = ms12_decode_adrp(insn, rva);
            adrpValid[rd] = true;
        } else if (isStore64 && (insn & 0xffc00000U) == 0xf9000000U) {
            /* STR Xt, [Xn, #imm12*8] */
            uint32_t rn = (insn >> 5) & 0x1fU;
            uint32_t imm = ((insn >> 10) & 0xfffU) << 3;
            if (adrpValid[rn]) {
                uintptr_t tgt = adrpPage[rn] + imm;
                if (tgt >= img->bssRva && tgt < bssEnd) {
                    return tgt;
                }
            }
        } else if (!isStore64 && (insn & 0xffc00000U) == 0x39400000U) {
            /* LDRB Wt, [Xn, #imm12] */
            uint32_t rn = (insn >> 5) & 0x1fU;
            uint32_t imm = (insn >> 10) & 0xfffU;
            if (adrpValid[rn]) {
                uintptr_t tgt = adrpPage[rn] + imm;
                if (tgt >= img->bssRva && tgt < bssEnd) {
                    return tgt;
                }
            }
        }
    }
    return 0;
}

static inline bool MS12ResolveBluetoothdDynamic(const MS12BTImageView *img,
                                                MS12BTResolvedOffsets *out) {
    if (!img || !out || !img->funcs || img->funcCount == 0) {
        return false;
    }

    /* 1. Direct unique string xrefs */
    out->onConnectedSetProtocol = ms12_find_unique_func_by_string(
        img, "Failed to set HID protocol with result %{bluetooth:OI_STATUS}u");
    out->writeHiPrioConn = ms12_find_unique_func_by_string(
        img, "iPAMaxThreshold");
    out->hciModeChange = ms12_find_unique_func_by_string(
        img, "OI_HCIEventHandler_ModeChange Bad Handle: %x");
    out->oiLeConnect = ms12_find_unique_func_by_string(
        img, "Connecting with interval:%dms-%dms, latency=%d, timeout=%dms");
    out->classicSyncCfg = ms12_find_unique_func_by_string(
        img, "ClassicSynchronousConfigChanged LE scaling completed with error %!");
    out->leMasterUpdateParams = ms12_find_unique_func_by_string(
        img, "Can't send a connection update as a slave.");
    out->initCBQueue = ms12_find_unique_func_by_string(
        img, "com.apple.bluetooth.coreBluetooth");
    out->attSessionCtor = ms12_find_unique_func_by_string(
        img, "Entitled Scan Client - Checked in");
    out->a2dpSetStreaming = ms12_find_unique_func_by_string(
        img, "Bluetooth Daemon: A2DP streaming to %{private}s: %s");
    out->dispatchPairingRequest = ms12_find_unique_func_by_string(
        img, "Dispatching programmatic pairing request for device \"%@\" to session \"%{public}s\"");
    out->getObsScan = ms12_find_unique_func_by_string(
        img, "Daemon is requesting scan parameters %d/%d (%{public}s)");
    out->getDeviceType = ms12_find_unique_func_by_string(
        img, "Applying workaround for Apple Audio Device: unknown->headphones");

    /* 2. oiLeAutoConnect */
    {
        uintptr_t hits[8];
        size_t n = ms12_find_funcs_referencing_string(
            img, "Cannot connect to device, pending attempt already in progress.", hits, 8);
        uintptr_t candidate = 0;
        size_t matchCount = 0;
        for (size_t i = 0; i < n; i++) {
            if (hits[i] != out->oiLeConnect) {
                candidate = hits[i];
                matchCount++;
            }
        }
        if (matchCount == 1) {
            out->oiLeAutoConnect = candidate;
        }
    }

    /* 3. setA2dpAclSimultaneous: "Sending: %{public}s" + mov w1,#0x58 + in __DATA.__const */
    {
        uintptr_t hits[160];
        size_t n = ms12_find_funcs_referencing_string(img, "Sending: %{public}s", hits, 160);
        uintptr_t candidate = 0;
        size_t matchCount = 0;
        for (size_t i = 0; i < n; i++) {
            if (ms12_func_contains_insn(img, hits[i], 0x52800b01U) &&
                ms12_is_in_data_const(img, hits[i])) {
                candidate = hits[i];
                matchCount++;
            }
        }
        if (matchCount == 1) {
            out->setA2dpAclSimultaneous = candidate;
        }
    }

    /* 4. canDeliverWhilePaused */
    {
        uintptr_t fa = ms12_find_unique_func_by_string(img, "Adding address %@ for UUID %@ to matching list");
        uintptr_t fb = ms12_find_unique_func_by_string(img, "Ignoring duplicate advertisement data for device \"%s\"");
        uintptr_t ba[64], bb[64], inter[16];
        size_t na = ms12_get_nonstub_bls(img, fa, ba, 64);
        size_t nb = ms12_get_nonstub_bls(img, fb, bb, 64);
        size_t ni = ms12_intersect_bls(ba, na, bb, nb, inter, 16);
        if (ni == 1) {
            out->canDeliverWhilePaused = inter[0];
        }
    }

    /* 5. getAutoConnScan */
    {
        uintptr_t fa = ms12_find_unique_func_by_string(img, "Next connection parameters are: window - 0x%x, interval - 0x%x");
        uintptr_t fb = ms12_find_unique_func_by_string(img, "Cancelling connections due to screen state changed");
        uintptr_t ba[64], bb[64], inter[32];
        size_t na = ms12_get_nonstub_bls(img, fa, ba, 64);
        size_t nb = ms12_get_nonstub_bls(img, fb, bb, 64);
        size_t ni = ms12_intersect_bls(ba, na, bb, nb, inter, 32);
        uintptr_t best = 0;
        uintptr_t bestDist = 0x10000;
        for (size_t i = 0; i < ni; i++) {
            uintptr_t d = ms12_abs_diff(inter[i], fb);
            if (d < bestDist) {
                bestDist = d;
                best = inter[i];
            }
        }
        out->getAutoConnScan = best;
    }

    /* 6. findPairingSession: 1st non-stub BL of dispatchPairingRequest */
    {
        uintptr_t bls[16];
        size_t n = ms12_get_nonstub_bls(img, out->dispatchPairingRequest, bls, 16);
        if (n >= 1) {
            out->findPairingSession = bls[0];
        }
    }

    /* 7. hasPairingAgent: smallest caller of findPairingSession != dispatchPairingRequest */
    if (out->findPairingSession != 0) {
        uintptr_t callers[16];
        size_t nc = ms12_find_callers_of(img, out->findPairingSession, callers, 16);
        uintptr_t best = 0;
        uintptr_t bestSize = ~(uintptr_t)0;
        for (size_t i = 0; i < nc; i++) {
            if (callers[i] == out->dispatchPairingRequest) {
                continue;
            }
            uintptr_t s = 0, e = 0;
            if (ms12_func_range(img, callers[i], &s, &e)) {
                uintptr_t sz = e - s;
                if (sz < bestSize) {
                    bestSize = sz;
                    best = callers[i];
                }
            }
        }
        out->hasPairingAgent = best;
    }

    /* 8. getUIAlertManager */
    {
        uintptr_t fb = ms12_find_unique_func_by_string(img, "Trying to reload paired devices from the synced keychain");
        uintptr_t ba[64], bb[64], inter[16];
        size_t na = ms12_get_nonstub_bls(img, out->dispatchPairingRequest, ba, 64);
        size_t nb = ms12_get_nonstub_bls(img, fb, bb, 64);
        size_t ni = ms12_intersect_bls(ba, na, bb, nb, inter, 16);
        if (ni == 1) {
            out->getUIAlertManager = inter[0];
        }
    }

    /* 9. respondToPairing */
    {
        uintptr_t fb = ms12_find_unique_func_by_string(
            img, "Received pairing notification callback for unknown notification - ignoring...");
        uintptr_t ba[64], bb[64], inter[16];
        size_t na = ms12_get_nonstub_bls(img, out->dispatchPairingRequest, ba, 64);
        size_t nb = ms12_get_nonstub_bls(img, fb, bb, 64);
        size_t ni = ms12_intersect_bls(ba, na, bb, nb, inter, 16);
        if (ni == 1) {
            out->respondToPairing = inter[0];
        }
    }

    /* 10. isDeviceSupported: caller of getDeviceType in __DATA.__const closest to onConnectedSetProtocol */
    if (out->getDeviceType != 0 && out->onConnectedSetProtocol != 0) {
        uintptr_t callers[32];
        size_t nc = ms12_find_callers_of(img, out->getDeviceType, callers, 32);
        uintptr_t best = 0;
        uintptr_t bestDist = 0x10000;
        for (size_t i = 0; i < nc; i++) {
            if (!ms12_is_in_data_const(img, callers[i])) {
                continue;
            }
            uintptr_t d = ms12_abs_diff(callers[i], out->onConnectedSetProtocol);
            if (d < bestDist) {
                bestDist = d;
                best = callers[i];
            }
        }
        out->isDeviceSupported = best;
    }

    /* 11. getClassOfDevice: 1st non-stub BL of isDeviceSupported */
    {
        uintptr_t bls[16];
        size_t n = ms12_get_nonstub_bls(img, out->isDeviceSupported, bls, 16);
        if (n >= 1) {
            out->getClassOfDevice = bls[0];
        }
    }

    /* 12. getBTDriver */
    {
        uintptr_t fa = ms12_find_unique_func_by_string(img, "kCBMsgArgAntennaDiversityEnable");
        uintptr_t fb = ms12_find_unique_func_by_string(img, "Error parsing XPC Args");
        uintptr_t ba[64], bb[64], inter[16];
        size_t na = ms12_get_nonstub_bls(img, fa, ba, 64);
        size_t nb = ms12_get_nonstub_bls(img, fb, bb, 64);
        size_t ni = ms12_intersect_bls(ba, na, bb, nb, inter, 16);
        if (ni == 1) {
            out->getBTDriver = inter[0];
        }
    }

    /* 13. isValidLEHandle: 1st non-stub BL of leMasterUpdateParams */
    {
        uintptr_t bls[16];
        size_t n = ms12_get_nonstub_bls(img, out->leMasterUpdateParams, bls, 16);
        if (n >= 1) {
            out->isValidLEHandle = bls[0];
        }
    }

    /* 14. iterLE: 1st non-stub BL of classicSyncCfg */
    {
        uintptr_t bls[16];
        size_t n = ms12_get_nonstub_bls(img, out->classicSyncCfg, bls, 16);
        if (n >= 1) {
            out->iterLE = bls[0];
        }
    }

    /* 15. numAcl & numLE */
    if (out->iterLE != 0) {
        uintptr_t fnDisableRS = ms12_find_unique_func_by_string(
            img, "Disable RS on single-conn for device %: enabled %d numAcl %d, numLE %d");
        uintptr_t bls[32];
        size_t nb = ms12_get_nonstub_bls(img, fnDisableRS, bls, 32);
        uintptr_t near[8];
        size_t nn = 0;
        for (size_t i = 0; i < nb; i++) {
            if (ms12_abs_diff(bls[i], out->iterLE) < 0x1000 && bls[i] < out->iterLE) {
                ms12_append_unique(near, &nn, 8, bls[i]);
            }
        }
        if (nn == 2) {
            if (near[0] < near[1]) {
                out->numAcl = near[0];
                out->numLE = near[1];
            } else {
                out->numAcl = near[1];
                out->numLE = near[0];
            }
        }
    }

    /* 16. iterAcl: next function after numAcl */
    if (out->numAcl != 0) {
        ptrdiff_t idx = ms12_func_index_of(img, out->numAcl);
        if (idx >= 0 && (size_t)(idx + 1) < img->funcCount) {
            uintptr_t cand = (uintptr_t)img->funcs[idx + 1];
            uintptr_t s = 0, e = 0;
            if (ms12_func_range(img, cand, &s, &e)) {
                uintptr_t sz = e - s;
                if (sz >= 80 && sz <= 200) {
                    out->iterAcl = cand;
                }
            }
        }
    }

    /* 17. numSCO: 2nd function after iterLE */
    if (out->iterLE != 0) {
        ptrdiff_t idx = ms12_func_index_of(img, out->iterLE);
        if (idx >= 0 && (size_t)(idx + 2) < img->funcCount) {
            uintptr_t cand = (uintptr_t)img->funcs[idx + 2];
            uintptr_t s = 0, e = 0;
            if (ms12_func_range(img, cand, &s, &e)) {
                uintptr_t sz = e - s;
                if (sz >= 80 && sz <= 200) {
                    out->numSCO = cand;
                }
            }
        }
    }

    /* 18. exitSniffMode */
    if (out->hciModeChange != 0) {
        uintptr_t fa = ms12_find_unique_func_by_string(img, "ConnectMediaStream for a2dpHandle %d");
        uintptr_t fb = ms12_find_unique_func_by_string(img, "Received start streaming command from device %{private}s");
        uintptr_t ba[64], bb[64], inter[32];
        size_t na = ms12_get_nonstub_bls(img, fa, ba, 64);
        size_t nb = ms12_get_nonstub_bls(img, fb, bb, 64);
        size_t ni = ms12_intersect_bls(ba, na, bb, nb, inter, 32);
        uintptr_t best = 0;
        uintptr_t bestDist = 0x8000;
        for (size_t i = 0; i < ni; i++) {
            uintptr_t d = ms12_abs_diff(inter[i], out->hciModeChange);
            if (d < bestDist) {
                bestDist = d;
                best = inter[i];
            }
        }
        out->exitSniffMode = best;
    }

    /* 19. Globals */
    out->gCBQueueObj = ms12_find_first_bss_access(img, out->initCBQueue, true);
    out->gLeConnecting = ms12_find_first_bss_access(img, out->oiLeConnect, false);
    /* gLePairingManager / gLePairingManagerOnce / gLePairingManagerInitBlock remain 0
     * unless verified via static table; BluetoothDaemonFix.x safely null-guards them. */

    out->usedStaticTable = false;
    return true;
}

static inline bool MS12ResolveBluetoothd(uintptr_t imageBase, MS12BTResolvedOffsets *out) {
    if (!out || imageBase == 0) {
        return false;
    }
    memset(out, 0, sizeof(*out));

    MS12BTImageView img;
    if (!MS12ParseBTImage((const uint8_t *)imageBase, false, &img)) {
        return false;
    }
    memcpy(out->uuid, img.uuid, 16);

    bool ok = false;
    if (MS12BTMatches16H81UUID(img.uuid)) {
        MS12FillStatic16H81(out);
        ok = true;
    } else {
        ok = MS12ResolveBluetoothdDynamic(&img, out);
    }

    MS12FreeBTImage(&img);
    return ok;
}

#endif /* MS12_BT_RESOLVER_H */
