"""Synthetic timing checks, independent of Instruments and desktop activity."""
import unittest

from attribution import MS, SECOND, phase_controls, regular_events
from metal_intervals import union_ms


class AttributionTests(unittest.TestCase):
    def test_bursts(self):
        events = [i*3*SECOND for i in range(12)]
        rows = [(t+d*MS, cost) for t in events for d, cost in [(0, .5), (11, .7), (500, .3)]]
        rows.extend([(5*SECOND, 10), (7*SECOND, 1.5)])
        self.assertEqual(regular_events(sorted(rows)), events)

    def test_no_regular_train(self):
        with self.assertRaises(ValueError):
            regular_events([(i*SECOND, 0.1) for i in range(20)])

    def test_union_clips_channels(self):
        self.assertEqual(union_ms([(0, 3*MS), (MS, 5*MS), (2*MS, 4*MS), (7*MS, 11*MS)],
                                  2*MS, 9*MS), 5)

    def test_injected_pulses(self):
        centers = [i*3*SECOND for i in range(10)]
        pulses = [(t, t+2*MS) for t in centers] + [(t+MS, t+3*MS) for t in centers]
        phases = phase_controls(sorted(pulses), centers, 0, centers[-1])
        self.assertEqual(len(phases), 51)
        for shift, n, mean in phases:
            self.assertEqual(n, 8)
            self.assertEqual(mean, 0 if shift else 3)


if __name__ == '__main__':
    unittest.main()
