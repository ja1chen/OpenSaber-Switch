// SPDX-License-Identifier: MIT
#ifndef NX_MOTION_H
#define NX_MOTION_H

#include "core/object/object.h"
#include "core/variant/dictionary.h"
#include "nx_motion_core.h"

class NXMotionDriver;
class NXHaptics;

// Motion diagnostics and bounded per-hand haptics, independent of global Input
// sensor slots, which cannot represent two Joy-Con streams simultaneously.
class NXMotion : public Object {
	GDCLASS(NXMotion, Object);

	NXMotionDriver *driver = nullptr;
	NXMotionCore::Manager *manager = nullptr;
	NXHaptics *haptics = nullptr;
	Dictionary environment;
	uint64_t last_environment_ms = 0;
	void refresh_environment();

protected:
	static void _bind_methods();

public:
	void process();
	Dictionary get_status() const;
	Dictionary get_audio_status() const;
	Dictionary get_render_status() const;
	Dictionary get_performance_status() const;
	bool request_rumble(int p_npad_id, const String &p_side, int64_t p_generation, double p_intensity, double p_duration);
	void stop_rumble(const String &p_side = String());
	bool is_rumbling(int p_npad_id, const String &p_side, int64_t p_generation);
	NXMotion();
	~NXMotion();
};

#endif // NX_MOTION_H
