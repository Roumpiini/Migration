#!/bin/zsh

# Destination-tenant Jamf policy. Triggers: Enrollment Complete, Recurring Check-in, custom "privilege-cleanup". Frequency: Ongoing.

MARKER="/Library/Application Support/NewMigrationPrivilege/pending"
[[ $EUID -eq 0 ]] || exit 1
[[ -f "$MARKER" ]] || exit 0
IFS=$'\t' read -r account account_uid < "$MARKER" || exit 1
[[ -n "$account" && "$account_uid" == <-> ]] || exit 1
[[ "$(/usr/bin/id -u "$account")" == "$account_uid" ]] || exit 1

# Running under the Destunation Jamf agent already proves most of this; keep the cheap checks.
[[ "$(/usr/bin/profiles status -type enrollment)" == *"MDM enrollment: Yes"* ]] || { echo "MDM not enrolled; keeping admin."; exit 1; }
TARGET="${4%/}"   # policy parameter 4 = this Jamf instance URL
[[ -n "$TARGET" ]] || exit 1
server=$(/usr/bin/defaults read /Library/Preferences/com.jamfsoftware.jamf jss_url) || exit 1
[[ "${server%/}" == "$TARGET" ]] || { echo "Wrong JSS; keeping admin."; exit 1; }
/usr/local/bin/jamf checkJSSConnection >/dev/null || exit 1

if [[ " $(/usr/bin/id -G "$account") " == *" 80 "* ]]; then
    /usr/sbin/dseditgroup -o edit -d "$account" -t user admin || exit 1
fi
[[ " $(/usr/bin/id -G "$account") " != *" 80 "* ]] || exit 1
/bin/rm -f "$MARKER" || exit 1
/usr/bin/logger -t JamfMigration "Verified standard privileges for $account"
echo "Verified standard privileges for $account"