#ifndef LINCE_SCAN_H
#define LINCE_SCAN_H

#include <stdint.h>

#define LINCE_NAME_MAX 1024

/// Bits in lince_entry.valid
enum {
    LINCE_HAS_CRTIME     = 1 << 0,
    LINCE_HAS_MODTIME    = 1 << 1,
    LINCE_HAS_ADDEDTIME  = 1 << 2,
    LINCE_HAS_SIZE       = 1 << 3,
    LINCE_HAS_ALLOCSIZE  = 1 << 4,
    LINCE_HAS_ENTRYCOUNT = 1 << 5,
    LINCE_HAS_FILEID     = 1 << 6,
    LINCE_HAS_FLAGS      = 1 << 7,
};

/// One directory entry as returned by getattrlistbulk(2), flattened.
typedef struct {
    char name[LINCE_NAME_MAX];
    uint32_t objtype;      /* enum vtype: VREG=1, VDIR=2, VLNK=5 */
    uint32_t flags;        /* st_flags (UF_HIDDEN etc.) */
    uint32_t valid;        /* LINCE_HAS_* */
    int32_t  error;        /* per-entry errno, 0 if fine */
    uint64_t fileid;
    int32_t  fsid0;
    int32_t  fsid1;
    int64_t  crtime_sec;
    int64_t  crtime_nsec;
    int64_t  modtime_sec;
    int64_t  modtime_nsec;
    int64_t  addedtime_sec;
    int64_t  addedtime_nsec;
    int64_t  totalsize;
    int64_t  allocsize;
    uint32_t entrycount;
    uint8_t  is_alias;     /* a file with the Finder alias flag */
} lince_entry;

typedef struct lince_scanner lince_scanner;

/// Opens a directory for bulk scanning. Returns NULL and sets *out_errno on failure.
lince_scanner *lince_scanner_open(const char *path, int *out_errno);

/// Fills up to `max` entries. Returns the number filled, 0 at the end, -1 on error (*out_errno set).
int lince_scanner_next(lince_scanner *s, lince_entry *out, int max, int *out_errno);

void lince_scanner_close(lince_scanner *s);

#endif
