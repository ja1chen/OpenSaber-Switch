// SPDX-License-Identifier: MIT
// Original NX motion diagnostic lifecycle. No Godot/libnx dependency: host-testable.
#ifndef NX_MOTION_CORE_H
#define NX_MOTION_CORE_H

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>

namespace NXMotionCore {

constexpr uint64_t STALE_AFTER_MS = 500;
constexpr uint64_t RETRY_AFTER_MS = 2000;
constexpr uint64_t DIAGNOSTICS_AFTER_MS = 1000;
constexpr size_t HISTORY_CAPACITY = 17; // libnx 4.12.0 HidNpadSixAxisSensorLifo.
constexpr int NPAD_COUNT = 9;
constexpr int NPAD_IDS[NPAD_COUNT] = { 0, 1, 2, 3, 4, 5, 6, 7, 32 };

enum class Style { NONE, FULL_KEY, HANDHELD, JOY_DUAL, JOY_LEFT, JOY_RIGHT, UNSUPPORTED };
enum class Side { LEFT, RIGHT, COMBINED };
enum class Fault { NONE, INVALID_DATA, SENSOR_DISCONNECTED, ZERO_SIGNAL };

inline const char *style_name(Style p_style) {
	switch (p_style) {
		case Style::FULL_KEY: return "FullKey";
		case Style::HANDHELD: return "Handheld";
		case Style::JOY_DUAL: return "JoyDual";
		case Style::JOY_LEFT: return "JoyLeft";
		case Style::JOY_RIGHT: return "JoyRight";
		case Style::UNSUPPORTED: return "Unsupported";
		default: return "None";
	}
}
inline const char *side_name(Side p_side) {
	return p_side == Side::LEFT ? "left" : (p_side == Side::RIGHT ? "right" : "combined");
}

struct Topology {
	Style style = Style::NONE;
	uint32_t raw_style = 0;
	bool connected = false;
	bool left_connected = false;
	bool right_connected = false;
	bool operator==(const Topology &p_other) const {
		return style == p_other.style && raw_style == p_other.raw_style && connected == p_other.connected &&
				left_connected == p_other.left_connected && right_connected == p_other.right_connected;
	}
	bool operator!=(const Topology &p_other) const { return !(*this == p_other); }
};

struct Sample {
	uint64_t sampling_number = 0;
	uint32_t attributes = 0; // Raw HidSixAxisSensorAttribute bits.
	uint64_t delta_time = 0; // Raw libnx field, deliberately NOT used as a host timestamp.
	bool connected = false;
	bool interpolated = false;
	float acceleration[3] = {};
	float angular_velocity[3] = {};
	float angle[3] = {};
	float direction[9] = {}; // libnx row-major storage, NOT an asserted world transform.
};

inline bool finite_sample(const Sample &p_sample) {
	for (int i = 0; i < 3; ++i) {
		if (!std::isfinite(p_sample.acceleration[i]) || !std::isfinite(p_sample.angular_velocity[i]) || !std::isfinite(p_sample.angle[i])) {
			return false;
		}
	}
	for (float value : p_sample.direction) {
		if (!std::isfinite(value)) {
			return false;
		}
	}
	return true;
}

inline bool valid_direction(const Sample &p_sample) {
	const float *m = p_sample.direction;
	for (int row = 0; row < 3; ++row) {
		for (int other = row; other < 3; ++other) {
			const float dot = m[row * 3] * m[other * 3] + m[row * 3 + 1] * m[other * 3 + 1] + m[row * 3 + 2] * m[other * 3 + 2];
			if (!std::isfinite(dot) || std::fabs(dot - (row == other ? 1.0f : 0.0f)) > 0.15f) {
				return false;
			}
		}
	}
	const float determinant = m[0] * (m[4] * m[8] - m[5] * m[7]) - m[1] * (m[3] * m[8] - m[5] * m[6]) + m[2] * (m[3] * m[7] - m[4] * m[6]);
	return std::isfinite(determinant) && std::fabs(determinant - 1.0f) <= 0.2f;
}

// Conservative diagnostic, not a hardware-failure verdict: all-zero motion
// with an identity matrix is not proof of a working IMU. A short free-fall
// interval may be rejected too; the next progressing nonzero signal recovers.
inline bool zero_motion_signal(const Sample &p_sample) {
	for (int i = 0; i < 3; ++i) {
		if (std::fabs(p_sample.acceleration[i]) > 1e-7f || std::fabs(p_sample.angular_velocity[i]) > 1e-7f) return false;
	}
	return true;
}

struct Diagnostics {
	int64_t at_rest_result = -1;
	bool at_rest = false;
	int64_t fusion_result = -1;
	bool fusion_enabled = false;
	int64_t firmware_result = -1;
	bool firmware_update_available = false;
};

class Driver {
public:
	virtual ~Driver() = default;
	virtual Topology topology(int p_npad_id) = 0;
	virtual uint32_t get_handles(int p_npad_id, Style p_style, uint32_t *r_handles, int p_count) = 0;
	virtual uint32_t start(uint32_t p_handle) = 0;
	virtual uint32_t stop(uint32_t p_handle) = 0;
	virtual size_t read(uint32_t p_handle, Sample *r_samples, size_t p_capacity) = 0;
	virtual Diagnostics diagnostics(uint32_t) { return Diagnostics(); }
};

struct Sensor {
	int npad_id = 0;
	Side side = Side::COMBINED;
	Style style = Style::NONE;
	uint64_t generation = 0;
	bool connected = false;
	bool handle_valid = false;
	uint32_t handle = 0;
	int64_t handle_result = -1;
	bool started = false;
	int64_t start_result = -1;
	uint64_t last_start_attempt_ms = 0;
	bool have_sequence = false;
	bool have_cursor = false;
	uint64_t cursor = 0;
	uint64_t sampling_number = 0;
	bool accepted = false;
	bool ever_accepted = false;
	uint64_t last_accepted_ms = 0;
	uint64_t accepted_samples = 0;
	size_t read_count = 0;
	Sample history[HISTORY_CAPACITY]; // New, validated samples in ascending order.
	size_t history_count = 0;
	uint64_t received_samples = 0, duplicate_samples = 0, missing_samples = 0, invalid_samples = 0;
	bool new_sample = false;
	Fault fault = Fault::NONE;
	Sample sample;
	bool raw_finite = false;
	bool raw_direction_valid = false;
	bool raw_zero_signal = false;
	uint32_t raw_attributes = 0;
	uint64_t raw_delta_time = 0;
	Diagnostics diagnostic;
	bool diagnostics_attempted = false;
	uint64_t last_diagnostics_ms = 0;

	int64_t age_ms(uint64_t p_now_ms) const {
		return ever_accepted ? static_cast<int64_t>(p_now_ms >= last_accepted_ms ? p_now_ms - last_accepted_ms : 0) : -1;
	}
	bool fresh(uint64_t p_now_ms) const {
		return connected && started && accepted && fault == Fault::NONE && age_ms(p_now_ms) <= static_cast<int64_t>(STALE_AFTER_MS);
	}
	const char *status(uint64_t p_now_ms) const {
		if (!connected) return "DISCONNECTED";
		if (!handle_valid) return handle_result < 0 ? "WAITING_FOR_SAMPLE" : "HANDLE_ERROR";
		if (!started) return start_result < 0 ? "WAITING_FOR_SAMPLE" : "START_ERROR";
		if (fault == Fault::SENSOR_DISCONNECTED) return "SENSOR_DISCONNECTED";
		if (fault == Fault::INVALID_DATA) return "INVALID_DATA";
		if (fault == Fault::ZERO_SIGNAL) return "ZERO_SIGNAL";
		if (fresh(p_now_ms)) return "LIVE";
		if (ever_accepted && age_ms(p_now_ms) > static_cast<int64_t>(STALE_AFTER_MS)) return "STALE";
		return have_sequence ? "WAITING_FOR_PROGRESS" : "WAITING_FOR_SAMPLE";
	}
};

struct Pad {
	Topology topology;
	Sensor sensors[2];
	int sensor_count = 0;
	bool handles_attempted = false;
	uint64_t last_handles_attempt_ms = 0;
};

class Manager {
	Driver &driver;
	Pad pads[NPAD_COUNT];
	uint64_t generation = 0;
	uint64_t now_ms = 0;
	uint64_t stop_failures = 0;
	uint32_t last_stop_result = 0;
	uint32_t last_stop_failure_result = 0;

	void stop_pad(Pad &p_pad) {
		for (int i = 0; i < p_pad.sensor_count; ++i) {
			Sensor &sensor = p_pad.sensors[i];
			if (sensor.started) {
				last_stop_result = driver.stop(sensor.handle);
				if (last_stop_result != 0) {
					++stop_failures;
					last_stop_failure_result = last_stop_result;
				}
				sensor.started = false; // Never stop an unstarted/already stopped handle.
			}
		}
	}

	void configure(Pad &p_pad, const Topology &p_topology, int p_npad_id) {
		stop_pad(p_pad);
		p_pad = Pad();
		p_pad.topology = p_topology;
		++generation;
		if (p_topology.style == Style::NONE || p_topology.style == Style::UNSUPPORTED) return;
		p_pad.sensor_count = p_topology.style == Style::JOY_DUAL ? 2 : 1;
		for (int i = 0; i < p_pad.sensor_count; ++i) {
			Sensor &sensor = p_pad.sensors[i];
			sensor.npad_id = p_npad_id;
			sensor.style = p_topology.style;
			sensor.generation = generation;
			if (p_topology.style == Style::JOY_DUAL) {
				sensor.side = i == 0 ? Side::LEFT : Side::RIGHT;
				sensor.connected = p_topology.connected && (i == 0 ? p_topology.left_connected : p_topology.right_connected);
			} else {
				sensor.side = p_topology.style == Style::JOY_LEFT ? Side::LEFT : (p_topology.style == Style::JOY_RIGHT ? Side::RIGHT : Side::COMBINED);
				sensor.connected = p_topology.connected;
			}
		}
	}

	void clear_readings(Sensor &p_sensor) {
		p_sensor.have_sequence = false;
		p_sensor.accepted = false;
		p_sensor.ever_accepted = false;
		p_sensor.last_accepted_ms = 0;
		p_sensor.accepted_samples = 0;
		p_sensor.sample = Sample();
		p_sensor.history_count = 0;
		p_sensor.diagnostic = Diagnostics();
		p_sensor.diagnostics_attempted = false;
	}

	void poll_sensor(Sensor &p_sensor) {
		p_sensor.new_sample = false;
		p_sensor.read_count = 0;
		p_sensor.history_count = 0;
		if (!p_sensor.connected || !p_sensor.handle_valid) return;
		if (!p_sensor.started && (p_sensor.start_result < 0 || now_ms - p_sensor.last_start_attempt_ms >= RETRY_AFTER_MS)) {
			p_sensor.last_start_attempt_ms = now_ms;
			p_sensor.start_result = driver.start(p_sensor.handle);
			p_sensor.started = p_sensor.start_result == 0;
		}
		if (!p_sensor.started) return;
		Sample batch[HISTORY_CAPACITY];
		p_sensor.read_count = std::min(driver.read(p_sensor.handle, batch, HISTORY_CAPACITY), HISTORY_CAPACITY);
		p_sensor.received_samples += p_sensor.read_count;
		// libnx returns newest first. Sort the bounded buffer to make ordering
		// explicit and host-testable; never integrate a repeated ring entry.
		std::sort(batch, batch + p_sensor.read_count, [](const Sample &a, const Sample &b) { return a.sampling_number < b.sampling_number; });
		if (p_sensor.read_count && p_sensor.have_cursor && batch[p_sensor.read_count - 1].sampling_number < p_sensor.cursor) {
			clear_readings(p_sensor);
			p_sensor.have_cursor = false;
			p_sensor.generation = ++generation;
		}
		for (size_t i = 0; i < p_sensor.read_count; ++i) {
			const Sample &latest = batch[i];
			if (p_sensor.have_cursor && latest.sampling_number <= p_sensor.cursor) {
				++p_sensor.duplicate_samples;
				continue;
			}
			p_sensor.cursor = latest.sampling_number;
			p_sensor.have_cursor = true;
			p_sensor.raw_finite = finite_sample(latest);
			p_sensor.raw_direction_valid = valid_direction(latest);
			p_sensor.raw_zero_signal = p_sensor.raw_finite && zero_motion_signal(latest);
			p_sensor.raw_attributes = latest.attributes;
			p_sensor.raw_delta_time = latest.delta_time;
			const Fault fault = !latest.connected ? Fault::SENSOR_DISCONNECTED :
				(!p_sensor.raw_finite || !p_sensor.raw_direction_valid ? Fault::INVALID_DATA :
				(p_sensor.raw_zero_signal ? Fault::ZERO_SIGNAL : Fault::NONE));
			if (fault != Fault::NONE) {
				++p_sensor.invalid_samples;
				if (p_sensor.fault != fault) {
					clear_readings(p_sensor);
					p_sensor.generation = ++generation;
				}
				p_sensor.fault = fault;
				p_sensor.new_sample = false;
				continue;
			}
			p_sensor.fault = Fault::NONE;
			if (!p_sensor.have_sequence) {
				// Preserve the lifecycle contract: require a progressing counter.
				p_sensor.have_sequence = true;
				p_sensor.sampling_number = latest.sampling_number;
				continue;
			}
			p_sensor.missing_samples += latest.sampling_number - p_sensor.sampling_number - 1;
			p_sensor.sampling_number = latest.sampling_number;
			p_sensor.sample = latest;
			p_sensor.accepted = true;
			p_sensor.ever_accepted = true;
			p_sensor.last_accepted_ms = now_ms;
			++p_sensor.accepted_samples;
			p_sensor.new_sample = true;
			p_sensor.history[p_sensor.history_count++] = latest;
		}
		if (!p_sensor.diagnostics_attempted || now_ms - p_sensor.last_diagnostics_ms >= DIAGNOSTICS_AFTER_MS) {
			p_sensor.diagnostic = driver.diagnostics(p_sensor.handle);
			p_sensor.diagnostics_attempted = true;
			p_sensor.last_diagnostics_ms = now_ms;
		}
	}

public:
	explicit Manager(Driver &p_driver) : driver(p_driver) {}
	~Manager() { shutdown(); }
	Manager(const Manager &) = delete;
	Manager &operator=(const Manager &) = delete;

	void update(uint64_t p_now_ms) {
		// A monotonic host clock is the sole freshness clock. Clamp a faulty
		// injected/backwards clock instead of underflowing unsigned ages.
		if (p_now_ms > now_ms) now_ms = p_now_ms;
		for (int pad_index = 0; pad_index < NPAD_COUNT; ++pad_index) {
			Pad &pad = pads[pad_index];
			const Topology topology = driver.topology(NPAD_IDS[pad_index]);
			if (topology != pad.topology) configure(pad, topology, NPAD_IDS[pad_index]);
			bool needs_handles = false;
			for (int i = 0; i < pad.sensor_count; ++i) needs_handles |= pad.sensors[i].connected && !pad.sensors[i].handle_valid;
			if (needs_handles && (!pad.handles_attempted || now_ms - pad.last_handles_attempt_ms >= RETRY_AFTER_MS)) {
				uint32_t handles[2] = {};
				const uint32_t result = driver.get_handles(NPAD_IDS[pad_index], topology.style, handles, pad.sensor_count);
				pad.handles_attempted = true;
				pad.last_handles_attempt_ms = now_ms;
				for (int i = 0; i < pad.sensor_count; ++i) {
					Sensor &sensor = pad.sensors[i];
					if (!sensor.connected || sensor.handle_valid) continue;
					sensor.handle_result = result;
					if (result == 0) {
						sensor.handle = handles[i];
						sensor.handle_valid = true;
					}
				}
			}
			for (int i = 0; i < pad.sensor_count; ++i) poll_sensor(pad.sensors[i]);
		}
	}

	void shutdown() {
		for (Pad &pad : pads) {
			stop_pad(pad);
			pad = Pad();
		}
	}
	const Pad &get_pad(int p_index) const { return pads[p_index]; }
	uint64_t get_generation() const { return generation; }
	uint64_t get_now_ms() const { return now_ms; }
	uint64_t get_stop_failures() const { return stop_failures; }
	uint32_t get_last_stop_result() const { return last_stop_result; }
	uint32_t get_last_stop_failure_result() const { return last_stop_failure_result; }
};

} // namespace NXMotionCore
#endif // NX_MOTION_CORE_H
