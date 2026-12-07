import os
import random
import time
import requests

API_URL = os.environ.get("TRACKER_API_URL")
API_KEY = os.environ.get("TRACKER_API_KEY")

if not API_URL or not API_KEY:
    raise ValueError("Please set TRACKER_API_URL and TRACKER_API_KEY environment variables.")

HEADERS = {
    "Content-Type": "application/json",
    "x-api-key": API_KEY
}

VEHICLE_ID = "JEEP-MINNERIYA-01"
print(f"Starting telemetry simulation for {VEHICLE_ID}...")

for i in range(5):
    speed = random.choice([25.5, 32.0, 38.0, 48.5, 52.0])
    payload = {
        "vehicle_id": VEHICLE_ID,
        "speed": speed,
        "latitude": round(8.0150 + random.uniform(-0.01, 0.01), 6),
        "longitude": round(80.8250 + random.uniform(-0.01, 0.01), 6)
    }

    response = requests.post(API_URL, json=payload, headers=HEADERS)
    print(f"Sent Speed: {speed} km/h | Status: {response.status_code} | Response: {response.text}")
    time.sleep(3)