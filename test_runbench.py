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


if __name__ == "__main__":
    unittest.main()
