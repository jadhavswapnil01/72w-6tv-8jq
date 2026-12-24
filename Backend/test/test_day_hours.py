"""When a place is open on a day (server/intel/plans/hours.py): a plan that stands before a closed gate is worse than none."""
from datetime import date

import pytest

from server.intel.plans.hours import light_of, open_on

MON, TUE, FRI, SAT, SUN = (date(2026, 12, d) for d in (28, 29, 25, 26, 27))
LIGHT = (411, 1084)                              # 6:51 to 18:04, Pune in December


def hm(*spans):
    """"9:00-17:30" as minutes of the day."""
    def minutes(t):
        h, m = t.split(":")
        return int(h) * 60 + int(m)
    return [tuple(minutes(t) for t in s.split("-")) for s in spans]


@pytest.mark.parametrize("day, value, is_open", [
    (MON, "Mo-Su 09:00-17:30", hm("9:00-17:30")),
    (MON, "Tu-Su 09:00-17:00; Mo off", []),
    (TUE, "Tu-Su 09:00-17:00; Mo off", hm("9:00-17:00")),
    (MON, "Tu-Su 09:00-17:00", []),
    (FRI, "24/7", hm("0:00-24:00")),
    (FRI, "09:00-17:00", hm("9:00-17:00")),
    (FRI, "Mo-Sa 10:00-13:00,14:00-18:00", hm("10:00-13:00", "14:00-18:00")),
    (FRI, "Mo-Su 05:30-12:30, 16:00-21:00", hm("5:30-12:30", "16:00-21:00")),
    (SUN, "Mo-Fr 08:00-12:00; Sa 08:00-13:00; PH off", []),
    (SAT, "Mo-Fr 08:00-12:00; Sa 08:00-13:00; PH off", hm("8:00-13:00")),
    (FRI, "sunrise-sunset", [LIGHT]),
    (FRI, "Mo-Su 18:00-02:00", hm("18:00-26:00")),
    (FRI, "Apr-Sep 08:00-18:00; Oct-Mar 09:00-17:00", hm("9:00-17:00")),
    (MON, "Mo[1] off; Mo-Su 10:00-17:00", hm("10:00-17:00")),
    (FRI, "by appointment", None),
    (FRI, "", None),
])
def test_opening_hours_as_the_map_writes_them(day, value, is_open):
    assert open_on(day, osm=value, light=LIGHT) == is_open


@pytest.mark.parametrize("day, said, is_open", [
    (MON, "9:00 am – 5:30 pm, closed on Mondays", []),
    (TUE, "9:00 am – 5:30 pm, closed on Mondays", hm("9:00-17:30")),
    (FRI, "8 AM to 6:30 PM daily", hm("8:00-18:30")),
    (FRI, "Shaniwarwada is open from 8.30 a.m. to 5.30 p.m., last entry 5 pm.", hm("8:30-17:30")),
    (FRI, "Open 24 hours", hm("0:00-24:00")),
    (FRI, "6 am to sunset", [(360, LIGHT[1])]),
    (FRI, "6:00 am – 12:00 pm and 4:00 pm – 8:30 pm", hm("6:00-12:00", "16:00-20:30")),
    (MON, "10:00 am – 5:00 pm (Tuesday to Sunday)", []),
    (SAT, "10:00 am – 5:00 pm (Tuesday to Sunday)", hm("10:00-17:00")),
    (FRI, "Mon-Fri 9-5, Sat 9-1", hm("9:00-17:00")),
    (SAT, "Mon-Fri 9-5, Sat 9-1", hm("9:00-13:00")),
    (SUN, "Mon-Fri 9-5, Sat 9-1", []),
    (SAT, "Weekdays 10 am–5 pm, weekends 9 am–6 pm", hm("9:00-18:00")),
    (FRI, "9 am to 5 pm except Fridays", []),
    (FRI, "Weekly off: Friday. 10:00 to 18:00 on other days", []),
    (MON, "Monday closed; 10:00 to 18:00", []),
    (FRI, "Open from 9 am to 5 pm. Light and sound show 7 pm to 8 pm", hm("9:00-17:00")),
    (FRI, "9 to 5 pm", hm("9:00-17:00")),
    (FRI, "4 to 8 pm", hm("16:00-20:00")),
    (FRI, "12 noon to 10 pm", hm("12:00-22:00")),
    (FRI, "Summer 8 am to 6 pm, winter 9 am to 5 pm", hm("9:00-17:00")),
    (FRI, "Open 6 am to 6 pm in winter and 5 am to 7 pm in summer", hm("6:00-18:00")),
    (FRI, "10 am to 7 pm (Oct to Mar), 10 am to 8 pm (Apr to Sep)", hm("10:00-19:00")),
    (FRI, "Usually 7:30 am - 8 pm, but closed 12-4 pm", hm("7:30-12:00", "16:00-20:00")),
    (FRI, "Open every day except Monday from 9 to 5", hm("9:00-17:00")),
    (FRI, "0900-1700 hrs", hm("9:00-17:00")),
    (FRI, "Saturday market from 7 am to 2 pm", []),
    (SAT, "10 am to 5 pm on weekdays, till 7 pm on weekends", None),
    (SAT, "Closed on second and fourth Saturdays", None),
    (TUE, "Closed on Mondays", None),                             # open, but nobody says from when
    (FRI, "Entry 25 rupees, takes 30-45 minutes", None),
    (FRI, "Open daily from 9 am", None),
])
def test_opening_hours_as_people_write_them(day, said, is_open):
    assert open_on(day, texts=[said], light=LIGHT) == is_open


def test_when_the_sun_rises_and_sets():
    pune, kohima = light_of(18.52, 73.86, FRI), light_of(25.67, 94.11, date(2026, 6, 21))
    assert abs(pune[0] - (7 * 60 + 4)) <= 4 and abs(pune[1] - (18 * 60 + 5)) <= 4
    assert kohima[0] < 4 * 60 + 40 and kohima[1] > 18 * 60


def test_a_closing_day_from_one_source_and_the_hours_from_another():
    both = ["The museum is closed on Mondays.", "10 am to 5 pm"]
    assert open_on(MON, texts=both) == [] and open_on(TUE, texts=both) == hm("10:00-17:00")
    assert open_on(MON, osm="Mo-Su 10:00-17:00", texts=both[:1]) == []         # a closed door counts more than an open one
    assert open_on(TUE, osm="Mo-Su 11:00-17:00", texts=both) == hm("10:00-17:00")      # the guide is read before the map
    assert open_on(FRI, texts=["Saturday and Sunday 9 am to 6 pm", "Weekdays 10 am to 5 pm"]) == hm("10:00-17:00")
