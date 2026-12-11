"""OpenCelliD rows become cell keys.

    docker exec -w /app dtid_backend python -m pytest test/test_cells_import.py -q
"""
from scripts.import_opencellid import parse_rows

SAMPLE = [
    "radio,mcc,net,area,cell,unit,lon,lat,range,samples,changeable,created,updated,averageSignal",
    "LTE,404,22,65010,63461449,0,73.85,18.52,1200,40,1,0,0,0",
    "CDMA,404,1,1,1,0,1,1,1,1,1,0,0,0",
    "GSM,404,05,123,456,0,73.0,18.0,100,3,1,0,0,0",
]


def test_lte_row_key_and_accuracy():
    assert next(parse_rows(SAMPLE)) == {
        "key": "lte:404:22:65010:63461449", "lat": 18.52, "lon": 73.85, "accuracy_m": 1200, "samples": 40, "radio": "lte",
    }


def test_cdma_skipped_and_mnc_has_no_leading_zero():
    keys = [r["key"] for r in parse_rows(SAMPLE)]
    assert keys == ["lte:404:22:65010:63461449", "gsm:404:5:123:456"]


def test_small_range_floored_to_300():
    assert list(parse_rows(SAMPLE))[1]["accuracy_m"] == 300
