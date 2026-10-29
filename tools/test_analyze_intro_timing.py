#!/usr/bin/env python3
import copy
import unittest

from analyze_intro_timing import summarize


def fixture():
    return {
        "schema": 1, "success": True, "version": "test", "source": "fixture",
        "clip": {"width": 896, "height": 880, "fps": 20, "duration_s": 0.2, "frames_displayed": 3},
        "render": [[0, 0], [16000, 0], [50000, 1], [100000, 3]],
        "update": [[0, 0, 0, 0.0, 0.0, 0, 0, 0, True, 0.0], [50000, 1, 1, 0.05, 0.05, 2000, 0, 0, True, 0.05]],
        "decode": [[0, 1, 5001, 100, True], [1, 2, 60002, 120, True]],
        "native_before": {"scripts": {"count": 2, "total_us": 100}},
        "native_after": {"scripts": {"count": 4, "total_us": 4100}},
        "audio_before": {"late_fills": 1}, "audio_after": {"late_fills": 2},
        "dropped": {"render": 0, "update": 0, "decode": 0},
    }


class IntroTimingAnalysisTests(unittest.TestCase):
    def test_groups_draws_and_counts_skipped_indices(self):
        result = summarize(fixture())
        self.assertEqual(result["draw_callbacks"]["count"], 4)
        self.assertEqual(result["new_video_frame_callbacks"]["count"], 3)
        self.assertEqual(result["new_video_frame_callbacks"]["skipped_indices_between_observed"], 1)
        self.assertEqual(result["new_video_frame_callbacks"]["interval_ms"]["p50_ms"], 50.0)

    def test_timing_budgets_and_counter_deltas(self):
        result = summarize(fixture())
        self.assertEqual(result["jpeg_decode_ms"]["p50_ms"], 5.0)
        self.assertEqual(result["jpeg_decode_ms"]["max_ms"], 60.0)
        self.assertEqual(result["decode_over_frame_budget"], 1)
        self.assertEqual(result["texture_submission_ms"]["max_ms"], 2.0)
        self.assertEqual(result["native_cpu_phase_deltas"]["scripts"], {"count": 2, "mean_ms": 2.0})
        self.assertEqual(result["audio_counter_deltas"]["late_fills"], 1)

    def test_rejects_incomplete_and_non_monotonic_trace(self):
        data = fixture()
        data["update"][0].pop()
        with self.assertRaises(ValueError):
            summarize(data)
        data = fixture()
        data["render"][2][0] = -1
        with self.assertRaises(ValueError):
            summarize(data)

    def test_empty_optional_streams_are_not_fabricated(self):
        data = copy.deepcopy(fixture())
        data["render"], data["decode"] = [], []
        result = summarize(data)
        self.assertEqual(result["draw_callbacks"]["interval_ms"], {"count": 0})
        self.assertEqual(result["jpeg_decode_ms"], {"count": 0})


if __name__ == "__main__":
    unittest.main()
