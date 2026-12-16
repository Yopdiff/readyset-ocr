"""Turn a city's public transit timetable (GTFS) into one small JSON file per route.

    python build_timetables.py OUTPUT_FOLDER

The iPhone app downloads OUTPUT_FOLDER/calgary/index.json (list of routes) and only the
routes the user picked. Nothing else is needed: no server, no API key, no user location.

Route file (times are minutes after midnight of the service day, so 25:10 stays 1510):
  stops       [[stop number, name], ...]
  directions  [{"name": "Westbrook Station", "stops": [index into stops, in order]}]
  patterns    [{"stops": [index into stops], "noPickup": [positions where you can't get on]}]
  profiles    [[minutes from the first stop, one per position], ...]
  days        [[[pattern, profile, [start minute, ...]], ...], ...]   one entry per kind of day
  dates       {"20261225": index into days}   every date the city has published
"""
import csv
import datetime as dt
import io
import json
import re
import sys
import urllib.request
import zipfile
from collections import Counter, defaultdict
from pathlib import Path

CITIES = {
    "calgary": {
        "name": "Calgary",
        "url": "https://data.calgary.ca/download/npk7-z3bj/application%2Fx-zip-compressed",
        "attribution": "Contains information licensed under the Open Government Licence – City of Calgary.",
    },
}
VERSION = 1
TRAIN_TYPES = {"0", "1", "2"}
WEEKDAYS = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]


def rows(archive, name):
    if name not in archive.namelist():
        return
    with archive.open(name) as file:
        yield from csv.DictReader(io.TextIOWrapper(file, "utf-8-sig"))


def minutes(text):
    hours, mins, _ = text.strip().split(":")
    return int(hours) * 60 + int(mins)


def day(text):
    return dt.datetime.strptime(text, "%Y%m%d").date()


def services_by_date(archive):
    """Every published date -> the services that run that day (holidays included)."""
    running = defaultdict(set)
    for row in rows(archive, "calendar.txt"):
        date, end = day(row["start_date"]), day(row["end_date"])
        while date <= end:
            if row[WEEKDAYS[date.weekday()]] == "1":
                running[date].add(row["service_id"])
            date += dt.timedelta(days=1)
    for row in rows(archive, "calendar_dates.txt"):
        if row["exception_type"] == "1":
            running[day(row["date"])].add(row["service_id"])
        else:
            running[day(row["date"])].discard(row["service_id"])
    # dates in between with no service at all still count as published
    for offset in range((max(running) - min(running)).days):
        running[min(running) + dt.timedelta(days=offset)]
    return running


def tidy(headsign):
    words = headsign.strip().title() if headsign.isupper() else headsign.strip()
    return re.sub(r"\bCtrain\b", "CTrain", words)


def merged_order(patterns):
    """One stop list for a direction: the most used pattern, with other patterns' stops slotted in."""
    order = []
    for stops, _ in patterns.most_common():
        previous = None
        for stop in stops:
            if stop not in order:
                order.insert(order.index(previous) + 1 if previous is not None else 0, stop)
            previous = stop
    return order


def build(archive, city, today):
    if any(True for _ in rows(archive, "frequencies.txt")):
        raise SystemExit("This feed uses frequencies.txt, which this script doesn't read yet.")
    timezone = next(rows(archive, "agency.txt"))["agency_timezone"]
    running = {d: s for d, s in services_by_date(archive).items() if d >= today - dt.timedelta(days=1)}
    if not running or max(running) < today:
        raise SystemExit(f"The published timetable has already ended for {city['name']}.")

    # The same bus can appear under several route_ids (one per timetable period), so group by number.
    routes, number_of = {}, {}
    for row in rows(archive, "routes.txt"):
        number = row["route_short_name"].strip()
        number_of[row["route_id"]] = number
        routes[number] = {"name": row["route_long_name"].strip(), "train": row["route_type"] in TRAIN_TYPES}
    trips = {row["trip_id"]: row for row in rows(archive, "trips.txt")}
    stop_names = {row["stop_id"]: row["stop_name"].strip() for row in rows(archive, "stops.txt")}

    calls = defaultdict(list)
    for row in rows(archive, "stop_times.txt"):
        time = row["departure_time"] or row["arrival_time"]
        if time:
            calls[row["trip_id"]].append(
                (int(row["stop_sequence"]), row["stop_id"], minutes(time), row.get("pickup_type") == "1"))

    by_route = defaultdict(list)
    for trip_id, stops in calls.items():
        by_route[number_of[trips[trip_id]["route_id"]]].append((trips[trip_id], sorted(stops)))

    files, index = {}, []
    for number in sorted(routes, key=lambda n: (not routes[n]["train"], int(re.sub(r"\D", "", n) or 0), n)):
        stop_ids, patterns, profiles = {}, {}, {}
        per_service = defaultdict(lambda: defaultdict(set))
        directions, headsigns = defaultdict(Counter), defaultdict(Counter)
        for trip, stops in by_route.get(number, []):
            places = tuple(stop_ids.setdefault(s[1], len(stop_ids)) for s in stops)
            closed = tuple(i for i, s in enumerate(stops) if s[3])
            start = stops[0][2]
            pattern = patterns.setdefault((places, closed), len(patterns))
            profile = profiles.setdefault(tuple(s[2] - start for s in stops), len(profiles))
            per_service[trip["service_id"]][(pattern, profile)].add(start)
            directions[trip.get("direction_id", "")][places] += 1
            headsigns[trip.get("direction_id", "")][trip.get("trip_headsign", "")] += 1

        days, dates = {}, {}
        for date in sorted(running):
            services = frozenset(running[date] & per_service.keys())
            dates[date.strftime("%Y%m%d")] = days.setdefault(services, len(days))
        if not any(days):
            continue      # nothing runs on this route in the published period

        def trips_on(services):
            merged = defaultdict(set)
            for service in services:
                for key, starts in per_service[service].items():
                    merged[key] |= starts
            return [[p, q, sorted(starts)] for (p, q), starts in sorted(merged.items())]

        names = list(stop_ids)
        listed = []
        for direction in sorted(directions):
            order = merged_order(directions[direction])
            listed.append({"name": tidy(headsigns[direction].most_common(1)[0][0]) or stop_names[names[order[-1]]],
                           "stops": order})
        if len({d["name"] for d in listed}) < len(listed):      # "14 St N" both ways
            for direction in listed:
                direction["name"] += f" (to {stop_names[names[direction['stops'][-1]]]})"

        files[number] = {
            "version": VERSION, "route": number, "name": routes[number]["name"], "train": routes[number]["train"],
            "timezone": timezone, "built": today.isoformat(),
            "stops": [[stop, stop_names.get(stop, stop)] for stop in names],
            "directions": listed,
            "patterns": [{"stops": list(places), "noPickup": list(closed)} for places, closed in patterns],
            "profiles": [list(profile) for profile in profiles],
            "days": [trips_on(services) for services in days],
            "dates": dates,
        }
        index.append({"id": number, "name": routes[number]["name"], "train": routes[number]["train"]})

    if not index or any(not re.fullmatch(r"[A-Za-z0-9-]+", route["id"]) for route in index):
        raise SystemExit("Unexpected route list. Check the feed before publishing.")
    return {
        "version": VERSION, "city": city["name"], "attribution": city["attribution"], "built": today.isoformat(),
        "validFrom": min(running).isoformat(), "validTo": max(running).isoformat(), "routes": index,
    }, files


def write(folder, index, files):
    folder.mkdir(parents=True, exist_ok=True)
    for name, data in {"index": index, **files}.items():
        (folder / f"{name}.json").write_text(
            json.dumps(data, ensure_ascii=False, separators=(",", ":")), encoding="utf-8", newline="\n")


def main():
    output = Path(sys.argv[1])
    today = dt.datetime.now(dt.timezone(dt.timedelta(hours=-7))).date()
    for city_id, city in CITIES.items():
        request = urllib.request.Request(city["url"], headers={"User-Agent": "transit-timetable-builder"})
        with urllib.request.urlopen(request, timeout=300) as response:
            archive = zipfile.ZipFile(io.BytesIO(response.read()))
        index, files = build(archive, city, today)
        write(output / city_id, index, files)
        print(f"{city['name']}: {len(files)} routes, {index['validFrom']} to {index['validTo']}")


if __name__ == "__main__":
    main()
