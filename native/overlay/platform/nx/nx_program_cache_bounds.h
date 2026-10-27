// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
// FileAccess-compatible reader; validate before allocating GL programs or blobs.
template <class Reader>
inline bool nx_program_cache_bounds(Reader *f, int variant_count) {
	// Validate the entire record before allocating GL objects or binary buffers.
	const uint64_t file_size = f->get_length();
	if (file_size < 12 || file_size > 32 * 1024 * 1024) { return false; }
	f->seek(0);
	if (f->get_32() != 0x43534c47 || f->get_32() != 3) { return false; }
	if (f->get_32() != (uint32_t)variant_count) { return false; }
	uint32_t total = 0;
	for (int i = 0; i < variant_count; ++i) {
		if (file_size - f->get_position() < 4) { return false; }
		const uint32_t count = f->get_32();
		if (count > 1024 || total + count > 4096) { return false; }
		total += count;
		for (uint32_t j = 0; j < count; ++j) {
			if (file_size - f->get_position() < 12) { return false; }
			f->get_64();
			const uint32_t bytes = f->get_32();
			if (bytes == 0) { continue; }
			if (bytes > 16 * 1024 * 1024 || file_size - f->get_position() < 4ULL + bytes) { return false; }
			f->seek(f->get_position() + 4 + bytes);
		}
	}
	if (f->get_position() != file_size) { return false; }
	f->seek(0);
	return true;
}
