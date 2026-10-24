// SPDX-License-Identifier: MIT
#include "nx_launch_guard.h"
#include "nx_boot_log.h"
#include "switch_wrapper.h"

static_assert(AppletType_Application == 0, "Re-review allowlist when libnx changes");
unsigned long long nx_boot_ticks() { return (unsigned long long)armGetSystemTick(); }

bool nx_probe_check_launch_mode() {
	const int type = (int)appletGetAppletType();
	nx_boot_mark("MAIN_ENTER_EXISTING_LIBNX_STARTUP_RETURNED");
	nx_boot_result("APPLET_TYPE_RAW_U32", (unsigned int)type);
	switch (type) {
		case AppletType_Application: nx_boot_mark("MODE_APPLICATION"); break;
		case AppletType_SystemApplet: nx_boot_mark("MODE_SYSTEM_APPLET"); break;
		case AppletType_LibraryApplet: nx_boot_mark("MODE_LIBRARY_APPLET"); break;
		case AppletType_OverlayApplet: nx_boot_mark("MODE_OVERLAY_APPLET"); break;
		case AppletType_SystemApplication: nx_boot_mark("MODE_SYSTEM_APPLICATION"); break;
		default: nx_boot_mark("MODE_OTHER_UNSUPPORTED"); break;
	}
	u64 total = 0;
	u64 used = 0;
	const Result total_rc = svcGetInfo(&total, InfoType_TotalMemorySize, CUR_PROCESS_HANDLE, 0);
	const Result used_rc = svcGetInfo(&used, InfoType_UsedMemorySize, CUR_PROCESS_HANDLE, 0);
	nx_boot_result("PROCESS_TOTAL_MEMORY_QUERY", total_rc);
	if (R_SUCCEEDED(total_rc)) { nx_boot_value("PROCESS_TOTAL_MEMORY_BYTES", total); }
	nx_boot_result("PROCESS_USED_MEMORY_QUERY", used_rc);
	if (R_SUCCEEDED(used_rc)) { nx_boot_value("PROCESS_USED_MEMORY_BYTES_NOT_MALLOC_LIVE", used); }
	const bool allowed = nx_probe_mode_allowed(type);
	nx_boot_mark(allowed ? "ALLOW_APPLICATION_STARTUP_NOT_HARDWARE_PASS" : "BLOCK_UNSUPPORTED_MODE_USE_APPLICATION_HBMENU");
	return allowed;
}
