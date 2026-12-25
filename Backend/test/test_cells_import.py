"""OpenCelliD's towers become cell keys as phones know them.

    docker exec -w /app dtid_backend python -m pytest test/test_cells_import.py -q
"""
from server.cells.seed import rows_of

LTE = {"radio": "LTE", "mcc": 404, "mnc": 22, "lac": 65010, "cellid": 63461449, "lat": 18.52, "lon": 73.85, "range": 1200, "samples": 40}
SAMPLE = [LTE, {**LTE, "radio": "CDMA"}, {**LTE, "radio": "GSM", "mnc": "05", "lac": 123, "cellid": 456, "range": 0}]


def test_keys_and_accuracy():
    lte, gsm = rows_of(SAMPLE)                                       # phones never key CDMA
    assert (lte["key"], lte["accuracy_m"], lte["samples"]) == ("lte:404:22:65010:63461449", 1200, 40)
    assert (gsm["key"], gsm["accuracy_m"]) == ("gsm:404:5:123:456", 800)     # rounded to about a kilometre: never said to be exact
