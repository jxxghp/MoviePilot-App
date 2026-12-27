#include <bluray.h>
#include <filesystem.h>

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define DISC_BLOCK_BYTES 2048

/** 使用已授权的目录描述符逐层只读打开，拒绝上级目录、绝对路径和链接。 */
static int open_relative(int root, const char *path, int flags) {
    int fd = openat(root, ".", O_RDONLY | O_CLOEXEC | O_DIRECTORY);
    if (fd < 0 || !path || !*path) {
        return fd;
    }
    const char *segment = path;
    for (;;) {
        const size_t length = strcspn(segment, "/");
        if (length == 0 || length >= 256 ||
            (length == 1 && segment[0] == '.') ||
            (length == 2 && segment[0] == '.' && segment[1] == '.')) {
            close(fd);
            return -1;
        }
        char name[256];
        memcpy(name, segment, length);
        name[length] = 0;
        const int last = !segment[length];
        int next = openat(fd, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK |
                                     (last ? flags : O_DIRECTORY));
        close(fd);
        if (next < 0 || last) {
            return next;
        }
        fd = next;
        segment += length + 1;
    }
}

/** 由 libbluray 回收单个盘内文件的描述符。 */
static void close_file(BD_FILE_H *file) {
    close(*(int *)file->internal);
    free(file);
}

/** 按 libbluray 请求移动读取位置。 */
static int64_t seek_file(BD_FILE_H *file, int64_t offset, int32_t whence) {
    return lseek(*(int *)file->internal, offset, whence);
}

/** 返回当前盘内文件的读取位置。 */
static int64_t tell_file(BD_FILE_H *file) {
    return seek_file(file, 0, SEEK_CUR);
}

/** 读取一个普通盘内文件，处理被信号中断的系统调用。 */
static int64_t read_file(BD_FILE_H *file, uint8_t *buffer, int64_t length) {
    if (length < 0 || (uint64_t)length > SIZE_MAX) {
        return -1;
    }
    ssize_t read_bytes;
    do {
        read_bytes = read(*(int *)file->internal, buffer, (size_t)length);
    } while (read_bytes < 0 && errno == EINTR);
    return read_bytes;
}

/** 将普通文件的只读描述符交给 libbluray。 */
static BD_FILE_H *open_file(void *source, const char *path) {
    int fd = open_relative(*(int *)source, path, 0);
    struct stat status;
    if (fd < 0) {
        return NULL;
    }
    if (fstat(fd, &status) < 0 || !S_ISREG(status.st_mode)) {
        close(fd);
        return NULL;
    }
    BD_FILE_H *file = calloc(1, sizeof(*file) + sizeof(fd));
    if (!file) {
        close(fd);
        return NULL;
    }
    file->internal = file + 1;
    *(int *)file->internal = fd;
    file->close = close_file;
    file->seek = seek_file;
    file->tell = tell_file;
    file->read = read_file;
    return file;
}

/** 回收目录迭代器及其描述符。 */
static void close_dir(BD_DIR_H *dir) {
    closedir(dir->internal);
    free(dir);
}

/** 按 libbluray 的约定逐项枚举目录。 */
static int read_dir(BD_DIR_H *dir, BD_DIRENT *entry) {
    errno = 0;
    const struct dirent *node = readdir(dir->internal);
    if (!node) {
        return errno ? -1 : 1;
    }
    size_t length = strlen(node->d_name);
    if (length >= sizeof(entry->d_name)) {
        return -1;
    }
    memcpy(entry->d_name, node->d_name, length + 1);
    return 0;
}

/** 枚举相对于授权根目录的路径。 */
static BD_DIR_H *open_dir(void *source, const char *path) {
    int fd = open_relative(*(int *)source, path, O_DIRECTORY);
    if (fd < 0) {
        return NULL;
    }
    DIR *directory = fdopendir(fd);
    if (!directory) {
        close(fd);
        return NULL;
    }
    BD_DIR_H *dir = calloc(1, sizeof(*dir));
    if (!dir) {
        closedir(directory);
        return NULL;
    }
    dir->internal = directory;
    dir->close = close_dir;
    dir->read = read_dir;
    return dir;
}

/** 通过用户授权的 ISO 描述符读取完整 UDF 块。 */
static int read_blocks(void *source, void *buffer, int block, int count) {
    if (block < 0 || count <= 0 || count > INT32_MAX / DISC_BLOCK_BYTES) {
        return -1;
    }
    size_t length = (size_t)count * DISC_BLOCK_BYTES;
    size_t copied = 0;
    int64_t offset = (int64_t)block * DISC_BLOCK_BYTES;
    while (copied < length) {
        ssize_t size = pread(*(int *)source, (uint8_t *)buffer + copied,
                             length - copied, offset + (int64_t)copied);
        if (size < 0 && errno == EINTR) {
            continue;
        }
        if (size <= 0) {
            break;
        }
        copied += (size_t)size;
    }
    return copied ? (int)(copied / DISC_BLOCK_BYTES) : -1;
}

/** 为原生后台任务保留系统文件选择器的描述符。 */
int mp_bluray_dup_fd(int fd, int is_directory) {
    struct stat status;
    if (fd < 0 || fstat(fd, &status) < 0 ||
        (is_directory ? !S_ISDIR(status.st_mode) : !S_ISREG(status.st_mode))) {
        return -1;
    }
    return fcntl(fd, F_DUPFD_CLOEXEC, 0);
}

/** 本地和远端镜像共用盘型与保护状态检查。 */
static BLURAY *check_disc(BLURAY *disc, int opened, int *error) {
    const BLURAY_DISC_INFO *info = opened ? bd_get_disc_info(disc) : NULL;
    if (info && info->bluray_detected) {
        if (!info->aacs_detected && !info->bdplus_detected) {
            *error = 0;
            return disc;
        }
        *error = 2;
    }
    bd_close(disc);
    return NULL;
}

/** 打开授权来源并检查盘型。受保护的光盘交给上层显示明确提示。 */
BLURAY *mp_bluray_open(int *fd, int is_directory, int *error) {
    *error = 1;
    BLURAY *disc = bd_init();
    if (!disc) {
        return NULL;
    }
    int opened = is_directory ? bd_open_files(disc, fd, open_dir, open_file)
                              : bd_open_stream(disc, fd, read_blocks);
    return check_disc(disc, opened, error);
}

/** 仅通过调用方提供的有界区间回调读取网络镜像，不持有远端地址或请求头。 */
BLURAY *mp_bluray_open_remote(void *source, int (*reader)(void *, void *, int, int), int *error) {
    *error = 1;
    BLURAY *disc = bd_init();
    if (!disc) return NULL;
    return check_disc(disc, bd_open_stream(disc, source, reader), error);
}

/** 填充已解析的列表编号、时长和章节起点，Rust 无需依赖 C 结构体布局。 */
int mp_bluray_title(BLURAY *disc, unsigned index, uint32_t *playlist,
                   uint64_t *duration_ms, uint64_t *chapters_ms, unsigned max_chapters) {
    BLURAY_TITLE_INFO *title = bd_get_title_info(disc, index, 0);
    if (!title) {
        return -1;
    }
    if (!title->clip_count || !title->duration || title->chapter_count > max_chapters) {
        bd_free_title_info(title);
        return -1;
    }
    *playlist = title->playlist;
    *duration_ms = title->duration / 90u;
    for (unsigned i = 0; i < title->chapter_count; ++i) {
        chapters_ms[i] = title->chapters[i].start / 90u;
    }
    int count = (int)title->chapter_count;
    bd_free_title_info(title);
    return count;
}

/** 枚举可选播放列表，过滤同一片段范围重复出现的标题。 */
unsigned mp_bluray_list_titles(BLURAY *disc) {
    return bd_get_titles(disc, TITLES_FILTER_DUP_TITLE, 0);
}

#include "disc_menu.h"
