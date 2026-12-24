"""A person who is deleted is gone everywhere: every table of the intelligence database that holds something of somebody is emptied by a
fresh start and by "Delete account"."""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def test_no_table_about_a_person_is_forgotten():
    models = (ROOT / "Backend/server/intel/models.py").read_text(encoding="utf-8")
    about = {}
    for name, body in re.findall(r"^class (\w+)\(IntelBase\):\n(.*?)(?=^class |^[A-Z_]+ = |\Z)", models, re.S | re.M):
        if re.search(r"^    user_id = Column", body, re.M):
            about[name] = re.search(r'__tablename__ = "(\w+)"', body).group(1)
    assert {"ChatTurn", "Observation", "Trip"} <= set(about)
    wiped = re.search(r"^PG_TABLES=\((.*?)\)", (ROOT / "ops/deploy/fresh_start.sh").read_text(encoding="utf-8"), re.M).group(1).split()
    assert set(about.values()) <= set(wiped)
    deleted = re.search(r"for m in \((ChatTurn[^)]*)\)", (ROOT / "Backend/server/routers/auth.py").read_text(encoding="utf-8")).group(1)
    assert set(about) <= set(re.split(r",\s*", deleted))
