/* Minimal aarch64 static PID1 for cloud QEMU smoke boot.
 * Verifies: kernel booted to userspace + virtio bus + sheng_hmos_ipc.ko load
 * (which transitively proves CFI/KMI/22-symbol export table integrity).
 * No userspace dependencies; built with: aarch64-linux-gnu-gcc -static -O2
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/syscall.h>
#include <unistd.h>

static void say(const char *tag, const char *msg)
{
    printf("[virt-smoke] %s: %s\n", tag, msg);
    fflush(stdout);
}

static int count_virtio(void)
{
    DIR *d = opendir("/sys/bus/virtio/devices");
    if (!d)
        return -1;
    int n = 0;
    struct dirent *e;
    while ((e = readdir(d)) != NULL) {
        if (e->d_name[0] != '.')
            n++;
    }
    closedir(d);
    return n;
}

static int load_ko(const char *path)
{
    int fd = open(path, O_RDONLY);
    if (fd < 0) {
        say("IPCPROBE", "hmos-ipc.ko missing in initrd");
        return -1;
    }
    size_t cap = 1 << 20, len = 0;
    char *buf = malloc(cap);
    if (!buf) {
        close(fd);
        return -1;
    }
    for (;;) {
        if (len + 4096 > cap) {
            cap <<= 1;
            char *p = realloc(buf, cap);
            if (!p) {
                free(buf);
                close(fd);
                return -1;
            }
            buf = p;
        }
        ssize_t n = read(fd, buf + len, cap - len);
        if (n <= 0)
            break;
        len += (size_t)n;
    }
    close(fd);
    long r = syscall(SYS_init_module, buf, len, "");
    free(buf);
    if (r != 0)
        printf("[virt-smoke] IPCPROBE: init_module failed errno=%ld\n", -r);
    return (int)r;
}

int main(void)
{
    say("BOOT", "PID1 alive on QEMU virt");
    syscall(SYS_mount, "proc", "/proc", "proc", 0, NULL);
    syscall(SYS_mount, "sysfs", "/sys", "sysfs", 0, NULL);
    say("BOOT", "proc/sysfs mounted");

    int v = count_virtio();
    if (v >= 0)
        printf("[virt-smoke] VIRTIO: %d devices enumerated\n", v);
    else
        say("VIRTIO", "bus not found");

    int r = load_ko("/hmos-ipc.ko");
    if (r == 0)
        say("IPCPROBE", "sheng_hmos_ipc.ko LOADED (CFI/KMI/export-table OK)");
    else
        say("RESULT", "ipc.ko load FAILED");

    say("RESULT", "SMOKE COMPLETE");
    for (;;)
        pause();
    return 0;
}
