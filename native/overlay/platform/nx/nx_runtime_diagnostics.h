// SPDX-License-Identifier: MIT
#pragma once
#include <atomic>
#include <cstdint>
#include "switch_wrapper.h"
#include "nx_boot_log.h"
#ifdef NX_MESA_BUILD_ID
extern "C" uint64_t opensaber_mesa26_stat(unsigned index);
#endif

struct NXTimedCounters {
 std::atomic<uint64_t> count{0}, ticks{0}, maximum{0};
 void record(uint64_t value) {
  count.fetch_add(1,std::memory_order_relaxed); ticks.fetch_add(value,std::memory_order_relaxed);
  uint64_t old=maximum.load(std::memory_order_relaxed);
  while(old<value && !maximum.compare_exchange_weak(old,value,std::memory_order_relaxed)) {}
 }
};
struct NXTimedScope {
 NXTimedCounters &counter; uint64_t started;
 explicit NXTimedScope(NXTimedCounters &c):counter(c),started(armGetSystemTick()) {}
 ~NXTimedScope(){counter.record(armGetSystemTick()-started);}
};
struct NXRuntimeDiagnostics {
 NXTimedCounters vertex, fragment, link, specialization, audio_fill;
 NXTimedCounters motion_read, iteration, physics, scripts, render_sync, render_draw, swap, poll_to_swap;
 std::atomic<uint64_t> last_motion_tick{0};
 std::atomic<uint64_t> binary_loads{0}, binary_failures{0};
 std::atomic<uint64_t> late_fills{0}, empty_edges{0}, rejected_buffers{0}, voice_drops{0};
 std::atomic<uint32_t> mix_rate{0}, buffer_frames{0};
};
inline NXRuntimeDiagnostics nx_diagnostics;
inline uint64_t nx_ticks_us(uint64_t t){return t*1000000/armGetSystemTickFreq();}
inline void nx_report_shader_diagnostics(){
 nx_boot_value("SHADER_BINARY_LOADS",nx_diagnostics.binary_loads.load());
 nx_boot_value("SHADER_BINARY_FAILURES",nx_diagnostics.binary_failures.load());
#ifdef NX_MESA_BUILD_ID
 nx_boot_value("MESA26_NVC0_CALLS",opensaber_mesa26_stat(0));
 nx_boot_value("MESA26_NVC0_HITS",opensaber_mesa26_stat(1));
 nx_boot_value("MESA26_NVC0_COMPILE_US",opensaber_mesa26_stat(2)/1000);
 nx_boot_value("MESA26_NVC0_SO_CALLS",opensaber_mesa26_stat(3));
 nx_boot_value("MESA26_NVC0_SO_HITS",opensaber_mesa26_stat(4));
 nx_boot_value("MESA26_NVC0_SO_COMPILE_US",opensaber_mesa26_stat(5)/1000);
#endif
 nx_boot_value("SHADER_VERTEX_COUNT",nx_diagnostics.vertex.count.load());
 nx_boot_value("SHADER_VERTEX_TOTAL_US",nx_ticks_us(nx_diagnostics.vertex.ticks.load()));
 nx_boot_value("SHADER_VERTEX_MAX_US",nx_ticks_us(nx_diagnostics.vertex.maximum.load()));
 nx_boot_value("SHADER_FRAGMENT_COUNT",nx_diagnostics.fragment.count.load());
 nx_boot_value("SHADER_FRAGMENT_TOTAL_US",nx_ticks_us(nx_diagnostics.fragment.ticks.load()));
 nx_boot_value("SHADER_LINK_COUNT",nx_diagnostics.link.count.load());
 nx_boot_value("SHADER_LINK_TOTAL_US",nx_ticks_us(nx_diagnostics.link.ticks.load()));
 nx_boot_value("SHADER_SPECIALIZATION_COUNT",nx_diagnostics.specialization.count.load());
 nx_boot_value("SHADER_SPECIALIZATION_TOTAL_US",nx_ticks_us(nx_diagnostics.specialization.ticks.load()));
}
