import requests
import time

JAMF_URL = "https://domain.jamfcloud.com"

CLIENT_ID = ""
CLIENT_SECRET = ""


OLD_DOMAIN = "@old.com"
NEW_DOMAIN = "@new.com"


def get_access_token():
    response = requests.post(
        f"{JAMF_URL}/api/v1/oauth/token",
        headers={
            "Content-Type": "application/x-www-form-urlencoded"
        },
        data={
            "client_id": CLIENT_ID,
            "client_secret": CLIENT_SECRET,
            "grant_type": "client_credentials"
        },
        timeout=30
    )

    response.raise_for_status()
    return response.json()["access_token"]


TOKEN = get_access_token()

headers = {
    "Authorization": f"Bearer {TOKEN}",
    "Accept": "application/json"
}

update_headers = {
    "Authorization": f"Bearer {TOKEN}",
    "Accept": "application/json",
    "Content-Type": "application/json"
}

page = 0
page_size = 100

found = 0
updated = 0
failed = 0

print("Starting Jamf user email migration...")
print(f"{OLD_DOMAIN} -> {NEW_DOMAIN}")
print("-" * 60)

while True:

    # Get computers from Jamf
    r = requests.get(
        f"{JAMF_URL}/api/v1/computers-inventory",
        headers=headers,
        params={
            "section": "USER_AND_LOCATION",
            "page": page,
            "page-size": page_size
        },
        timeout=30
    )

    if not r.ok:
        print("Inventory request failed.")
        print("HTTP status:", r.status_code)
        print("Jamf response:", r.text)
        r.raise_for_status()

    data = r.json()
    computers = data.get("results", [])

    if not computers:
        break

    print(f"\nProcessing page {page + 1}...")

    for computer in computers:

        computer_id = computer.get("id")
        user = computer.get("userAndLocation") or {}
        email = user.get("email")

        # Ignore empty email addresses
        if not email:
            continue

        # Only change addresses ending EXACTLY with @old.com
        if not email.lower().endswith(OLD_DOMAIN):
            continue

        found += 1

        # Keep everything before @ unchanged
        new_email = (
            email[:-len(OLD_DOMAIN)]
            + NEW_DOMAIN
        )

        print(
            f"[{computer_id}] "
            f"{email} -> {new_email}"
        )

        update_url = (
            f"{JAMF_URL}/api/v1/"
            f"computers-inventory-detail/{computer_id}"
        )

        payload = {
            "userAndLocation": {
                "email": new_email
            }
        }

        try:
            response = requests.patch(
                update_url,
                headers=update_headers,
                json=payload,
                timeout=30
            )

            if response.ok:
                updated += 1
                print("    SUCCESS")

            else:
                failed += 1
                print(
                    f"    FAILED: HTTP "
                    f"{response.status_code}"
                )

                if response.text:
                    print(
                        f"    Response: "
                        f"{response.text}"
                    )

        except requests.RequestException as e:
            failed += 1
            print(f"    FAILED: {e}")

        # Small delay between updates
        time.sleep(0.2)

    page += 1


print("\n" + "=" * 60)
print("MIGRATION COMPLETE")
print("=" * 60)

print(f"Matching computers : {found}")
print(f"Successfully updated: {updated}")
print(f"Failed             : {failed}")

print("=" * 60)
