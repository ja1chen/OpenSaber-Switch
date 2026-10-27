#include "nx_runtime_diagnostics.h"
// SPDX-License-Identifier: MIT
#include "nx_motion.h"
#include "nx_haptics.h"

#include "core/math/basis.h"
#include "core/object/class_db.h"
#include "core/os/os.h"
#include "core/variant/array.h"
#include "switch_wrapper.h"

using namespace NXMotionCore;

class NXMotionDriver : public Driver {
public:
	Topology topology(int p_npad_id) override {
		Topology result;
		const HidNpadIdType id = static_cast<HidNpadIdType>(p_npad_id);
		result.raw_style = hidGetNpadStyleSet(id);
		HidNpadCommonState state = {};
		size_t count = 0;
		// Use the same explicit priority as libnx, but pass exactly ONE style
		// to get_handles. Never merge Handheld and No1 into one motion stream.
		if (result.raw_style & HidNpadStyleTag_NpadFullKey) {
			result.style = Style::FULL_KEY;
			count = hidGetNpadStatesFullKey(id, &state, 1);
		} else if (result.raw_style & HidNpadStyleTag_NpadHandheld) {
			result.style = Style::HANDHELD;
			count = hidGetNpadStatesHandheld(id, &state, 1);
		} else if (result.raw_style & HidNpadStyleTag_NpadJoyDual) {
			result.style = Style::JOY_DUAL;
			count = hidGetNpadStatesJoyDual(id, &state, 1);
		} else if (result.raw_style & HidNpadStyleTag_NpadJoyLeft) {
			result.style = Style::JOY_LEFT;
			count = hidGetNpadStatesJoyLeft(id, &state, 1);
		} else if (result.raw_style & HidNpadStyleTag_NpadJoyRight) {
			result.style = Style::JOY_RIGHT;
			count = hidGetNpadStatesJoyRight(id, &state, 1);
		} else if (result.raw_style != 0) {
			result.style = Style::UNSUPPORTED;
		}
		if (count != 0) {
			result.connected = (state.attributes & HidNpadAttribute_IsConnected) != 0;
			result.left_connected = (state.attributes & HidNpadAttribute_IsLeftConnected) != 0;
			result.right_connected = (state.attributes & HidNpadAttribute_IsRightConnected) != 0;
		}
		return result;
	}

	uint32_t get_handles(int p_npad_id, Style p_style, uint32_t *r_handles, int p_count) override {
		HidNpadStyleTag style = HidNpadStyleTag_NpadFullKey;
		switch (p_style) {
			case Style::FULL_KEY: style = HidNpadStyleTag_NpadFullKey; break;
			case Style::HANDHELD: style = HidNpadStyleTag_NpadHandheld; break;
			case Style::JOY_DUAL: style = HidNpadStyleTag_NpadJoyDual; break;
			case Style::JOY_LEFT: style = HidNpadStyleTag_NpadJoyLeft; break;
			case Style::JOY_RIGHT: style = HidNpadStyleTag_NpadJoyRight; break;
			default: return MAKERESULT(Module_Libnx, LibnxError_BadInput);
		}
		HidSixAxisSensorHandle handles[2] = {};
		const Result result = hidGetSixAxisSensorHandles(handles, p_count, static_cast<HidNpadIdType>(p_npad_id), style);
		if (R_SUCCEEDED(result)) {
			for (int i = 0; i < p_count; ++i) r_handles[i] = handles[i].type_value;
		}
		return result;
	}

	static HidSixAxisSensorHandle native_handle(uint32_t p_handle) {
		HidSixAxisSensorHandle handle = {};
		handle.type_value = p_handle;
		return handle;
	}
	uint32_t start(uint32_t p_handle) override { return hidStartSixAxisSensor(native_handle(p_handle)); }
	uint32_t stop(uint32_t p_handle) override { return hidStopSixAxisSensor(native_handle(p_handle)); }

	size_t read(uint32_t p_handle, Sample &r_sample) override {
		HidSixAxisSensorState state = {};
		const size_t count = hidGetSixAxisSensorStates(native_handle(p_handle), &state, 1);
		if (count == 0) return 0;
		r_sample.sampling_number = state.sampling_number;
		r_sample.delta_time = state.delta_time;
		r_sample.attributes = state.attributes;
		r_sample.connected = (state.attributes & HidSixAxisSensorAttribute_IsConnected) != 0;
		r_sample.interpolated = (state.attributes & HidSixAxisSensorAttribute_IsInterpolated) != 0;
		r_sample.acceleration[0] = state.acceleration.x;
		r_sample.acceleration[1] = state.acceleration.y;
		r_sample.acceleration[2] = state.acceleration.z;
		r_sample.angular_velocity[0] = state.angular_velocity.x;
		r_sample.angular_velocity[1] = state.angular_velocity.y;
		r_sample.angular_velocity[2] = state.angular_velocity.z;
		r_sample.angle[0] = state.angle.x;
		r_sample.angle[1] = state.angle.y;
		r_sample.angle[2] = state.angle.z;
		for (int row = 0; row < 3; ++row) {
			for (int col = 0; col < 3; ++col) r_sample.direction[row * 3 + col] = state.direction.direction[row][col];
		}
		return count;
	}

	Diagnostics diagnostics(uint32_t p_handle) override {
		Diagnostics result;
		const HidSixAxisSensorHandle handle = native_handle(p_handle);
		bool value = false;
		result.at_rest_result = hidIsSixAxisSensorAtRest(handle, &value);
		if (result.at_rest_result == 0) result.at_rest = value;
		value = false;
		result.fusion_result = hidIsSixAxisSensorFusionEnabled(handle, &value);
		if (result.fusion_result == 0) result.fusion_enabled = value;
		value = false;
		result.firmware_result = hidIsFirmwareUpdateAvailableForSixAxisSensor(handle, &value);
		if (result.firmware_result == 0) result.firmware_update_available = value;
		// Queries only: never enable/change fusion, update firmware or write
		// persistent user calibration from this diagnostic.
		return result;
	}
};

void NXMotion::_bind_methods() {
	ClassDB::bind_method(D_METHOD("request_rumble", "npad_id", "side", "generation", "intensity", "duration_seconds"), &NXMotion::request_rumble);
	ClassDB::bind_method(D_METHOD("stop_rumble", "side"), &NXMotion::stop_rumble, DEFVAL(String()));
	ClassDB::bind_method(D_METHOD("is_rumbling", "npad_id", "side", "generation"), &NXMotion::is_rumbling);
 ClassDB::bind_method(D_METHOD("get_audio_status"), &NXMotion::get_audio_status);
	ClassDB::bind_method(D_METHOD("get_render_status"), &NXMotion::get_render_status);
	ClassDB::bind_method(D_METHOD("get_status"), &NXMotion::get_status);
}

NXMotion::NXMotion() {
	driver = memnew(NXMotionDriver);
	manager = memnew(Manager(*driver));
	haptics = memnew(NXHaptics(*manager));
	refresh_environment();
}

NXMotion::~NXMotion() {
	memdelete(haptics); // Stop pulses and join expiry worker before manager/HID teardown.
	// Manager's destructor stops exactly those handles whose start succeeded.
	memdelete(manager);
	memdelete(driver);
}

void NXMotion::refresh_environment() {
	environment["applet_type"] = static_cast<int>(appletGetAppletType());
	environment["operation_mode"] = static_cast<int>(appletGetOperationMode());
	environment["hid_service_active"] = serviceIsActive(hidGetServiceSession());
	u64 total = 0;
	u64 used = 0;
	const Result total_result = svcGetInfo(&total, InfoType_TotalMemorySize, CUR_PROCESS_HANDLE, 0);
	const Result used_result = svcGetInfo(&used, InfoType_UsedMemorySize, CUR_PROCESS_HANDLE, 0);
	environment["memory_total_result"] = static_cast<int64_t>(total_result);
	environment["memory_used_result"] = static_cast<int64_t>(used_result);
	environment["memory_total_known"] = R_SUCCEEDED(total_result);
	environment["memory_used_known"] = R_SUCCEEDED(used_result);
	environment["memory_total_bytes"] = R_SUCCEEDED(total_result) ? static_cast<int64_t>(total) : -1;
	environment["memory_used_bytes"] = R_SUCCEEDED(used_result) ? static_cast<int64_t>(used) : -1;
	last_environment_ms = OS::get_singleton()->get_ticks_msec();
}

void NXMotion::process() {
	const uint64_t now = OS::get_singleton()->get_ticks_msec();
	if (serviceIsActive(hidGetServiceSession())) manager->update(now);
	haptics->process();
	if (now - last_environment_ms >= 1000) refresh_environment();
}

Dictionary NXMotion::get_status() const {
	const uint64_t now = MAX(OS::get_singleton()->get_ticks_msec(), manager->get_now_ms());
	Dictionary result;
	const bool hid_active = serviceIsActive(hidGetServiceSession());
	result["api_version"] = 1;
	result["available"] = true;
	result["availability_meaning"] = "Backend implemented; not evidence of connected or valid sensor data";
	result["generation"] = static_cast<int64_t>(manager->get_generation());
	result["stale_after_ms"] = static_cast<int64_t>(STALE_AFTER_MS);
	result["host_ticks_ms"] = static_cast<int64_t>(now);
	Dictionary current_environment = environment.duplicate();
	current_environment["hid_service_active"] = hid_active;
	result["environment"] = current_environment;
	result["stop_failures"] = static_cast<int64_t>(manager->get_stop_failures());
	result["last_stop_result"] = static_cast<int64_t>(manager->get_last_stop_result());
	result["last_stop_failure_result"] = static_cast<int64_t>(manager->get_last_stop_failure_result());
	Dictionary units;
	units["acceleration"] = "libnx native (unit unverified)";
	units["accel"] = units["acceleration"];
	units["gyroscope"] = "libnx native (rev/s expected; not hardware verified)";
	units["gyro"] = units["gyroscope"];
	units["direction"] = "raw libnx row-major matrix; no Godot/world axis conversion";
	units["axes_verified"] = false;
	units["gyro_unit_verified"] = false;
	units["acceleration_unit_verified"] = false;
	result["units"] = units;
	Array sensors;
	Array npads;
	for (int pad_index = 0; pad_index < NPAD_COUNT; ++pad_index) {
		const Pad &pad = manager->get_pad(pad_index);
		if (pad.topology.style != Style::NONE) {
			Dictionary npad;
			npad["npad_id"] = NPAD_IDS[pad_index];
			npad["style"] = style_name(pad.topology.style);
			npad["raw_style"] = static_cast<int64_t>(pad.topology.raw_style);
			npad["connected"] = pad.topology.connected;
			npad["left_connected"] = pad.topology.left_connected;
			npad["right_connected"] = pad.topology.right_connected;
			npad["sensor_count"] = pad.sensor_count;
			npads.push_back(npad);
		}
		for (int i = 0; i < pad.sensor_count; ++i) {
			const Sensor &sensor = pad.sensors[i];
			const bool valid = sensor.fresh(now) && hid_active;
			Dictionary item;
			item["id"] = String("npad:") + String::num_int64(sensor.npad_id) + ":" + side_name(sensor.side);
			item["npad_id"] = sensor.npad_id;
			item["side"] = side_name(sensor.side);
			item["style"] = style_name(sensor.style);
			item["generation"] = static_cast<int64_t>(sensor.generation);
			item["connected"] = sensor.connected;
			item["started"] = sensor.started;
			item["handle_result"] = sensor.handle_result;
			item["start_result"] = sensor.start_result;
			item["status"] = hid_active ? sensor.status(now) : "HID_UNAVAILABLE";
			item["sampling_number"] = static_cast<int64_t>(sensor.sampling_number);
			item["age_ms"] = sensor.age_ms(now);
			item["fresh"] = valid;
			item["valid"] = valid;
			item["new_sample"] = valid && sensor.new_sample;
			item["read_count"] = static_cast<int64_t>(sensor.read_count);
			item["accepted_samples"] = static_cast<int64_t>(sensor.accepted_samples);
			// Never publish a stale cached vector or fabricated orientation as
			// usable data. Zero arrays are explicitly invalid, not identity.
			const Sample sample = valid ? sensor.sample : Sample();
			item["sample_connected"] = sample.connected;
			item["raw_finite"] = sensor.raw_finite;
			item["raw_direction_valid"] = sensor.raw_direction_valid;
			item["raw_zero_signal"] = sensor.raw_zero_signal;
			item["raw_attributes"] = static_cast<int64_t>(sensor.raw_attributes);
			item["raw_delta_time"] = static_cast<int64_t>(sensor.raw_delta_time);
			item["interpolated"] = sample.interpolated;
			item["delta_time_native"] = static_cast<int64_t>(sample.delta_time);
			item["accel_native"] = Vector3(sample.acceleration[0], sample.acceleration[1], sample.acceleration[2]);
			item["acceleration_native"] = item["accel_native"];
			item["accel_g"] = item["accel_native"]; // Compatibility name ONLY, not a unit guarantee.
			item["accel_g_unit_verified"] = false;
			item["gyro_native"] = Vector3(sample.angular_velocity[0], sample.angular_velocity[1], sample.angular_velocity[2]);
			item["angle_native"] = Vector3(sample.angle[0], sample.angle[1], sample.angle[2]);
			PackedFloat32Array raw;
			raw.resize(9);
			for (int entry = 0; entry < 9; ++entry) raw.set(entry, sample.direction[entry]);
			item["direction_raw9"] = raw;
			const float *m = sample.direction;
			// Godot's NINE-scalar constructor takes rows; the THREE-Vector3
			// overload takes columns and would silently transpose these data.
			item["direction"] = Basis(m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8]);
			item["direction_valid"] = valid;
			item["at_rest_known"] = valid && sensor.diagnostic.at_rest_result == 0;
			item["at_rest_result"] = sensor.diagnostic.at_rest_result;
			item["at_rest"] = valid && sensor.diagnostic.at_rest_result == 0 && sensor.diagnostic.at_rest;
			item["fusion_known"] = sensor.diagnostic.fusion_result == 0;
			item["fusion_result"] = sensor.diagnostic.fusion_result;
			item["fusion_enabled"] = sensor.diagnostic.fusion_result == 0 && sensor.diagnostic.fusion_enabled;
			item["firmware_known"] = sensor.diagnostic.firmware_result == 0;
			item["firmware_result"] = sensor.diagnostic.firmware_result;
			item["firmware_update_available"] = sensor.diagnostic.firmware_result == 0 && sensor.diagnostic.firmware_update_available;
			sensors.push_back(item);
		}
	}
	Dictionary vibration;
	vibration["api_version"] = 1;
	vibration["max_duration_ms"] = static_cast<int64_t>(NXHapticsCore::MAX_DURATION_MS);
	vibration["hardware_verified"] = false;
	vibration["last_result"] = static_cast<int64_t>(haptics->last_result());
	vibration["last_failure_result"] = static_cast<int64_t>(haptics->last_failure_result());
	vibration["stop_failures"] = static_cast<int64_t>(haptics->stop_failures());
	vibration["worker_result"] = static_cast<int64_t>(haptics->thread_result());
	result["haptics"] = vibration;
	result["sensors"] = sensors;
	result["npads"] = npads;
	return result;
}

bool NXMotion::request_rumble(int p_npad_id, const String &p_side, int64_t p_generation, double p_intensity, double p_duration) {
	const int side = p_side == "left" ? 0 : (p_side == "right" ? 1 : -1);
	if (side < 0 || p_generation < 0) return false;
	// Clamp in double precision before narrowing, so finite large inputs remain finite.
	const float intensity = std::isfinite(p_intensity) ? static_cast<float>(CLAMP(p_intensity, 0.0, 1.0)) : NAN;
	return haptics->request(p_npad_id, side, p_generation, intensity, p_duration);
}

void NXMotion::stop_rumble(const String &p_side) {
	if (p_side.is_empty()) haptics->stop(-1);
	else if (p_side == "left") haptics->stop(0);
	else if (p_side == "right") haptics->stop(1);
}

bool NXMotion::is_rumbling(int p_npad_id, const String &p_side, int64_t p_generation) {
	const int side = p_side == "left" ? 0 : (p_side == "right" ? 1 : -1);
	return side >= 0 && p_generation >= 0 && haptics->is_rumbling(p_npad_id, side, p_generation);
}

Dictionary NXMotion::get_audio_status() const {
 Dictionary d;
 d["mix_rate"] = (int64_t)nx_diagnostics.mix_rate.load();
 d["buffer_frames"] = (int64_t)nx_diagnostics.buffer_frames.load();
 d["fill_count"] = (int64_t)nx_diagnostics.audio_fill.count.load();
 d["fill_max_usec"] = (int64_t)nx_ticks_us(nx_diagnostics.audio_fill.maximum.load());
 d["late_fills"] = (int64_t)nx_diagnostics.late_fills.load();
 d["queue_empty_observations"] = (int64_t)nx_diagnostics.empty_edges.load();
 d["rejected_buffers"] = (int64_t)nx_diagnostics.rejected_buffers.load();
 d["renderer_voice_drops"] = (int64_t)nx_diagnostics.voice_drops.load();
 return d;
}

Dictionary NXMotion::get_render_status() const {
	Dictionary d;
#ifdef NX_MESA_BUILD_ID
	const char *names[] = {"mesa_nvc0_translates", "mesa_nvc0_cache_hits", "mesa_nvc0_compile_us", "mesa_nvc0_so_calls", "mesa_nvc0_so_cache_hits", "mesa_nvc0_so_compile_us"};
	for (unsigned i = 0; i < 6; ++i) {
		const uint64_t value = opensaber_mesa26_stat(i);
		d[names[i]] = (int64_t)((i == 2 || i == 5) ? value / 1000 : value);
	}
#endif
	d["binary_loads"] = (int64_t)nx_diagnostics.binary_loads.load();
	d["binary_failures"] = (int64_t)nx_diagnostics.binary_failures.load();
	d["vertex_count"] = (int64_t)nx_diagnostics.vertex.count.load();
	d["fragment_count"] = (int64_t)nx_diagnostics.fragment.count.load();
	d["link_count"] = (int64_t)nx_diagnostics.link.count.load();
	d["link_us"] = (int64_t)nx_ticks_us(nx_diagnostics.link.ticks.load());
	d["specialization_count"] = (int64_t)nx_diagnostics.specialization.count.load();
	d["specialization_us"] = (int64_t)nx_ticks_us(nx_diagnostics.specialization.ticks.load());
	return d;
}
