// SPDX-License-Identifier: MIT
#ifndef NX_HAPTICS_H
#define NX_HAPTICS_H
#include "nx_haptics_core.h"
#include "nx_motion_core.h"
#include "core/os/os.h"
#include "switch_wrapper.h"

// Owns only short-lived per-device requests. Never changes the system vibration
// permission, firmware, calibration, player assignment or persistent settings.
class NXHapticsDriver : public NXHapticsCore::Driver {
public:
 bool connected(const NXHapticsCore::Target &target) override {
  if (!serviceIsActive(hidGetServiceSession())) return false;
  const HidNpadIdType id = static_cast<HidNpadIdType>(target.npad_id);
  const uint32_t style = hidGetNpadStyleSet(id);
  HidNpadCommonState state = {};
  size_t count = 0;
  // Reject mixed/prioritized styles instead of guessing a different device.
  if (target.style == NXHapticsCore::Style::JOY_DUAL && style == HidNpadStyleTag_NpadJoyDual) {
   count = hidGetNpadStatesJoyDual(id, &state, 1);
  } else if (target.style == NXHapticsCore::Style::JOY_LEFT && style == HidNpadStyleTag_NpadJoyLeft) {
   count = hidGetNpadStatesJoyLeft(id, &state, 1);
  } else if (target.style == NXHapticsCore::Style::JOY_RIGHT && style == HidNpadStyleTag_NpadJoyRight) {
   count = hidGetNpadStatesJoyRight(id, &state, 1);
  }
  if (!count || !(state.attributes & HidNpadAttribute_IsConnected)) return false;
  if (target.style == NXHapticsCore::Style::JOY_DUAL) return state.attributes & (target.side == NXHapticsCore::Side::LEFT ? HidNpadAttribute_IsLeftConnected : HidNpadAttribute_IsRightConnected);
  return (target.style == NXHapticsCore::Style::JOY_LEFT) == (target.side == NXHapticsCore::Side::LEFT);
 }
 uint32_t initialize(const NXHapticsCore::Target &target, uint32_t &handle) override {
  bool permitted = false;
  Result rc = hidIsVibrationPermitted(&permitted);
  if (R_FAILED(rc)) return rc;
  if (!permitted) return MAKERESULT(Module_Libnx, LibnxError_BadInput);
  const HidNpadStyleTag style = target.style == NXHapticsCore::Style::JOY_DUAL ? HidNpadStyleTag_NpadJoyDual : (target.style == NXHapticsCore::Style::JOY_LEFT ? HidNpadStyleTag_NpadJoyLeft : HidNpadStyleTag_NpadJoyRight);
  const int count = target.style == NXHapticsCore::Style::JOY_DUAL ? 2 : 1;
  HidVibrationDeviceHandle handles[2] = {};
  rc = hidInitializeVibrationDevices(handles, count, static_cast<HidNpadIdType>(target.npad_id), style);
  if (R_FAILED(rc)) return rc;
  const uint32_t position = target.side == NXHapticsCore::Side::LEFT ? HidVibrationDevicePosition_Left : HidVibrationDevicePosition_Right;
  for (int i = 0; i < count; ++i) {
   HidVibrationDeviceInfo info = {};
   rc = hidGetVibrationDeviceInfo(handles[i], &info);
   if (R_FAILED(rc)) return rc;
   if (info.type == HidVibrationDeviceType_LinearResonantActuator && info.position == position) {
    handle = handles[i].type_value;
    return 0;
   }
  }
  return MAKERESULT(Module_Libnx, LibnxError_BadInput);
 }
 uint32_t send(uint32_t handle, float intensity) override {
  if (!serviceIsActive(hidGetServiceSession())) return MAKERESULT(Module_Libnx, LibnxError_NotInitialized);
  HidVibrationDeviceHandle native = {};
  native.type_value = handle;
  // Standard Joy-Con bands. This is not a claim of matching XR's 20 Hz waveform.
  const HidVibrationValue value = { intensity, 160.0f, intensity, 320.0f };
  return hidSendVibrationValue(native, &value);
 }
};

class NXHaptics {
 NXMotionCore::Manager &motion;
 NXHapticsDriver driver;
 NXHapticsCore::Manager manager;
 LibnxMutex mutex = 0;
 LibnxThread worker = {};
 bool worker_started = false;
 bool quitting = false; // Protected by mutex, like every access to manager.
 AppletHookCookie hook = {};
 uint32_t worker_result = 0;
 static uint64_t now_ms() { return armTicksToNs(armGetSystemTick()) / 1000000ULL; }
 static void worker_entry(void *context) {
  NXHaptics *self = static_cast<NXHaptics *>(context);
  for (;;) {
   mutexLock(&self->mutex);
   if (self->quitting) { mutexUnlock(&self->mutex); break; }
   self->manager.tick(now_ms());
   mutexUnlock(&self->mutex);
   svcSleepThread(5000000); // 5 ms watchdog; independent of a stalled render frame.
  }
 }
 static void applet_event(AppletHookType type, void *context) {
  NXHaptics *self = static_cast<NXHaptics *>(context);
  if (type == AppletHookType_OnExitRequest || type == AppletHookType_OnResume ||
    (type == AppletHookType_OnFocusState && appletGetFocusState() != AppletFocusState_InFocus)) self->stop(-1);
 }
 bool ensure_worker() { // Main thread only. Refuse a nonzero pulse without watchdog.
  if (worker_started) return true;
  int32_t main_priority = 0;
  worker_result = svcGetThreadPriority(&main_priority, CUR_THREAD_HANDLE);
  if (R_FAILED(worker_result)) return false;
  if (main_priority <= 0 || main_priority > 0x3F) {
   worker_result = MAKERESULT(Module_Libnx, LibnxError_BadInput);
   return false;
  }
  // Horizon need not time-slice equal normal-priority threads. Outrank the
  // caller so a CPU-bound render stall cannot by itself starve pulse expiry.
  // Creation can still fail under process capabilities: then no pulse is sent.
  worker_result = threadCreate(&worker, worker_entry, this, nullptr, 0x4000, main_priority - 1, -2);
  if (R_FAILED(worker_result)) return false;
  worker_result = threadStart(&worker);
  if (R_FAILED(worker_result)) { threadClose(&worker); worker = {}; return false; }
  worker_started = true;
  return true;
 }
 bool resolve(int id, int side, uint64_t generation, NXHapticsCore::Target &target) const {
  if (side < 0 || side > 1 || !serviceIsActive(hidGetServiceSession())) return false;
  for (int p = 0; p < NXMotionCore::NPAD_COUNT; ++p) {
   if (NXMotionCore::NPAD_IDS[p] != id) continue;
   const NXMotionCore::Pad &pad = motion.get_pad(p);
   for (int i = 0; i < pad.sensor_count; ++i) {
    const NXMotionCore::Sensor &sensor = pad.sensors[i];
    if (sensor.side != (side == 0 ? NXMotionCore::Side::LEFT : NXMotionCore::Side::RIGHT) || sensor.generation != generation || !sensor.fresh(OS::get_singleton()->get_ticks_msec())) continue;
    target.npad_id = id;
    target.side = side == 0 ? NXHapticsCore::Side::LEFT : NXHapticsCore::Side::RIGHT;
    target.generation = generation;
    switch (sensor.style) {
     case NXMotionCore::Style::JOY_DUAL: target.style = NXHapticsCore::Style::JOY_DUAL; return true;
     case NXMotionCore::Style::JOY_LEFT: target.style = NXHapticsCore::Style::JOY_LEFT; return true;
     case NXMotionCore::Style::JOY_RIGHT: target.style = NXHapticsCore::Style::JOY_RIGHT; return true;
     default: return false;
    }
   }
  }
  return false;
 }
public:
 explicit NXHaptics(NXMotionCore::Manager &p_motion) : motion(p_motion), manager(driver) { appletHook(&hook, applet_event, this); }
 ~NXHaptics() {
  appletUnhook(&hook);
  mutexLock(&mutex);
  manager.stop_all(now_ms());
  quitting = true;
  mutexUnlock(&mutex);
  if (worker_started) { threadWaitForExit(&worker); threadClose(&worker); }
  // Last best-effort stop before HID teardown. Failures remain visible in status
  // while alive; no software can promise hardware stop after device/service loss.
  manager.stop_all(now_ms() + NXHapticsCore::STOP_RETRY_MS);
 }
 bool request(int id, int side, uint64_t generation, float intensity, double duration) {
  NXHapticsCore::Target target;
  if (!resolve(id, side, generation, target)) return false;
  if (intensity > 0 && duration > 0 && (appletGetFocusState() != AppletFocusState_InFocus || !ensure_worker())) return false;
  mutexLock(&mutex);
  const bool accepted = manager.request(target, intensity, duration, now_ms());
  mutexUnlock(&mutex);
  return accepted;
 }
 void process() { // Main thread: invalidate changed generations or stale IMU data.
  mutexLock(&mutex);
  for (int i = 0; i < 18; ++i) {
   const NXHapticsCore::Channel channel = manager.channel(i);
   NXHapticsCore::Target current;
   if (channel.occupied && (!resolve(channel.target.npad_id, channel.target.side == NXHapticsCore::Side::LEFT ? 0 : 1, channel.target.generation, current) || !(current == channel.target))) manager.invalidate(channel.target, now_ms());
  }
  manager.tick(now_ms());
  mutexUnlock(&mutex);
 }
 void stop(int side) {
  mutexLock(&mutex);
  if (side == -1) manager.stop_all(now_ms());
  else if (side == 0 || side == 1) manager.stop_side(side == 0 ? NXHapticsCore::Side::LEFT : NXHapticsCore::Side::RIGHT, now_ms());
  mutexUnlock(&mutex);
 }
 bool is_rumbling(int id, int side, uint64_t generation) {
  NXHapticsCore::Target target;
  if (!resolve(id, side, generation, target)) return false;
  mutexLock(&mutex);
  const bool active = manager.active(target, now_ms());
  mutexUnlock(&mutex);
  return active;
 }
 uint64_t stop_failures() { mutexLock(&mutex); const uint64_t value = manager.failed_stops(); mutexUnlock(&mutex); return value; }
 uint32_t last_result() { mutexLock(&mutex); const uint32_t value = manager.result(); mutexUnlock(&mutex); return value; }
 uint32_t last_failure_result() { mutexLock(&mutex); const uint32_t value = manager.failure_result(); mutexUnlock(&mutex); return value; }
 uint32_t thread_result() const { return worker_result; }
};
#endif
