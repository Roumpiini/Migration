import csv
import requests
import time

API_KEY = ""
CSV_FILE = "atlassian.csv"

headers = {
    "Authorization": f"Bearer {API_KEY}",
    "Accept": "application/json",
    "Content-Type": "application/json"
}

with open(CSV_FILE, newline="", encoding="utf-8-sig") as f:
    reader = csv.DictReader(f)

    for row in reader:
        account_id = row["account_id"].strip()
        old_email = row["old_email"].strip()
        new_email = row["new_email"].strip()

        url = f"https://api.atlassian.com/users/{account_id}/manage/email"

        r = requests.put(
            url,
            headers=headers,
            json={"email": new_email},
            timeout=30
        )

        if r.status_code == 204:
            print(f"OK: {old_email} -> {new_email}")
        else:
            print(f"FAIL: {old_email} -> {new_email} | {r.status_code} | {r.text}")

        time.sleep(0.2)