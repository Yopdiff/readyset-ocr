"""python -m unittest discover tools/transit

The small made-up city here is also what the Swift tests read (TestTimetable.swift), so a change
to the file format can't break the app unnoticed. After changing it on purpose:
    python tools/transit/test_build_timetables.py --update
"""
import datetime as dt
import io
import json
import sys
import unittest
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from build_timetables import build  # noqa: E402

FIXTURE = Path(__file__).parents[2] / "ios/Tests/ReadySetCoreTests/TestTimetable.swift"
TODAY = dt.date(2026, 12, 14)        # Monday
CITY = {"name": "Testville", "attribution": "Test data"}


def stop_times(trip, start, gaps, stops, no_pickup=()):
    lines, clock = [], start
    for i, (gap, stop) in enumerate(zip(gaps, stops)):
        clock += gap
        time = f"{clock // 60:02}:{clock % 60:02}:00"
        lines.append(f"{trip},{time},{time},{stop},{i + 1},{int(stop in no_pickup)}")
    return lines


def feed():
    there, back = ["100", "200", "300"], ["301", "201", "101"]
    trips, times = [], []

    def add(route, service, direction, sign, start, gaps, stops, **more):
        trip = f"t{len(trips)}"
        trips.append(f"{route},{service},{trip},{sign},{direction}")
        times.extend(stop_times(trip, start, gaps, stops, **more))

    for start in (7 * 60 + 40, 8 * 60, 8 * 60 + 20, 8 * 60 + 40):
        add("1-old", "WEEK", 0, "DOWNTOWN", start, [0, 10, 15], there)
    add("1-old", "WEEK", 0, "DOWNTOWN", 6 * 60, [0, 10], there[:2])                   # stops short of 300
    for start in (17 * 60, 23 * 60 + 30, 24 * 60 + 30):                              # last one 12:30 AM
        add("1-old", "WEEK", 1, "SUBURB", start, [0, 15, 10], back)
    add("1-old", "SUN", 0, "DOWNTOWN", 10 * 60, [0, 10, 15], there)
    add("1-old", "SUN", 1, "SUBURB", 18 * 60, [0, 15, 10], back)
    add("1-new", "JAN", 0, "DOWNTOWN", 8 * 60 + 5, [0, 10, 15], there)                # next timetable period
    files = {
        "agency.txt": ["agency_name,agency_timezone", "Test Transit,America/Edmonton"],
        "routes.txt": ["route_id,route_short_name,route_long_name,route_type",
                       "1-old,T1,Test Route,3", "1-new,T1,Test Route,3", "9,T9,Never Runs,3"],
        "stops.txt": ["stop_id,stop_name", "100,Home St", "200,Middle Rd", "300,Work Av",
                      "301,Work Av", "201,Middle Rd", "101,Home St"],
        "calendar.txt": ["service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date",
                         "WEEK,1,1,1,1,1,0,0,20261201,20261231", "SUN,0,0,0,0,0,0,1,20261201,20261231",
                         "JAN,1,1,1,1,1,0,0,20270104,20270108"],
        "calendar_dates.txt": ["service_id,date,exception_type", "WEEK,20261225,2", "SUN,20261225,1"],
        "trips.txt": ["route_id,service_id,trip_id,trip_headsign,direction_id", *trips],
        "stop_times.txt": ["trip_id,arrival_time,departure_time,stop_id,stop_sequence,pickup_type", *times],
    }
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as archive:
        for name, lines in files.items():
            archive.writestr(name, "\n".join(lines) + "\n")
    return zipfile.ZipFile(buffer)


def fixture_text():
    _, files = build(feed(), CITY, TODAY)
    data = json.dumps(files["T1"], ensure_ascii=False, separators=(",", ":"))
    return ("// Made by tools/transit/test_build_timetables.py --update. Don't edit by hand.\n"
            f'let testTimetableJSON = #"""\n{data}\n"""#\n')


class BuildTests(unittest.TestCase):
    def setUp(self):
        self.index, files = build(feed(), CITY, TODAY)
        self.route = files["T1"]

    def starts(self, date):
        day = self.route["days"][self.route["dates"][date]]
        return sorted(start for _, _, starts in day for start in starts)

    def test_routes_with_the_same_number_are_joined_and_unused_ones_left_out(self):
        self.assertEqual([r["id"] for r in self.index["routes"]], ["T1"])

    def test_holidays_use_the_holiday_timetable(self):
        self.assertEqual(self.starts("20261225"), [600, 1080])
        self.assertIn(460, self.starts("20261224"))

    def test_a_published_date_without_buses_is_empty_not_missing(self):
        self.assertEqual(self.starts("20261219"), [])        # Saturday
        self.assertEqual(self.starts("20270102"), [])        # between two periods
        self.assertNotIn("20270109", self.route["dates"])    # not published

    def test_times_after_midnight_stay_on_the_evening_before(self):
        self.assertIn(24 * 60 + 30, self.starts("20261218"))

    def test_direction_lists_every_stop_in_order(self):
        names = [[self.route["stops"][i][0] for i in d["stops"]] for d in self.route["directions"]]
        self.assertEqual(names, [["100", "200", "300"], ["301", "201", "101"]])
        self.assertEqual([d["name"] for d in self.route["directions"]], ["Downtown", "Suburb"])

    def test_a_feed_that_does_not_cover_today_is_never_published(self):
        for today in (dt.date(2027, 2, 1), dt.date(2026, 11, 20)):      # ended, not started
            with self.assertRaises(SystemExit):
                build(feed(), CITY, today)

    def test_swift_tests_read_the_current_format(self):
        self.assertEqual(FIXTURE.read_text(encoding="utf-8"), fixture_text(), "run this file with --update")


if __name__ == "__main__":
    if "--update" in sys.argv:
        FIXTURE.write_text(fixture_text(), encoding="utf-8", newline="\n")
    else:
        unittest.main()
