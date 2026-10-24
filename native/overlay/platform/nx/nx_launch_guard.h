// SPDX-License-Identifier: MIT
#pragma once

// Policy is intentionally narrower than "not LibraryApplet". SystemApplication
// and unknown values have not been established as this probe's supported launch.
constexpr bool nx_probe_mode_allowed(int type) { return type == 0; }
bool nx_probe_check_launch_mode();
