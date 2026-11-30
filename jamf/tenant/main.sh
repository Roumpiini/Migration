#!/bin/zsh
# Jamf Pro migration

# Jamf policy parameters: $4 = full enrollment (UIE) URL, $5 = Wi-Fi profile keyword
NEW_JAMF_UIE_URL="$4"
WIFI_PROFILE_KEYWORD="$5"
TARGET_HOST=${${NEW_JAMF_UIE_URL#https://}%%/*}
TARGET_RE="https://${TARGET_HOST//./[.]}([/[:space:]<]|\$)"
WIFI_PROFILE_PATH="/Users/Shared/WIFI.mobileconfig"
DIALOG_BIN="/usr/local/bin/dialog"
CLEANUP_TRIGGER="privilege-cleanup"   # custom trigger of the destination-tenant cleanup policy
LOG_DIR="/Library/Logs/NewMigration"
STATE="/Library/Application Support/NewMigrationPrivilege"
MARKER="$STATE/pending"

if [[ $EUID -ne 0 ]]; then echo "[-] Must be run as root."; exit 1; fi
[[ "$NEW_JAMF_UIE_URL" == https://* && -n "$WIFI_PROFILE_KEYWORD" ]] || { echo "[-] Missing policy parameters \$4 (URL) / \$5 (Wi-Fi keyword)."; exit 1; }
/bin/mkdir -p "$LOG_DIR" && /bin/chmod 755 "$LOG_DIR" || exit 1
DIALOG_CMD_FILE="$LOG_DIR/dialog.cmd"
(umask 077; : > "$LOG_DIR/migration.log")
: > "$DIALOG_CMD_FILE"
exec >> "$LOG_DIR/migration.log" 2>&1
echo "=== Migration started at $(date) ==="

LOGGED_IN_USER=$(scutil <<< "show State:/Users/ConsoleUser" | awk '/Name :/ && ! /loginwindow/ {print $3}')
if [[ -z "$LOGGED_IN_USER" || "$LOGGED_IN_USER" == "root" ]]; then
    echo "[!] No GUI user logged in. Exiting."; exit 1
fi
if /bin/launchctl print system/com.new.migration.privilege-cleanup >/dev/null 2>&1 || [[ -e /Library/LaunchDaemons/com.new.migration.privilege-cleanup.plist ]]; then
    echo "[-] Previous watchdog detected; IT must reconcile it first."; exit 1
fi
# A pending marker for the same user is fine (retry); for another user it is not!
if [[ -f "$MARKER" && "$(/usr/bin/cut -f1 "$MARKER")" != "$LOGGED_IN_USER" ]]; then
    echo "[-] Pending migration for another user; contact IT."; exit 1
fi
[[ -f "$DIALOG_BIN" ]] || { echo "[-] swiftDialog missing; refusing unattended migration."; exit 1; }

is_admin() { local g; g=$(/usr/bin/id -G "$1") || return 2; [[ " $g " == *" 80 "* ]]; }
prepare_marker() {
    /bin/mkdir -p "$STATE" && /usr/sbin/chown root:wheel "$STATE" && /bin/chmod 700 "$STATE" || return 1
    (umask 077; printf '%s\t%s\n' "$LOGGED_IN_USER" "$(/usr/bin/id -u "$LOGGED_IN_USER")" > "$MARKER")
}
update_dialog() { echo "$1" >> "$DIALOG_CMD_FILE"; }
item() { update_dialog "listitem: index: $1, status: $2, text: $3"; }
# Keeps temporary admin and the marker; the destination-tenant policy demotes once enrolled.
fail() {
    echo "[-] $1"
    update_dialog "message: **$1**\n\nPlease contact IT."
    update_dialog "button1text: Close"; update_dialog "button1: enable"
    exit 1
}
wait_until() { local end=$((SECONDS + $1)); shift; until "$@"; do (( SECONDS < end )) || return 1; sleep 5; done }
wifi_installed() { /usr/sbin/system_profiler SPConfigurationProfileDataType | /usr/bin/grep -qi "$WIFI_PROFILE_KEYWORD"; }
net_up() { /sbin/ping -c 1 -t 3 8.8.8.8 >/dev/null 2>&1; }
mdm_removed() { [[ "$(/usr/bin/profiles status -type enrollment)" == *"MDM enrollment: No"* ]]; }
target_enrolled() { /usr/sbin/system_profiler SPConfigurationProfileDataType -xml | /usr/bin/grep -Eiq "$TARGET_RE"; }

# START DIALOG
sudo -u "$LOGGED_IN_USER" "$DIALOG_BIN" \
    --title "Mac Management Migration" \
    --message "Your Mac is ready to migrate to the new management system. Please save your work, then click **Start Migration** when ready." \
    --icon "gearshape.2" --ontop --width 650 --height 400 \
    --button1text "Start Migration"
if [[ $? -ne 0 ]]; then echo "[!] Migration cancelled."; exit 1; fi

is_admin "$LOGGED_IN_USER"; ADMIN_RC=$?
if [[ $ADMIN_RC -eq 1 ]]; then
    prepare_marker && /usr/sbin/dseditgroup -o edit -a "$LOGGED_IN_USER" -t user admin && is_admin "$LOGGED_IN_USER" \
        || { /bin/rm -f "$MARKER"; echo "[-] Elevation failed."; exit 1; }
elif [[ $ADMIN_RC -ne 0 ]]; then
    echo "[-] Cannot verify admin membership."; exit 1
fi
echo "[+] Starting migration for $LOGGED_IN_USER."

sudo -u "$LOGGED_IN_USER" "$DIALOG_BIN" \
    --title "Mac Management Migration" \
    --message "Migrating your device to the new management system. Please follow any on-screen prompts." \
    --icon "gearshape.2" --ontop --moveable --width 650 --height 550 \
    --listitem "Install Persistent Wi-Fi Profile" \
    --listitem "Verify Network (Wi-Fi) Connection" \
    --listitem "Close Safari Browser" \
    --listitem "Remove Old Management Profiles" \
    --listitem "Download New Enrollment Profile" \
    --listitem "Install Profile in System Settings" \
    --listitem "Initialize Jamf Management Framework" \
    --listitem "Verify FileVault & Security Keys" \
    --listitem "Remove Old Support Application" \
    --button1text "Migrating..." --button1disabled \
    --commandfile "$DIALOG_CMD_FILE" &
sleep 2
for i in {0..8}; do update_dialog "listitem: index: $i, status: wait"; done

# 1: WI-FI PROFILE (must be root-owned; /Users/Shared is sticky so users cannot replace it)
if [[ -f "$WIFI_PROFILE_PATH" && "$(/usr/bin/stat -f %Su "$WIFI_PROFILE_PATH")" == root ]]; then
    update_dialog "message: **Action Required:** \n\nTo keep your internet during the migration, update your Wi-Fi settings.\n\n1. Double-click the **Wi-Fi Profile** in System Settings.\n2. Click **Install...** and enter your password."
    item 0 wait "Waiting for Wi-Fi Profile..."
    open "$WIFI_PROFILE_PATH"; sleep 2
    sudo -u "$LOGGED_IN_USER" open "x-apple.systempreferences:com.apple.Profiles-Settings.extension"
    wait_until 900 wifi_installed || fail "Wi-Fi profile was not installed in time."
    item 0 success "Install Persistent Wi-Fi Profile"
else
    echo "[-] Wi-Fi profile missing or not root-owned; skipping."
    item 0 error "Wi-Fi Profile Missing (Skipped)"
fi

# NETWORK
item 1 wait "Checking connection..."
net_up || update_dialog "message: **Action Required:** No internet connection.\n\nPlease connect to **Wi-Fi** or plug in Ethernet."
wait_until 600 net_up || fail "No network connection."
update_dialog "message: Migrating your device to the new management system. Please follow any on-screen prompts."
item 1 success "Network Verified"

# SAFARI
item 2 wait "Closing Safari..."
osascript -e 'tell application "Safari" to quit' 2>/dev/null; sleep 5
item 2 success "Close Safari Browser"

# REMOVE OLD JAMF
update_dialog "message: Removing old configuration profiles. Your internet connection should remain stable."
item 3 wait "Removing framework..."
if [[ -x /usr/local/bin/jamf ]]; then
    /usr/local/bin/jamf policy -event migration; sleep 5
    /usr/local/bin/jamf removeFramework
fi
wait_until 300 mdm_removed || fail "Old MDM profile was not removed in time."
rm -rf /usr/local/jamf "/Library/Application Support/JAMF"
rm -f /Library/LaunchDaemons/com.jamfsoftware.* /Library/Preferences/com.jamfsoftware.*
sleep 5
item 3 success "Remove Old Management Profiles"

# USER-INITIATED ENROLLMENT
item 4 wait "Launching Safari..."
sudo -u "$LOGGED_IN_USER" open -a "Safari" "$NEW_JAMF_UIE_URL"; sleep 8
item 4 success "Download New Enrollment Profile"
update_dialog "message: **Action Required:** System Settings has opened again.\n\n1. Click the **Jamf Enrollment Profile** under 'Downloaded'.\n2. Click **Install...** and enter your **Local Mac Password**."
item 5 wait "Awaiting User Actions..."
sudo -u "$LOGGED_IN_USER" open "x-apple.systempreferences:com.apple.Profiles-Settings.extension"
wait_until 1800 target_enrolled || fail "Enrollment was not completed in time."
update_dialog "message: Profile verified. Proceeding with system setup..."
item 5 success "Install Profile in System Settings"

# JAMF FRAMEWORK
item 6 wait "Downloading management tools..."
wait_until 120 test -x /usr/local/bin/jamf || fail "Jamf framework did not install."
/usr/local/bin/jamf manage; sleep 5
/usr/local/bin/jamf policy
item 6 success "Initialize Jamf Management Framework"

# FILEVAULT / INVENTORY
item 7 wait "Auditing security parameters..."
if [[ "$(fdesetup status)" == "FileVault is On." ]]; then
    /usr/local/bin/jamf recon -endUsername "$LOGGED_IN_USER" -realname "$(id -F "$LOGGED_IN_USER")" -email "${LOGGED_IN_USER}@abtasty.com"
    sleep 5
fi
item 7 success "Verify FileVault & Security Keys"

# SUPPORT APP
item 8 wait "Removing legacy Support App..."
killall Support 2>/dev/null
rm -rf "/Applications/Support.app"
item 8 success "Remove Old Support Application"

# PRIVILEGE CLEANUP (runs the destination-tenant policy; same logic as its check-in run)
/usr/local/bin/jamf policy -event "$CLEANUP_TRIGGER"
if [[ -f "$MARKER" ]]; then
    echo "[!] Marker still present; the cleanup policy will retry at check-in."
    update_dialog "message: **Migration complete.** Standard access will be applied automatically shortly."
else
    echo "[+] Migration finished."
    update_dialog "message: **Success!** Your Mac has migrated to the new environment. You can close this window."
fi
update_dialog "button1text: Close"; update_dialog "button1: enable"
exit 0