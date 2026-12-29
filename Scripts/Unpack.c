// Standalone, on-demand helper. Read data with macOS libarchive but create
// only ordinary files and directories in the caller's private staging folder.
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <iconv.h>
#include <locale.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/xattr.h>
#include <unistd.h>

#if __has_include(<archive.h>) && __has_include(<archive_entry.h>)
#include <archive.h>
#include <archive_entry.h>
#else
// The command line macOS SDK ships the link stub without the C headers.
struct archive;
struct archive_entry;
struct archive *archive_read_new(void);
int archive_read_support_format_zip_seekable(struct archive *);
int archive_read_support_format_tar(struct archive *);
int archive_read_support_format_7zip(struct archive *);
int archive_read_support_format_rar(struct archive *);
int archive_read_support_format_rar5(struct archive *);
int archive_read_support_filter_gzip(struct archive *);
int archive_read_support_filter_xz(struct archive *);
int archive_read_support_filter_bzip2(struct archive *);
int archive_read_open_fd(struct archive *, int, size_t);
int archive_read_next_header(struct archive *, struct archive_entry **);
ssize_t archive_read_data(struct archive *, void *, size_t);
int archive_read_close(struct archive *);
int archive_read_free(struct archive *);
const char *archive_entry_pathname(struct archive_entry *);
const char *archive_entry_pathname_utf8(struct archive_entry *);
const char *archive_entry_symlink(struct archive_entry *);
const char *archive_entry_hardlink(struct archive_entry *);
int archive_entry_is_encrypted(struct archive_entry *);
int64_t archive_entry_size(struct archive_entry *);
mode_t archive_entry_filetype(struct archive_entry *);
#define ARCHIVE_EOF 1
#define ARCHIVE_OK 0
#endif

enum { INVALID = 1, UNSAFE = 2, LIMIT = 3, LOCKED = 4, IO_ERROR = 5, DUPLICATE = 6 };
static const int64_t maxBytes = 4LL * 1024 * 1024 * 1024;
static unsigned char quarantine[4096];
static ssize_t quarantineLength;
static int64_t total;
static unsigned created;

static bool applyQuarantine(int fd) {
    return quarantineLength <= 0 ||
        fsetxattr(fd, "com.apple.quarantine", quarantine, (size_t)quarantineLength, 0, 0) == 0;
}

static int copyContents(struct archive *reader, int target) {
    unsigned char buffer[65536];
    for (;;) {
        ssize_t count = archive_read_data(reader, buffer, sizeof(buffer));
        if (count == 0) return 0;
        if (count < 0) return INVALID;
        if (count > maxBytes - total) return LIMIT;
        total += count;
        for (ssize_t offset = 0; offset < count;) {
            ssize_t n = write(target, buffer + offset, (size_t)(count - offset));
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) return IO_ERROR;
            offset += n;
        }
    }
}

// Walk from the open root descriptor. No part of a path is interpreted
// by a shell, and neither parent directories nor leaves may be links.
static int extractEntry(struct archive *reader, struct archive_entry *entry, int root) {
    if (archive_entry_is_encrypted(entry)) return LOCKED;
    mode_t type = archive_entry_filetype(entry);
    if ((type != S_IFDIR && type != S_IFREG) || archive_entry_symlink(entry) || archive_entry_hardlink(entry))
        return UNSAFE;
    if (archive_entry_size(entry) > maxBytes - total) return LIMIT;
    const char *name = archive_entry_pathname_utf8(entry);
    char path[PATH_MAX];
    if (name) {
        if (!*name || strlcpy(path, name, sizeof(path)) >= sizeof(path)) return INVALID;
    } else {
        // Legacy Windows ZIP archives may store Chinese names as GBK without
        // the UTF-8 flag. Convert first, then apply the same path checks.
        const char *raw = archive_entry_pathname(entry);
        if (!raw || !*raw || strlen(raw) >= sizeof(path)) return INVALID;
        iconv_t decoder = iconv_open("UTF-8", "GB18030");
        if (decoder == (iconv_t)-1) return INVALID;
        char *input = (char *)raw, *output = path;
        size_t left = strlen(raw), space = sizeof(path) - 1;
        size_t converted = iconv(decoder, &input, &left, &output, &space);
        iconv_close(decoder);
        if (converted != 0 || left || output == path) return INVALID;
        *output = 0;
    }
    for (char *p = path; *p; ++p) {
        if (*p == '\\') *p = '/';
        if (*p == ':' || (unsigned char)*p < 32) return UNSAFE;
    }
    if (*path == '/') return UNSAFE;
    char *parts[96], *remaining = path, *part;
    int depth = 0;
    while ((part = strsep(&remaining, "/")) != NULL) {
        if (!*part || !strcmp(part, ".")) continue;
        if (!strcmp(part, "..") || depth == 96) return UNSAFE;
        parts[depth++] = part;
    }
    if (!depth) return type == S_IFDIR ? 0 : UNSAFE;
    int parent = dup(root);
    if (parent < 0) return IO_ERROR;
    int status = 0;
    for (int i = 0; i < depth; ++i) {
        if (i == depth - 1 && type == S_IFREG) {
            if (++created > 20000) { status = LIMIT; break; }
            int fd = openat(parent, parts[i], O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
            if (fd < 0) { status = errno == EEXIST ? DUPLICATE : IO_ERROR; break; }
            status = applyQuarantine(fd) ? copyContents(reader, fd) : IO_ERROR;
            if (close(fd) && !status) status = IO_ERROR;
            break;
        }
        bool fresh = mkdirat(parent, parts[i], 0700) == 0;
        if (!fresh && errno != EEXIST) { status = IO_ERROR; break; }
        if (fresh && ++created > 20000) { status = LIMIT; break; }
        int dir = openat(parent, parts[i], O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        if (dir < 0) { status = UNSAFE; break; }
        close(parent);
        parent = dir;
        if (fresh && !applyQuarantine(dir)) { status = IO_ERROR; break; }
    }
    close(parent);
    return status;
}

static int extract(struct archive *reader, int input, int root) {
    // Require a complete ZIP central directory, not just a readable first entry.
    archive_read_support_format_zip_seekable(reader);
    archive_read_support_format_tar(reader);
    archive_read_support_format_7zip(reader);
    archive_read_support_format_rar(reader);
    archive_read_support_format_rar5(reader);
    archive_read_support_filter_gzip(reader);
    archive_read_support_filter_xz(reader);
    archive_read_support_filter_bzip2(reader);
    if (archive_read_open_fd(reader, input, 65536) != ARCHIVE_OK) return INVALID;
    for (unsigned i = 0;; ++i) {
        struct archive_entry *entry = NULL;
        int step = archive_read_next_header(reader, &entry);
        if (step == ARCHIVE_EOF) return created && archive_read_close(reader) == ARCHIVE_OK ? 0 : INVALID;
        if (step != ARCHIVE_OK || !entry) return INVALID;
        if (i >= 20000) return LIMIT;
        int status = extractEntry(reader, entry, root);
        if (status) return status;
    }
}

int main(int argc, char **argv) {
    if (argc != 3) return INVALID;
    setlocale(LC_CTYPE, "en_US.UTF-8");
    int input = open(argv[1], O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
    struct stat info;
    if (input < 0 || fstat(input, &info) || !S_ISREG(info.st_mode)) return IO_ERROR;
    quarantineLength = fgetxattr(input, "com.apple.quarantine", quarantine, sizeof(quarantine), 0, 0);
    if (quarantineLength < 0 && errno != ENOATTR && errno != ENOTSUP) return IO_ERROR;
    if (mkdir(argv[2], 0700)) return IO_ERROR;
    int root = open(argv[2], O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (root < 0 || !applyQuarantine(root)) return IO_ERROR;
    struct archive *reader = archive_read_new();
    if (!reader) return INVALID;
    int result = extract(reader, input, root);
    archive_read_free(reader);
    close(root);
    close(input);
    return result;
}
