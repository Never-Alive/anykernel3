// SPDX-License-Identifier: GPL-2.0
/*
 * Minimal /init wrapper for running ACK 6.12 on a 5.4-based ROM:
 * 1. Comments out ro.bpf.kver_override= in ROM prop files so Android's
 *    bpfloader uses the real 6.12 kernel version instead of 5.4.
 * 2. Triggers /sys/kernel/boot_wlan/boot_wlan once cnss-daemon is running
 *    so wlan0 initializes before WifiService restores Wi-Fi state.
 * Execs /init.android as PID 1 immediately.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <sys/wait.h>
#include <sys/xattr.h>
#include <unistd.h>

static int se_dir = -1;

#define NLABELS 12
static const char *const prop_targets[NLABELS] = {
	"/system/build.prop",
	"/system/etc/prop.default",
	"/system_ext/etc/build.prop",
	"/product/etc/build.prop",
	"/odm/etc/build.prop",
	"/system_dlkm/etc/build.prop",
	"/system/etc/build.prop",
	"/system/etc/default.prop",
	"/vendor/build.prop",
	"/vendor/default.prop",
	"/vendor_dlkm/etc/build.prop",
	"/system/etc/ramdisk/build.prop",
};
static const char *const shim_paths[NLABELS] = {
	"/dev/.shims/build.prop",
	"/dev/.shims/prop.default",
	"/dev/.shims/system_ext_build.prop",
	"/dev/.shims/product_build.prop",
	"/dev/.shims/odm_build.prop",
	"/dev/.shims/system_dlkm_build.prop",
	"/dev/.shims/system_etc_build.prop",
	"/dev/.shims/system_etc_default.prop",
	"/dev/.shims/vendor_build.prop",
	"/dev/.shims/vendor_default.prop",
	"/dev/.shims/vendor_dlkm_build.prop",
	"/dev/.shims/system_ramdisk_build.prop",
};
static const char *const shim_labels[NLABELS] = {
	"u:object_r:system_file:s0",
	"u:object_r:system_file:s0",
	"u:object_r:system_file:s0",
	"u:object_r:system_file:s0",
	"u:object_r:vendor_configs_file:s0",
	"u:object_r:system_file:s0",
	"u:object_r:system_file:s0",
	"u:object_r:system_file:s0",
	"u:object_r:vendor_configs_file:s0",
	"u:object_r:vendor_configs_file:s0",
	"u:object_r:vendor_configs_file:s0",
	"u:object_r:system_file:s0",
};

static void prelabel_shims(int wfd)
{
	int i, ok = 0;

	for (i = 0; i < NLABELS; i++) {
		if (access(shim_paths[i], F_OK))
			continue;
		if (!setxattr(shim_paths[i], "security.selinux", shim_labels[i],
			      strlen(shim_labels[i]) + 1, 0))
			ok++;
	}
	if (ok > 0)
		dprintf(wfd, "<6>init-shim: prelabelled %d prop shims\n", ok);
}

static void label_shims(int wfd)
{
	char cur[128], enf[2];
	int i, n, ok = 0, total = 0;
	int efd;

	for (i = 0; i < NLABELS; i++) {
		if (!access(shim_paths[i], F_OK))
			total++;
	}
	if (total == 0 || se_dir < 0)
		return;

	for (n = 0; n < 20000; n++) {
		if (!faccessat(se_dir, "class/file", F_OK, 0))
			break;
		usleep(500);
	}
	efd = openat(se_dir, "enforce", O_RDONLY | O_CLOEXEC);

	for (n = 0; n < 4000 && ok < total; n++) {
		if (efd >= 0 && pread(efd, enf, 1, 0) == 1 && enf[0] == '1')
			break;
		for (i = 0, ok = 0; i < NLABELS; i++) {
			ssize_t len;

			if (access(shim_paths[i], F_OK))
				continue;
			setxattr(shim_paths[i], "security.selinux", shim_labels[i],
				 strlen(shim_labels[i]) + 1, 0);
			len = getxattr(shim_paths[i], "security.selinux", cur, sizeof(cur) - 1);
			cur[len > 0 ? len : 0] = 0;
			if (!strcmp(cur, shim_labels[i]))
				ok++;
		}
		if (ok < total)
			usleep(250);
	}
	if (efd >= 0)
		close(efd);
	dprintf(wfd, "<6>init-shim: labelled %d/%d prop shims\n", ok, total);
}

static void patch_bpf_prop(int wfd, const char *target, const char *tmp_path)
{
	static const char kver_ovr[] = "ro.bpf.kver_override=";
	static char buf[131072];
	int in, out, patched = 0;
	ssize_t n;
	char *p;

	in = open(target, O_RDONLY | O_CLOEXEC);
	if (in < 0)
		return;
	n = read(in, buf, sizeof(buf) - 1);
	close(in);
	if (n <= 0)
		return;
	buf[n] = 0;

	p = buf;
	while ((p = strstr(p, kver_ovr)) != NULL) {
		p[0] = '#';
		patched++;
		p += sizeof(kver_ovr) - 1;
	}
	if (!patched)
		return;

	out = open(tmp_path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
	if (out < 0)
		return;
	if (write(out, buf, n) == n && !mount(tmp_path, target, NULL, MS_BIND, NULL))
		dprintf(wfd, "<6>init-shim: bypassed ro.bpf.kver_override on %s\n", target);
	else
		dprintf(wfd, "<3>init-shim: bind %s failed: %d\n", target, errno);
	close(out);
}

static int place_shims(int wfd)
{
	pid_t pid;
	int st;

	if (access("/ls/proc/1/root/vendor/etc", F_OK))
		return 0;
	if (access("/ls/proc/1/root/vendor/etc/fstab.default", F_OK) &&
	    access("/ls/proc/1/root/vendor/etc/fstab.qcom", F_OK) &&
	    access("/ls/proc/1/root/vendor/etc/fstab.lahaina", F_OK))
		return 0;

	pid = fork();
	if (pid == 0) {
		int i;
		int ns = open("/ls/proc/1/ns/mnt", O_RDONLY | O_CLOEXEC);
		int root = open("/ls/proc/1/root", O_RDONLY | O_DIRECTORY | O_CLOEXEC);

		if (ns < 0 || root < 0 || setns(ns, CLONE_NEWNS) || fchdir(root) || chroot(".")) {
			dprintf(wfd, "<3>init-shim: can't enter init's mounts: %d\n", errno);
			_exit(1);
		}

		mkdir("/metadata/haydn612", 0755);
		if (!access("/metadata/haydn612", W_OK) &&
		    !symlink("/metadata/haydn612", "/dev/.shims")) {
			mount(NULL, "/metadata", NULL, MS_REMOUNT | MS_NOATIME | MS_NODEV, NULL);
		} else {
			mkdir("/dev/.shims", 0755);
			mount("tmpfs", "/dev/.shims", "tmpfs", MS_NODEV, "mode=0755");
		}

		for (i = 0; i < NLABELS; i++)
			patch_bpf_prop(wfd, prop_targets[i], shim_paths[i]);

		prelabel_shims(wfd);
		label_shims(wfd);
		_exit(0);
	}
	if (pid < 0)
		return 0;
	waitpid(pid, &st, 0);
	return 1;
}

static int proc_running(const char *name)
{
	DIR *dir;
	struct dirent *ent;
	char path[280], comm[64];
	size_t nlen = strlen(name);

	dir = opendir("/ls/proc");
	if (!dir)
		return 0;
	while ((ent = readdir(dir)) != NULL) {
		int fd;
		ssize_t n;

		if (ent->d_name[0] < '0' || ent->d_name[0] > '9')
			continue;
		snprintf(path, sizeof(path), "/ls/proc/%s/comm", ent->d_name);
		fd = open(path, O_RDONLY | O_CLOEXEC);
		if (fd < 0)
			continue;
		n = read(fd, comm, sizeof(comm) - 1);
		close(fd);
		if (n > 0) {
			comm[n] = 0;
			if (!strncmp(comm, name, nlen) &&
			    (comm[nlen] == '\n' || comm[nlen] == '\0')) {
				closedir(dir);
				return 1;
			}
		}
	}
	closedir(dir);
	return 0;
}

static void trigger_boot_wlan(int wfd)
{
	int i, bfd;

	mkdir("/ls/sys", 0700);
	if (mount("sysfs", "/ls/sys", "sysfs", 0, NULL))
		return;

	/* Wait for cnss-daemon to start (up to 12s), then settle 2s for cold-boot cal */
	for (i = 0; i < 60; i++) {
		if (proc_running("cnss-daemon")) {
			sleep(2);
			break;
		}
		usleep(200000);
	}

	/* Wait up to 5s for /sys/kernel/boot_wlan/boot_wlan to appear */
	for (i = 0; i < 25; i++) {
		bfd = open("/ls/sys/kernel/boot_wlan/boot_wlan", O_WRONLY | O_CLOEXEC);
		if (bfd >= 0) {
			if (write(bfd, "1", 1) == 1)
				dprintf(wfd, "<6>init-shim: triggered boot_wlan\n");
			else
				dprintf(wfd, "<3>init-shim: boot_wlan write failed: %d\n", errno);
			close(bfd);
			return;
		}
		usleep(200000);
	}
}

static void saver(void)
{
	int wfd, i;

	unshare(CLONE_NEWNS);
	mount(NULL, "/", NULL, MS_REC | MS_PRIVATE, NULL);
	mkdir("/ls", 0700);
	mkdir("/ls/proc", 0700);
	mount("proc", "/ls/proc", "proc", 0, NULL);
	mkdir("/ls/se", 0700);
	if (!mount("selinuxfs", "/ls/se", "selinuxfs", 0, NULL))
		se_dir = open("/ls/se", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	mknod("/ls/kmsg", S_IFCHR | 0600, makedev(1, 11));
	wfd = open("/ls/kmsg", O_WRONLY | O_CLOEXEC);

	sched_setscheduler(0, SCHED_FIFO, &(struct sched_param){ .sched_priority = 99 });
	for (i = 0; i < 60000; i++) {
		if (place_shims(wfd)) {
			sched_setscheduler(0, SCHED_OTHER, &(struct sched_param){ .sched_priority = 0 });
			trigger_boot_wlan(wfd);
			return;
		}
		usleep(1000);
	}
}

int main(int argc, char **argv)
{
	(void)argc;
	if (fork() == 0) {
		setsid();
		saver();
		_exit(0);
	}
	execv("/init.android", argv);
	return 127;
}
