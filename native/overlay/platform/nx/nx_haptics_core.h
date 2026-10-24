// SPDX-License-Identifier: MIT
// Session-only haptic pulse lifecycle, independent of Godot/libnx for host tests.
#ifndef NX_HAPTICS_CORE_H
#define NX_HAPTICS_CORE_H
#include <cmath>
#include <cstdint>
#include <limits>
namespace NXHapticsCore {
constexpr uint64_t MAX_DURATION_MS = 250;
constexpr uint64_t STOP_RETRY_MS = 50;
enum class Side { LEFT, RIGHT };
enum class Style { JOY_DUAL, JOY_LEFT, JOY_RIGHT };
struct Target {
 int npad_id = -1;
 Side side = Side::LEFT;
 Style style = Style::JOY_DUAL;
 uint64_t generation = 0;
 bool operator==(const Target &other) const {
  return npad_id == other.npad_id && side == other.side && style == other.style && generation == other.generation;
 }
};
class Driver {
public:
 virtual ~Driver() = default;
 virtual bool connected(const Target &) = 0;
 virtual uint32_t initialize(const Target &, uint32_t &handle) = 0;
 virtual uint32_t send(uint32_t handle, float intensity) = 0;
};
struct Channel {
 Target target;
 uint32_t handle = 0;
 bool occupied = false;
 bool active = false;
 bool stopping = false;
 uint64_t deadline_ms = 0;
 uint64_t retry_at_ms = 0;
};
class Manager {
 Driver &driver;
 Channel channels[18];
 uint64_t now_ms = 0;
 uint32_t last_result = 0;
 uint32_t last_failure_result = 0;
 uint64_t stop_failures = 0;
 static int index(int id, Side side) {
  const int pad = id == 32 ? 8 : id;
  if (pad < 0 || pad > 8 || (id == 8)) return -1;
  return pad * 2 + (side == Side::RIGHT ? 1 : 0);
 }
 void advance(uint64_t now) { if (now > now_ms) now_ms = now; }
 void stop_channel(Channel &channel) {
  if (!channel.occupied) return;
  channel.active = false;
  channel.stopping = true;
  if (now_ms < channel.retry_at_ms) return;
  last_result = driver.send(channel.handle, 0.0f);
  if (last_result == 0) channel = Channel();
  else {
   ++stop_failures;
   last_failure_result = last_result;
   channel.retry_at_ms = now_ms > UINT64_MAX - STOP_RETRY_MS ? UINT64_MAX : now_ms + STOP_RETRY_MS;
  }
 }
public:
 explicit Manager(Driver &p_driver) : driver(p_driver) {}
 Manager(const Manager &) = delete;
 Manager &operator=(const Manager &) = delete;
 bool request(const Target &target, float intensity, double duration_seconds, uint64_t now) {
  advance(now);
  const int i = index(target.npad_id, target.side);
  if (i < 0) return false;
  Channel &channel = channels[i];
  if (!std::isfinite(intensity) || !std::isfinite(duration_seconds)) { stop_channel(channel); return false; }
  if (intensity <= 0.0f || duration_seconds <= 0.0) { stop_channel(channel); return !channel.occupied; }
  if (!driver.connected(target)) { stop_channel(channel); return false; }
  if (channel.occupied && (!(channel.target == target) || channel.stopping)) stop_channel(channel);
  if (channel.stopping) return false; // A failed zero send cannot be covered by a new pulse.
  if (!channel.occupied) {
   uint32_t handle = 0;
   last_result = driver.initialize(target, handle);
   if (last_result != 0) { last_failure_result = last_result; return false; }
   channel.target = target;
   channel.handle = handle;
   channel.occupied = true;
  }
  const double duration_ms = duration_seconds >= 0.25 ? MAX_DURATION_MS : std::ceil(duration_seconds * 1000.0);
  const uint64_t duration = static_cast<uint64_t>(duration_ms < 1.0 ? 1.0 : duration_ms);
  channel.deadline_ms = now_ms > UINT64_MAX - duration ? UINT64_MAX : now_ms + duration;
  channel.retry_at_ms = 0;
  last_result = driver.send(channel.handle, intensity > 1.0f ? 1.0f : intensity);
  channel.active = last_result == 0;
  if (!channel.active) { last_failure_result = last_result; stop_channel(channel); } // A failed IPC send may have an uncertain device outcome.
  return channel.active;
 }
 void tick(uint64_t now) {
  advance(now);
  for (Channel &channel : channels) {
   if (channel.occupied && (channel.stopping || now_ms >= channel.deadline_ms || !driver.connected(channel.target))) stop_channel(channel);
  }
 }
 void stop_side(Side side, uint64_t now) {
  advance(now);
  for (Channel &channel : channels) if (channel.occupied && channel.target.side == side) stop_channel(channel);
 }
 void stop_all(uint64_t now) {
  advance(now);
  for (Channel &channel : channels) stop_channel(channel);
 }
 void invalidate(const Target &target, uint64_t now) {
  advance(now);
  const int i = index(target.npad_id, target.side);
  if (i >= 0 && channels[i].occupied && channels[i].target == target) stop_channel(channels[i]);
 }
 bool active(const Target &target, uint64_t now) const {
  const int i = index(target.npad_id, target.side);
  return i >= 0 && channels[i].occupied && channels[i].active && channels[i].target == target && now < channels[i].deadline_ms;
 }
 const Channel &channel(int i) const { return channels[i]; }
 uint32_t result() const { return last_result; }
 uint32_t failure_result() const { return last_failure_result; }
 uint64_t failed_stops() const { return stop_failures; }
};
} // namespace NXHapticsCore
#endif
