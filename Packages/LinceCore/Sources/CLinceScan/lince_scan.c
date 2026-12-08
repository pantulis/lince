#include "lince_scan.h"

#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/mount.h>
#include <sys/attr.h>
#include <sys/vnode.h>
#include <time.h>
#include <unistd.h>

#define LINCE_BUF_SIZE (256 * 1024)

struct lince_scanner {
    int fd;
    char *buf;
    char *cursor;
    int remaining;
    int done;
    struct attrlist al;
};

lince_scanner *lince_scanner_open(const char *path, int *out_errno) {
    int fd = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0) {
        *out_errno = errno;
        return NULL;
    }
    lince_scanner *s = calloc(1, sizeof(*s));
    if (!s) {
        close(fd);
        *out_errno = ENOMEM;
        return NULL;
    }
    s->buf = malloc(LINCE_BUF_SIZE);
    if (!s->buf) {
        close(fd);
        free(s);
        *out_errno = ENOMEM;
        return NULL;
    }
    s->fd = fd;
    s->al.bitmapcount = ATTR_BIT_MAP_COUNT;
    s->al.commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_ERROR | ATTR_CMN_FSID |
                       ATTR_CMN_OBJTYPE | ATTR_CMN_CRTIME | ATTR_CMN_MODTIME | ATTR_CMN_FNDRINFO | ATTR_CMN_FLAGS |
                       ATTR_CMN_FILEID | ATTR_CMN_ADDEDTIME;
    s->al.dirattr = ATTR_DIR_ENTRYCOUNT;
    s->al.fileattr = ATTR_FILE_TOTALSIZE | ATTR_FILE_ALLOCSIZE;
    return s;
}

static void read_ts(char **p, int64_t *sec, int64_t *nsec) {
    struct timespec ts;
    memcpy(&ts, *p, sizeof(ts));
    *sec = ts.tv_sec;
    *nsec = ts.tv_nsec;
    *p += sizeof(ts);
}

static void parse_entry(char *entry, lince_entry *e) {
    e->name[0] = 0;
    e->objtype = 0;
    e->flags = 0;
    e->valid = 0;
    e->error = 0;
    e->fileid = 0;
    e->fsid0 = e->fsid1 = 0;
    e->totalsize = e->allocsize = 0;
    e->entrycount = 0;
    e->is_alias = 0;

    char *p = entry + sizeof(uint32_t); /* skip length */
    attribute_set_t ret;
    memcpy(&ret, p, sizeof(ret));
    p += sizeof(ret);

    if (ret.commonattr & ATTR_CMN_ERROR) {
        uint32_t err;
        memcpy(&err, p, sizeof(err));
        e->error = (int32_t)err;
        p += sizeof(err);
    }
    if (ret.commonattr & ATTR_CMN_NAME) {
        attrreference_t ref;
        memcpy(&ref, p, sizeof(ref));
        size_t len = ref.attr_length;
        if (len > LINCE_NAME_MAX) len = LINCE_NAME_MAX;
        memcpy(e->name, p + ref.attr_dataoffset, len);
        e->name[LINCE_NAME_MAX - 1] = 0;
        if (len > 0) e->name[len - 1] = 0;
        p += sizeof(ref);
    }
    if (ret.commonattr & ATTR_CMN_FSID) {
        fsid_t f;
        memcpy(&f, p, sizeof(f));
        e->fsid0 = f.val[0];
        e->fsid1 = f.val[1];
        p += sizeof(f);
    }
    if (ret.commonattr & ATTR_CMN_OBJTYPE) {
        fsobj_type_t t;
        memcpy(&t, p, sizeof(t));
        e->objtype = t;
        p += sizeof(t);
    }
    if (ret.commonattr & ATTR_CMN_CRTIME) {
        read_ts(&p, &e->crtime_sec, &e->crtime_nsec);
        e->valid |= LINCE_HAS_CRTIME;
    }
    if (ret.commonattr & ATTR_CMN_MODTIME) {
        read_ts(&p, &e->modtime_sec, &e->modtime_nsec);
        e->valid |= LINCE_HAS_MODTIME;
    }
    if (ret.commonattr & ATTR_CMN_FNDRINFO) {
        /* 32 bytes. For a file, the big-endian Finder flags are at offset 8; 0x8000 is kIsAlias.
           For a folder those bytes mean something else. */
        const uint8_t *info = (const uint8_t *)p;
        e->is_alias = e->objtype == VREG && (info[8] & 0x80) != 0;
        p += 32;
    }
    if (ret.commonattr & ATTR_CMN_FLAGS) {
        uint32_t fl;
        memcpy(&fl, p, sizeof(fl));
        e->flags = fl;
        e->valid |= LINCE_HAS_FLAGS;
        p += sizeof(fl);
    }
    if (ret.commonattr & ATTR_CMN_FILEID) {
        uint64_t id;
        memcpy(&id, p, sizeof(id));
        e->fileid = id;
        e->valid |= LINCE_HAS_FILEID;
        p += sizeof(id);
    }
    if (ret.commonattr & ATTR_CMN_ADDEDTIME) {
        read_ts(&p, &e->addedtime_sec, &e->addedtime_nsec);
        e->valid |= LINCE_HAS_ADDEDTIME;
    }
    if (ret.dirattr & ATTR_DIR_ENTRYCOUNT) {
        uint32_t c;
        memcpy(&c, p, sizeof(c));
        e->entrycount = c;
        e->valid |= LINCE_HAS_ENTRYCOUNT;
        p += sizeof(c);
    }
    if (ret.fileattr & ATTR_FILE_TOTALSIZE) {
        off_t sz;
        memcpy(&sz, p, sizeof(sz));
        e->totalsize = sz;
        e->valid |= LINCE_HAS_SIZE;
        p += sizeof(sz);
    }
    if (ret.fileattr & ATTR_FILE_ALLOCSIZE) {
        off_t sz;
        memcpy(&sz, p, sizeof(sz));
        e->allocsize = sz;
        e->valid |= LINCE_HAS_ALLOCSIZE;
        p += sizeof(sz);
    }
}

int lince_scanner_next(lince_scanner *s, lince_entry *out, int max, int *out_errno) {
    int n = 0;
    while (n < max) {
        if (s->remaining == 0) {
            if (s->done) break;
            int count = getattrlistbulk(s->fd, &s->al, s->buf, LINCE_BUF_SIZE, 0);
            if (count < 0) {
                *out_errno = errno;
                if (n > 0) {
                    s->done = 1;
                    return n;
                }
                return -1;
            }
            if (count == 0) {
                s->done = 1;
                break;
            }
            s->remaining = count;
            s->cursor = s->buf;
        }
        char *entry = s->cursor;
        uint32_t len;
        memcpy(&len, entry, sizeof(len));
        s->cursor += len;
        s->remaining--;
        parse_entry(entry, &out[n]);
        n++;
    }
    return n;
}

void lince_scanner_close(lince_scanner *s) {
    if (!s) return;
    close(s->fd);
    free(s->buf);
    free(s);
}
