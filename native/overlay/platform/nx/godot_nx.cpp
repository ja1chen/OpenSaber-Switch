/**************************************************************************/
/*  godot_nx.cpp                                                          */
/**************************************************************************/
/*                         This file is part of:                          */
/*                             GODOT ENGINE                               */
/*                        https://godotengine.org                         */
/**************************************************************************/
/* Copyright (c) 2014-present Godot Engine contributors (see AUTHORS.md). */
/* Copyright (c) 2007-2014 Juan Linietsky, Ariel Manzur.                  */
/*                                                                        */
/* Permission is hereby granted, free of charge, to any person obtaining  */
/* a copy of this software and associated documentation files (the        */
/* "Software"), to deal in the Software without restriction, including    */
/* without limitation the rights to use, copy, modify, merge, publish,    */
/* distribute, sublicense, and/or sell copies of the Software, and to     */
/* permit persons to whom the Software is furnished to do so, subject to  */
/* the following conditions:                                              */
/*                                                                        */
/* The above copyright notice and this permission notice shall be         */
/* included in all copies or substantial portions of the Software.        */
/*                                                                        */
/* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,        */
/* EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF     */
/* MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. */
/* IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY   */
/* CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,   */
/* TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE      */
/* SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.                 */
/**************************************************************************/

#include "main/main.h"
#include "os_nx.h"
#include "nx_boot_log.h"
#include "nx_launch_guard.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static bool romfs_mounted = false;

static const char *NX_LOG_PATH = "sdmc:/switch/godot_nx.log";

// Horizon puts no console behind stdout, so in a build without nxlink every
// print is discarded. What Godot writes before its own user:// logger exists is
// the only record a failed start leaves, so it goes to the SD card instead.
static void nx_redirect_stdio() {
	if (freopen(NX_LOG_PATH, "w", stdout) == nullptr) {
		return;
	}
	setvbuf(stdout, nullptr, _IOLBF, 0);
	dup2(fileno(stdout), STDERR_FILENO);
}

// These kernel values describe the process budget/backed allocation, not malloc
// live/free space. A failed query must not turn the initialized zero into data.
static void nx_print_environment() {
	u64 total = 0;
	u64 used = 0;
	const Result total_rc = svcGetInfo(&total, InfoType_TotalMemorySize, CUR_PROCESS_HANDLE, 0);
	const Result used_rc = svcGetInfo(&used, InfoType_UsedMemorySize, CUR_PROCESS_HANDLE, 0);
	printf("NX: applet type %d; process_total_query_rc=0x%08x process_used_query_rc=0x%08x.\n",
			(int)appletGetAppletType(), total_rc, used_rc);
	if (R_SUCCEEDED(total_rc)) {
		printf("NX: process_total_memory_bytes=%llu (%llu MiB floor).\n", (unsigned long long)total, (unsigned long long)(total >> 20));
	}
	if (R_SUCCEEDED(used_rc)) {
		printf("NX: process_used_memory_bytes=%llu (%llu MiB floor); NOT malloc live/free.\n", (unsigned long long)used, (unsigned long long)(used >> 20));
	}
}

static void nx_services_init() {
#ifndef NXLINK_ENABLED
	nx_redirect_stdio();
#endif
	nx_boot_mark("SOCKET_INIT_BEGIN");
	nx_boot_result("SOCKET_INIT_END", socketInitializeDefault());
#ifdef NXLINK_ENABLED
	nxlinkStdio();
#endif

#ifdef NX_MESA_BUILD_ID
	// App-private caches and explicit native backend; no console configuration.
	setenv("MESA_SWITCH_GL_DRIVER", "nvc0", 1);
	setenv("MESA_SHADER_CACHE_DIR", "sdmc:/switch/OpenSaber/Cache/mesa26", 1);
	setenv("MESA_SHADER_CACHE_MAX_SIZE", "128M", 1);
	printf("NX_MESA26_BUILD=%s backend=nvc0 cache=sdmc:/switch/OpenSaber/Cache/mesa26\n", NX_MESA_BUILD_ID);
#endif
	nx_print_environment();

	nx_boot_mark("ROMFS_INIT_BEGIN");
	Result rc = romfsInit();
	nx_boot_result("ROMFS_INIT_END", rc);
	romfs_mounted = R_SUCCEEDED(rc);
	if (!romfs_mounted) {
		printf("NX: romfsInit() failed (0x%08x), romfs:/game.pck will not be available.\n", rc);
		fflush(stdout);
	}

	nx_boot_mark("SET_INIT_BEGIN");
	nx_boot_result("SET_INIT_END", setInitialize());
	nx_boot_mark("CSRNG_INIT_BEGIN");
	nx_boot_result("CSRNG_INIT_END", csrngInitialize());
}

static void nx_services_exit() {
	csrngExit();
	setExit();
	if (romfs_mounted) {
		romfsExit();
	}
	socketExit();
}

static bool romfs_has_game_pck() {
	FILE *f = fopen("romfs:/game.pck", "rb");
	if (!f) {
		return false;
	}
	fclose(f);
	return true;
}

int main(int argc, char *argv[]) {
	// libnx's existing pre-main initialization has already run. Do not create
	// console/framebuffer or initialize extra services just to reject this mode.
	if (!nx_probe_check_launch_mode()) {
		nx_boot_mark("BLOCKED_NORMAL_RETURN_NO_GODOT");
		nx_boot_close();
		return EXIT_SUCCESS; // Intentional normal loader return, NOT a probe pass.
	}
	nx_boot_mark("NATIVE_STARTUP_FIX_1");
	nx_services_init();
	nx_boot_mark("EXTRA_SERVICES_RETURNED");

	const char *execpath = (argc > 0 && argv[0]) ? argv[0] : "sdmc:/switch/godot.nro";
	const int arg_count = argc > 0 ? argc - 1 : 0;

	static char main_pack_flag[] = "--main-pack";
	static char main_pack_path[] = "romfs:/game.pck";

	char **args = arg_count > 0 ? &argv[1] : nullptr;
	int args_count = arg_count;
	char **romfs_args = nullptr;

	if (romfs_mounted && romfs_has_game_pck()) {
		romfs_args = (char **)malloc(sizeof(char *) * (arg_count + 2));
		if (romfs_args) {
			romfs_args[0] = main_pack_flag;
			romfs_args[1] = main_pack_path;
			for (int i = 0; i < arg_count; i++) {
				romfs_args[i + 2] = argv[i + 1];
			}
			args = romfs_args;
			args_count = arg_count + 2;
		}
	}

	nx_boot_mark("OS_CONSTRUCT_BEGIN");
	OS_NX os(execpath);
	nx_boot_mark("OS_CONSTRUCT_END");

	nx_boot_mark("MAIN_SETUP_BEGIN");
	Error err = Main::setup(execpath, args_count, args);
	nx_boot_result("MAIN_SETUP_END_GODOT_ERROR", (unsigned int)err);
	if (err != OK) {
		free(romfs_args);
		nx_services_exit();
		nx_boot_close();
		return err == ERR_HELP ? EXIT_SUCCESS : 255;
	}

	nx_boot_mark("MAIN_START_BEGIN");
	const int start_result = Main::start();
	nx_boot_result("MAIN_START_END", (unsigned int)start_result);
	if (start_result == EXIT_SUCCESS) {
		os.set_exit_code(EXIT_SUCCESS);
		os.run();
	} else {
		os.set_exit_code(EXIT_FAILURE);
	}

	nx_boot_mark("MAIN_CLEANUP_BEGIN");
	Main::cleanup();
	nx_boot_mark("MAIN_CLEANUP_END");

	const int exit_code = os.get_exit_code();

	free(romfs_args);
	nx_services_exit();

	nx_boot_result("MAIN_RETURN", (unsigned int)exit_code);
	nx_boot_close();
	return exit_code;
}
