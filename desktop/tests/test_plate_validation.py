"""Run with the app's plate-runtime/python.exe -I -B; no video or network needed."""

import argparse
import json
import sys
import unittest
from pathlib import Path
from unittest.mock import Mock

import numpy as np

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--app-dir", type=Path, default=Path(__file__).resolve().parents[1])
args, unittest_args = parser.parse_known_args()
sys.path.insert(0, str(args.app_dir.resolve() / "plate-model"))
from model import ALPHABET, PLATE as PLATE_PATTERN, Observation, PlateModel, source_box
from ensemble import SupplementalEngine
from recognize import Tracks


PLATE = "宁CKD337"
OTHER = "宁CK0337"  # Same physical slot can be read as D or 0.
SLOT = 3


def observation(number=PLATE, x=120., weak=False, scale=84., quality=.92):
    scores = [.96] * len(number)
    margins = [.90] * len(number)
    alternatives = [""] * len(number)
    if number in (PLATE, OTHER):
        alternatives[SLOT] = "0" if number == PLATE else "D"
    if weak:
        scores[SLOT], margins[SLOT] = .52, .07
    return Observation(text=number, quality=quality, center=np.array([x, 64.]),
                       scale=scale, color="", char_scores=tuple(scores),
                       char_margins=tuple(margins), char_alternatives=tuple(alternatives))


class PlateValidationTests(unittest.TestCase):
    def setUp(self):
        self.tracks = Tracks(.3)

    def feed(self, readings):
        for i, observation_list in enumerate(readings):
            self.tracks.update(observation_list, round(.2 * i, 4))

    def assert_events(self, expected):
        plates = self.tracks.snapshot()
        self.assertEqual(sorted(p["number"] for p in plates), sorted(expected))
        for plate in plates:
            self.assertEqual(len(plate["events"]), 1)
            event = plate["events"][0]
            self.assertEqual(event["times"], expected[plate["number"]])
            self.assertEqual(event["hits"], len(set(event["times"])))
            self.assertEqual((event["start"], event["end"]),
                             (event["times"][0], event["times"][-1]))

    def test_repeated_views_and_replayed_timestamps_are_one_source_frame(self):
        for _ in range(3):
            self.tracks.update([observation(), observation(x=121.)], .0)
        self.assert_events({})
        self.tracks.update([observation(), observation(x=121.)], .2)
        self.assert_events({})
        self.tracks.update([observation(), observation(x=121.)], .4)
        self.assert_events({PLATE: [0., .2, .4]})

    def test_half_the_readings_disagree_on_one_character(self):
        self.feed([[observation(name)] for name in [PLATE, OTHER] * 6])
        self.assert_events({})

    def test_three_larger_source_plates_resolve_a_repeated_wrong_province(self):
        # scale is the detected corner-to-corner width in original image pixels,
        # not the fixed-size crop subsequently fed to the text reader.
        far = "甘CKD337"
        widths = [42, 44, 46, 48, 51, 54, 57, 60, 87, 89, 92]
        self.feed([[observation(far if i < 8 else PLATE, x=120 + 2*i, scale=w)]
                   for i, w in enumerate(widths)])
        self.assert_events({PLATE: [1.6, 1.8, 2.]})

    def test_approaching_fixture_keeps_only_its_verified_province(self):
        sample = Path(__file__).with_name("approaching_plate_observations.json")
        for row in json.loads(sample.read_text(encoding="utf-8"))["observations"]:
            obs = Observation(text=row["number"], quality=row["quality"],
                              center=np.array(row["center"]), scale=row["width"], color="",
                              char_scores=tuple(row["scores"]), char_margins=tuple(row["margins"]),
                              char_alternatives=tuple(row["alternatives"]))
            self.tracks.update([obs], row["time"])
        # The three closest simulated views measure 61, 64 and 67 source pixels.
        # Two other individual frames also read the same complete number.
        self.assert_events({"鄂C4M28J": [1., 1.2, 1.8, 2., 2.2]})

    def test_equal_source_resolution_cannot_break_a_province_tie(self):
        far = "甘CKD337"
        # Higher recognition confidence alone does not indicate more source pixels.
        self.feed([[observation(n, scale=62, quality=.68 if n == far else .97)]
                   for n in [far, far, far, PLATE, PLATE, PLATE]])
        self.assert_events({})

    def test_two_simultaneous_character_errors_follow_one_unambiguous_car(self):
        wrong = "甘CK0337"
        names = [wrong] * 3 + [PLATE] * 6
        self.feed([[observation(n, x=120 + 3*i)] for i, n in enumerate(names)])
        self.assert_events({PLATE: [.6, .8, 1., 1.2, 1.4, 1.6]})

    def test_a_two_letter_candidate_between_two_cars_cannot_steal_either_track(self):
        right = "晋CKD337"
        ambiguous = "赣CK0337"
        anchors = [observation(PLATE, x=102.), observation(right, x=198.)]
        unclear = [observation(ambiguous, x=150.)]
        self.feed([anchors, anchors, unclear, unclear, anchors])
        self.assert_events({PLATE: [0., .2, .8], right: [0., .2, .8]})

    def test_three_weak_votes_cannot_override_two_confident_competing_votes(self):
        self.feed([[observation(name, weak=name == PLATE)]
                   for name in [PLATE, OTHER, PLATE, OTHER, PLATE]])
        self.assert_events({})

    def test_a_weak_two_thirds_majority_with_a_confident_rival_is_rejected(self):
        self.feed([[observation(name, weak=name == PLATE)]
                   for name in [PLATE, OTHER, PLATE, OTHER, PLATE, PLATE]])
        self.assert_events({})

    def test_repeating_a_low_margin_character_is_insufficient(self):
        self.feed([[observation(weak=True)] for _ in range(3)])
        self.assert_events({})

    def test_confident_winner_contains_only_its_own_exact_read_times(self):
        self.feed([[observation(name, weak=name == OTHER)]
                   for name in [PLATE, OTHER, PLATE, PLATE, PLATE, PLATE]])
        self.assert_events({PLATE: [0., .4, .6, .8, 1.]})

    def test_adjacent_vehicles_with_one_different_character_stay_separate(self):
        frames = []
        for i in range(5):
            # Two cars in the same video frames, drifting in different directions.
            left = observation(PLATE, x=90. + 3 * i)
            right = observation(OTHER, x=227. - 2 * i)
            frames.append([left, right] if i % 2 else [right, left])
        self.feed(frames)
        expected_times = [0., .2, .4, .6, .8]
        self.assert_events({PLATE: expected_times, OTHER: expected_times})

    def test_character_majorities_cannot_create_an_unseen_full_plate(self):
        # Each string occurs twice. Per-column majorities would spell PLATE,
        # which no frame actually contains.
        fragments = ["宁C8D337", "宁CK0337", "宁CKD3Z7"]
        self.feed([[observation(name)] for name in fragments * 2])
        self.assert_events({})

    def test_ctc_keeps_adjacent_threes_apart_and_reports_the_disputed_character(self):
        strengths = [.97, .97, .97, .58, .86, .96, .97]
        rows = []
        for letter, score in zip(PLATE, strengths):
            alternative = "0" if letter == "D" else "D"
            emission = np.zeros(len(ALPHABET), dtype=np.float32)
            emission[ALPHABET.index(letter)] = score
            emission[ALPHABET.index(alternative)] = 1. - score - .01
            emission[0] = .01
            blank = np.zeros_like(emission)
            blank[0] = 1.
            rows.extend((emission, emission, blank))
        engine = object.__new__(PlateModel)
        engine.calls = {"hyperReader":0}
        engine.reader = Mock()
        engine.rec_input = "crop"
        engine.reader.run.return_value = [np.asarray(rows)[None, :, :]]
        reading = engine.decode_crop(np.zeros((48, 160, 3), np.uint8))
        self.assertEqual(reading.text, PLATE)
        scores, margins, alternatives = reading.evidence()
        np.testing.assert_allclose(scores, strengths, atol=1e-5)
        self.assertEqual(alternatives[SLOT], "0")
        self.assertAlmostEqual(margins[SLOT], .17, places=5)

    def test_rotated_quad_uses_normalized_visible_source_coordinates(self):
        quad = np.float32([[-2, 120], [12, 100], [28, 113], [14, 135]])
        self.assertEqual(source_box(quad, (200, 100, 3)), (0., .5, .28, .175))

    def test_unknown_locations_do_not_multiply_by_views_and_resolve_individually(self):
        a = (.1, .45, .12, .05)
        b = (.6, .45, .12, .05)
        other_view = (.603, .451, .115, .053)
        for t in (0., .2):
            read = observation()
            read.box = a
            self.tracks.update([read], t, [(a, .94), (b, .78), (other_view,.72)])
        self.assertEqual(len(self.tracks.result()["suspects"]), 2)
        read = observation()
        read.box = a
        self.tracks.update([read], .4, [(a, .94), (b,.86), (other_view,.72)])
        result = self.tracks.result()
        event = result["plates"][0]["events"][0]
        self.assertEqual([box["t"] for box in event["boxes"]], event["times"])
        self.assertEqual([box["x"] for box in event["boxes"]], [a[0]] * 3)
        self.assertEqual(len(result["suspects"]), 1)
        suspect = result["suspects"][0]
        self.assertEqual((suspect["start"], suspect["end"], suspect["best"], suspect["hits"]), (0., .4, .4, 3))
        self.assertEqual(suspect["boxes"], [dict(t=.4, x=b[0], y=b[1], w=b[2], h=b[3])])

    def test_weak_single_candidate_stays_out_and_reappearance_is_a_new_question(self):
        a = (.2, .6, .15, .05)
        self.tracks.update([], 0., [(a,.72)] * 3)
        self.tracks.update([], 0., [(a,.99)])
        self.assertEqual(self.tracks.result()["suspects"], [])
        self.tracks.update([], 3., [(a,.91)])
        self.tracks.update([], 6., [(a,.92)])
        self.assertEqual([m["best"] for m in self.tracks.result()["suspects"]], [3., 6.])

    def test_disagreeing_engines_at_one_location_cannot_vote_twice(self):
        for t in [0., .2, .4]:
            first = observation()
            rival = observation("青D81435", quality=.89)
            first.box = rival.box = (.1, .45, .12, .05)
            self.tracks.update([first,rival], t, [(first.box,.95), (rival.box,.90)])
        self.assert_events({PLATE:[0., .2, .4]})
        self.assertEqual(self.tracks.result()["suspects"], [])


    def test_caption_evidence_only_filters_its_unresolved_region(self):
        subtitle = (.2, .7, .12, .05)
        nearby_plate = (.4, .7, .12, .05)
        known_plate = (.65, .7, .12, .05)
        for t in (0., .2, .4):
            obs = observation()
            obs.box = known_plate
            self.tracks.update([obs], t, [(subtitle,.93), (nearby_plate,.92), (known_plate,.95)],
                               [subtitle, known_plate])
        result = self.tracks.result()
        self.assertEqual([p["number"] for p in result["plates"]], [PLATE])
        self.assertEqual([m["boxes"][0]["x"] for m in result["suspects"]], [.4])

    def test_ppocr_distinguishes_confident_caption_text_from_plate_fragments(self):
        model = object.__new__(SupplementalEngine)
        model.plate_pattern = PLATE_PATTERN
        model.symbols = ["", "令", "人", "猝", "苏", "A", "8"]
        model.reader, model.read_input = Mock(), "crop"
        quad = np.float32([[0,0], [99,0], [99,29], [0,29]])
        for text, score, expected in (("令人猝",.96,True), ("令人猝",.70,False),
                                      ("苏A8",.99,False), ("令8猝",.99,False)):
            rows = np.zeros((1, len(text), len(model.symbols)), np.float32)
            for i, char in enumerate(text):
                rows[0,i,model.symbols.index(char)] = score
                rows[0,i,0] = 1. - score
            model.reader.run.return_value = [rows]
            caption = Mock()
            model.read_quad(np.zeros((30,100,3), np.uint8),quad,on_caption=caption)
            self.assertEqual(caption.called, expected)


if __name__ == "__main__":
    unittest.main(argv=[sys.argv[0], *unittest_args])
