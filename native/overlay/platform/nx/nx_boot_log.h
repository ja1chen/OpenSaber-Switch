// SPDX-License-Identifier: MIT
// Guard diagnostics only. Not a claim that hardware is stable or crash-proof.
#pragma once

void nx_boot_mark(const char *phase);
void nx_boot_result(const char *phase, unsigned int result);
void nx_boot_value(const char *phase, unsigned long long value);
bool nx_boot_is_open();
void nx_boot_close();
