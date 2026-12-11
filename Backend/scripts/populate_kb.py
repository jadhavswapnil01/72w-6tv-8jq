import requests
import os

API_BASE = "http://localhost:8000"

# Absolute path to your Pune KB file
PUNE_KB_PATH = r"C:\Users\swapn\Downloads\pune.json"

# Safety check
if not os.path.exists(PUNE_KB_PATH):
    raise FileNotFoundError(f"Pune KB file not found at {PUNE_KB_PATH}")

with open(PUNE_KB_PATH, "rb") as f:
    response = requests.post(
        f"{API_BASE}/knowledge-base/upload",
        data={
            "city_name": "Pune",
            "description": "Comprehensive Pune tourist & safety knowledge base (v3.0)"
        },
        files={
            "file": f
        }
    )

print("Status Code:", response.status_code)
print("Response:", response.text)
