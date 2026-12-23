"""A statement about the town belongs to the town, not to a lake that carries its name (design section 14)."""
from types import SimpleNamespace as N

import pytest

from server.intel.kb.build import RULES, stages_due
from server.intel.kb.facts import PlaceIndex

OOTY = N(name="Ooty", aliases=["Udhagamandalam", "Ootacamund"], state="Tamil Nadu")
PLACES = [N(id=i, name=n, aliases=a, popularity=p) for i, (n, a, p) in enumerate([
    ("Ooty Lake", [], .9), ("Government Botanical Garden, Ooty", ["Botanical Gardens"], .8), ("Udhagamandalam railway station", [], .4),
    ("St. Stephen's Church", [], .5), ("Doddabetta Peak", ["Doddabetta"], .7), ("Ooty Boat House", [], .6)])]
INDEX = PlaceIndex(PLACES, OOTY)


@pytest.mark.parametrize("said,town,place", [
    ("Ooty", True, None), ("Udhagamandalam", True, None), ("Ooty, Tamil Nadu", True, None), ("Ooty town", True, None),
    ("Ooty Lake", False, "Ooty Lake"), ("Botanical Garden", False, "Government Botanical Garden, Ooty"),
    ("St Stephen's Church, Ooty", False, "St. Stephen's Church"), ("Doddabetta", False, "Doddabetta Peak"),
    ("Coimbatore Airport", False, None), ("Boat House", False, "Ooty Boat House")])
def test_the_town_is_not_the_lake(said, town, place):
    assert INDEX.is_town(said) == town
    found = None if town else INDEX.find(said)
    assert (found.name if found else None) == place


def test_facts_hung_on_the_wrong_place_are_found_and_the_others_stay():
    lake, peak = PLACES[0], PLACES[4]
    assert INDEX.misplaced(N(text="Ooty can be reached by the Nilgiri Mountain Railway from Mettupalayam."), lake)
    assert not INDEX.misplaced(N(text="Ooty Lake was dug in 1824."), lake)
    assert not INDEX.misplaced(N(text="Entry is 50 rupees for adults."), lake)               # names nothing: it stays
    assert not INDEX.misplaced(N(text="Doddabetta is 10 km from Ooty."), peak)


def test_towns_read_by_the_old_rules_are_read_again_once():
    from datetime import datetime, timezone
    now = datetime.now(timezone.utc).isoformat()
    meta = {"kb_skeleton_at": now, "kb_text_facts_at": now, "kb_discover_at": now, "kb_essentials": {}}
    old, new = N(meta=meta, kb_status="ready"), N(meta=meta | {"kb_rules": RULES}, kb_status="ready")
    assert "skeleton" in stages_due(old) and "text" in stages_due(old)
    assert stages_due(new) == []
    assert stages_due(N(meta=new.meta | {"kb_unwritten": 2}, kb_status="ready")) == ["guide"]      # no model had time for them
