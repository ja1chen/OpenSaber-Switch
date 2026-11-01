// SPDX-License-Identifier: MIT
// No Godot objects, C++ constructors, service initialization, network or heap-owned buffers.
#include "nx_boot_log.h"
#include <atomic>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>
#include <sys/stat.h>

#ifndef NX_BOOT_LOG_PATH
#define NX_BOOT_LOG_PATH "sdmc:/OpenSaber/launch.log"
#endif

extern unsigned long long nx_boot_ticks();
// atomic_flag is always lock-free and constant-initialized. Never wait in a fatal.
static std::atomic_flag boot_guard = ATOMIC_FLAG_INIT;
static int boot_fd = -1;
static bool open_attempted = false;
static bool closed = false;

static void write_record(const char *phase, int kind, unsigned long long value) {
	if (boot_guard.test_and_set(std::memory_order_acquire)) { return; }
	const int saved_errno = errno;
	if (closed) { errno = saved_errno; boot_guard.clear(std::memory_order_release); return; }
	if (!open_attempted) {
		open_attempted = true;
		// First use is in main, after the existing libnx startup has returned.
		// If that mount or this open failed, do not initialize/reconfigure anything.
		(void)mkdir("sdmc:/OpenSaber", 0777);
		boot_fd = open(NX_BOOT_LOG_PATH, O_WRONLY | O_CREAT | O_TRUNC, 0644);
	}
	if (boot_fd >= 0) {
		char line[256];
		const int length = kind == 1
				? snprintf(line, sizeof(line), "NX_PROBE_GUARD v=0.2.1 tick=%llu phase=%.96s result=0x%08x\n", nx_boot_ticks(), phase, (unsigned int)value)
				: kind == 2
				? snprintf(line, sizeof(line), "NX_PROBE_GUARD v=0.2.1 tick=%llu phase=%.96s value=%llu\n", nx_boot_ticks(), phase, value)
				: snprintf(line, sizeof(line), "NX_PROBE_GUARD v=0.2.1 tick=%llu phase=%.96s\n", nx_boot_ticks(), phase);
		const size_t wanted = length > 0 ? (size_t)(length < (int)sizeof(line) ? length : sizeof(line) - 1) : 0;
		size_t written = 0;
		unsigned int interrupted = 0;
		while (written < wanted) {
			const ssize_t n = write(boot_fd, line + written, wanted - written);
			if (n > 0) { written += (size_t)n; continue; }
			if (n < 0 && errno == EINTR && ++interrupted < 3) { continue; }
			break;
		}
		// Finite startup checkpoints only, not a per-frame logging loop.
		// A successful fsync is not a guarantee against device/power failure.
		(void)fsync(boot_fd);
	}
	errno = saved_errno;
	boot_guard.clear(std::memory_order_release);
}

void nx_boot_mark(const char *phase) { write_record(phase, 0, 0); }
void nx_boot_result(const char *phase, unsigned int result) { write_record(phase, 1, result); }
void nx_boot_value(const char *phase, unsigned long long value) { write_record(phase, 2, value); }
bool nx_boot_is_open() {
	if (boot_guard.test_and_set(std::memory_order_acquire)) { return false; }
	const bool result = boot_fd >= 0 && !closed;
	boot_guard.clear(std::memory_order_release);
	return result;
}
void nx_boot_close() {
	if (boot_guard.test_and_set(std::memory_order_acquire)) { return; }
	const int saved_errno = errno;
	closed = true;
	if (boot_fd >= 0) { (void)fsync(boot_fd); (void)close(boot_fd); boot_fd = -1; }
	errno = saved_errno;
	boot_guard.clear(std::memory_order_release);
}
