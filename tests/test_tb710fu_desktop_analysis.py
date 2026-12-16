# SPDX-License-Identifier: BSD-2-Clause-Patent
import runpy
import unittest
from pathlib import Path


analysis = runpy.run_path(str(Path(__file__).with_name("analyze-tb710fu-desktop.py")))
summarize = analysis["summarize"]
power_samples = analysis["power_samples"]


def power(t, cycle, age, usb, battery):
    prefix = "TB710FU power: "
    return [(t, prefix + f"source=pmic-glink cycle={cycle} age_ms={age} external=1"),
            (t, prefix + f"usb_mw={usb}"),
            (t, prefix + f"battery_mw={battery}")]


class DesktopAnalysis(unittest.TestCase):
    log = ("BEGIN phase=2 wall=100.000\n"
           "END phase=2 wall=175.000 sec=75.000 hz=72.00 p99=14.1 over25=0 target_hz=72.00\n")
    display = ("101\tTB710FU GopDisplay: disp retire=80 vsync_send=1000\n"
               "173\tTB710FU GopDisplay: disp retire=5120 vsync_send=11368\n")

    def test_separate_callbacks_from_swaps_and_vsync(self):
        row, = summarize(self.log, self.display)
        self.assertEqual((row["callback_hz"], row["dpu_fps"], row["vsync_hz"]), (72, 70, 144))
        self.assertIsNone(row["estimated_w"])
        self.assertIsNone(row["nonzero_faults"])

    def test_partial_reads_never_mix(self):
        data = power(130, 8, 0, 9000, -1000)[:2] + power(131, 9, 0, 8500, 1500)[2:]
        self.assertEqual(list(power_samples(data)), [])

    def test_age_deduplication_and_sign(self):
        data = (power(130, 8, 6000, 8000, 0) + power(131, 9, 6000, 9000, -1000)
                + power(133, 9, 8000, 9000, -1000) + power(150, 10, 0, 8500, 1500))
        row, = summarize(self.log, self.display + "".join(f"{t}\t{s}\n" for t, s in data))
        self.assertEqual(row["pmic_cycles_w"], [(9, 10.0), (10, 7.0)])
        self.assertEqual(row["estimated_w"], 8.5)

    def test_discontinuities(self):
        with self.assertRaises(ValueError):
            summarize(self.log.replace("175.000", "179.000"), self.display)
        with self.assertRaises(ValueError):
            summarize(self.log, self.display.replace("5120", "10"))
        with self.assertRaises(ValueError):
            summarize(self.log, "")


if __name__ == "__main__":
    unittest.main()
