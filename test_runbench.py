import subprocess
import unittest
from pathlib import Path
from unittest.mock import patch

import runbench


class ChecksumTests(unittest.TestCase):
    def setUp(self):
        self.target = runbench.Target("01", "odin", Path("example.odin"), ["pop"])

    @staticmethod
    def result(checksum):
        line = f"[Mutex Queue] pop() : 1.0 ms | 1000.0 M ops/s | checksum={checksum}\n"
        return subprocess.CompletedProcess([], 0, stdout=line, stderr="")

    @patch("runbench.subprocess.run")
    def test_correct_sum(self, run):
        run.return_value = self.result(124_999_500_000)
        rows = runbench.run_once(self.target, "pop")
        self.assertEqual(rows, [("[Mutex Queue]", "pop", 1.0, 1000.0)])

    @patch("runbench.subprocess.run")
    def test_consistently_wrong_sum_fails_on_first_run(self, run):
        run.return_value = self.result(0)
        with self.assertRaisesRegex(SystemExit, "expected checksum 124999500000, got 0"):
            runbench.collect([self.target], runs=2, warmup=0, seed=1)
        run.assert_called_once()

    @patch("runbench.subprocess.run")
    def test_bad_warmup_stops_before_measurement(self, run):
        run.side_effect = [self.result(1), self.result(124_999_500_000)]
        with self.assertRaisesRegex(SystemExit, "expected checksum 124999500000, got 1"):
            runbench.collect([self.target], runs=1, warmup=1, seed=1)
        run.assert_called_once()


class DiscoveryTests(unittest.TestCase):
    def test_finds_all_three_languages(self):
        targets = runbench.discover()
        langs = {t.lang for t in targets}
        self.assertEqual(langs, {"odin", "zig", "blood"})

    def test_blood_helper_module_is_not_a_target(self):
        names = {t.source.name for t in runbench.discover() if t.lang == "blood"}
        self.assertNotIn("bench.blood", names)
        self.assertIn("01_mutex_queue.blood", names)


class BloodBuildTests(unittest.TestCase):
    """The entry symbol is derived from the file name, so pin that mapping."""

    @patch("runbench.blood_exe", return_value="/fake/blood")
    @patch("runbench.subprocess.run")
    def test_entry_symbol_and_cwd(self, run, _exe):
        run.return_value = subprocess.CompletedProcess([], 0, stdout="", stderr="")
        target = runbench.Target("05", "blood", runbench.BLOOD_PKG / "05_spsc_fanin_barrier.blood")
        runbench.build([target])
        cmd = run.call_args.args[0]
        self.assertEqual(cmd[:3], ["/fake/blood", "build", "bq.spsc_fanin_barrier.main"])
        self.assertEqual(cmd[-2], "-o")
        self.assertTrue(cmd[-1].endswith("05_spsc_fanin_barrier_blood"))
        self.assertEqual(run.call_args.kwargs["cwd"], runbench.BLOOD_PKG)


if __name__ == "__main__":
    unittest.main()
