# SPDX-License-Identifier: BSD-2-Clause-Patent
import runpy
import unittest
from pathlib import Path


summarize = runpy.run_path(str(Path(__file__).with_name("analyze-tb710fu-fences.py")))["summarize"]


def capture(*states):
    yield "wall_us,previous_us,now_us,submitted,retired,flags,faults,suspends,recovery,ring0"
    for i, (issued, done) in enumerate(states):
        yield f"0,{i*1000},{i*1000+200},{issued},{done},1,0,0,0,{done}"


class FenceAnalysis(unittest.TestCase):
    def test_separate_pending_and_empty_intervals(self):
        result = summarize(capture((0, 0), (1, 0), (1, 1), (2, 1), (2, 2)))
        self.assertEqual(result["submit_to_software_retire"]["count"], 2)
        self.assertEqual(result["empty_to_next_submit"]["median_ms"], 1)
        self.assertEqual(result["sample_interval"]["median_ms"], .2)

    def test_wrap_and_skipped_transitions(self):
        result = summarize(capture((0xffffffff, 0xffffffff), (0, 0xffffffff), (0, 0), (2, 2)))
        self.assertEqual(result["submissions"], 3)
        self.assertEqual(result["completions"], 3)
        self.assertEqual(result["combined_or_skipped"], 1)
        self.assertEqual(result["submit_to_software_retire"]["count"], 1)
        self.assertEqual(result["empty_to_next_submit"]["count"], 0)

    def test_reject_inconsistent_status(self):
        for sample in ("0,1000,1200,0,0,1,0,0,0,6", "0,1000,1200,7,8,1,0,0,0,8",
                       "0,1000,1200,7,6,1,0,0,1,6", "0,1000,1200,7,6,3,0,0,0,6",
                       "0,1000,1200,7,6,5,0,0,0,6", "0,1000,1200,5,5,1,0,0,0,5"):
            with self.subTest(sample=sample), self.assertRaises(ValueError):
                summarize([*capture((6, 6)), sample])

    def test_no_isolated_timings_while_queued(self):
        result = summarize(capture((1, 0), (2, 0), (2, 1), (2, 2)))
        self.assertEqual(result["max_observed_pending"], 2)
        self.assertEqual(result["submit_to_software_retire"]["count"], 0)
        self.assertEqual(result["empty_to_next_submit"]["count"], 0)
