#include <fcntl.h>
#include <stdio.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <unistd.h>
#include <stdlib.h>

static void ensure_dir(const char *path)
{
	struct stat st;
	if (stat(path, &st) == 0)
		return;
	if (mkdir(path, 0755) < 0) {
		perror(path);
		_exit(1);
	}
}

static void mount_or_die(const char *src, const char *dst, const char *type,
			 unsigned long flags, const void *data)
{
	if (mount(src, dst, type, flags, data) < 0) {
		perror(dst);
		_exit(1);
	}
}

static void mount_maybe(const char *src, const char *dst, const char *type,
			unsigned long flags, const void *data)
{
	if (mount(src, dst, type, flags, data) < 0)
		perror(dst);
}

int main(void)
{
	ensure_dir("/proc");
	ensure_dir("/sys");
	ensure_dir("/dev");
	ensure_dir("/run");

	mount_or_die("proc", "/proc", "proc", MS_NOSUID | MS_NODEV | MS_NOEXEC, NULL);
	mount_or_die("sysfs", "/sys", "sysfs", MS_NOSUID | MS_NODEV | MS_NOEXEC, NULL);
	mount_or_die("devtmpfs", "/dev", "devtmpfs", MS_NOSUID | MS_NODEV, NULL);

	ensure_dir("/dev/pts");
	ensure_dir("/dev/shm");
	mount_maybe("devpts", "/dev/pts", "devpts", MS_NOSUID | MS_NOEXEC,
		    "newinstance,ptmxmode=0666,mode=0620");
	mount_or_die("tmpfs", "/dev/shm", "tmpfs", MS_NOSUID | MS_NODEV, "mode=1777");
	mount_or_die("tmpfs", "/run", "tmpfs", MS_NOSUID | MS_NODEV, "mode=0755");

	puts("distro: starting bash");
	fflush(stdout);
	if (setsid() < 0)
		perror("setsid");
	int fd = open("/dev/console", O_RDWR);
	if (fd >= 0) {
		dup2(fd, 0);
		dup2(fd, 1);
		dup2(fd, 2);
		if (fd > 2)
			close(fd);
		ioctl(0, TIOCSCTTY, 1);
	}
	char *const argv[] = { "/bin/bash", "-l", NULL };
	execv(argv[0], argv);
	perror("/bin/bash");
    system("poweroff");
	return 1;
}
