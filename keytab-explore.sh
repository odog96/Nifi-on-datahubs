#!/bin/bash

# =============================================================================
# Get Hive Keytab Script
# Using the exact pattern from your working script
# =============================================================================

# --- Configuration ---
DATAMART_HOSTS_FILE="hive-node-list.txt"
SSH_KEY="$HOME/.ssh/cloudera-datahub-key"
SSH_USER="ozarate"
KEYTAB_FILE="hive.keytab"

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# --- Functions ---
print_status() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

# --- Pre-flight Checks ---
print_status "Running pre-flight checks..."
[ ! -f "$DATAMART_HOSTS_FILE" ] && { print_error "Datamart hosts file not found: $DATAMART_HOSTS_FILE"; exit 1; }
[ ! -f "$SSH_KEY" ] && { print_error "SSH key not found: $SSH_KEY"; exit 1; }

DATAMART_HOST=$(head -1 "$DATAMART_HOSTS_FILE")
print_status "Target data mart host: $DATAMART_HOST"

# --- Prompt for Sudo Password (EXACTLY like your working script) ---
read -s -p "Enter sudo password for '$SSH_USER' on data mart host: " DATAMART_SUDO_PASSWORD
echo
echo

# --- Get Hive Keytab ---
print_status "Finding and copying Hive keytab on data mart host..."

REMOTE_SCRIPT=$(cat <<'EOF'
set -e

echo "[REMOTE] Searching for HiveServer2 keytab..."

# Find the HiveServer2 keytab
HIVESERVER2_KEYTAB=$(echo "DATAMART_SUDO_PASSWORD" | sudo -S find /var/run/cloudera-scm-agent/process/ -path "*HIVESERVER2*/hive.keytab" 2>/dev/null | tail -1)

if [ -z "$HIVESERVER2_KEYTAB" ]; then
    echo "[REMOTE ERROR] No HiveServer2 keytab found"
    exit 1
fi

echo "[REMOTE] Found keytab: $HIVESERVER2_KEYTAB"

# Copy it to /tmp
echo "[REMOTE] Copying keytab to /tmp/hive.keytab..."
echo "DATAMART_SUDO_PASSWORD" | sudo -S cp "$HIVESERVER2_KEYTAB" /tmp/hive.keytab
echo "DATAMART_SUDO_PASSWORD" | sudo -S chmod 644 /tmp/hive.keytab
echo "DATAMART_SUDO_PASSWORD" | sudo -S chown SSH_USER:SSH_USER /tmp/hive.keytab

# List principals in the keytab
echo "[REMOTE] Principals in keytab:"
klist -kt /tmp/hive.keytab 2>/dev/null | grep -v "^Keytab" | grep -v "^KVNO" | grep -v "^----" | head -20

# Get the Kerberos realm
REALM=$(grep 'default_realm' /etc/krb5.conf | awk '{print $3}' | head -1)
echo "[REMOTE] Kerberos Realm: $REALM"

# Test the keytab
echo "[REMOTE] Testing keytab authentication..."
FIRST_PRINCIPAL=$(klist -kt /tmp/hive.keytab | grep -v "^Keytab" | grep -v "^KVNO" | grep -v "^----" | head -1 | awk '{print $4}')
echo "[REMOTE] Using principal: $FIRST_PRINCIPAL"

kinit -kt /tmp/hive.keytab "$FIRST_PRINCIPAL"
if [ $? -eq 0 ]; then
    echo "[REMOTE] Keytab test successful!"
    klist | head -10
    kdestroy 2>/dev/null || true
else
    echo "[REMOTE WARNING] Could not test keytab (may still be valid)"
fi

echo "[REMOTE] Keytab ready at: /tmp/hive.keytab"
EOF
)

# Replace placeholders in the script (EXACTLY like your working script)
REMOTE_SCRIPT="${REMOTE_SCRIPT//SSH_USER/$SSH_USER}"
REMOTE_SCRIPT="${REMOTE_SCRIPT//DATAMART_SUDO_PASSWORD/$DATAMART_SUDO_PASSWORD}"

# Execute the remote script (EXACTLY like your working script)
echo "$REMOTE_SCRIPT" | ssh -i "$SSH_KEY" "${SSH_USER}@${DATAMART_HOST}" "/bin/bash -s"

if [ $? -ne 0 ]; then
    print_error "Failed to get keytab on data mart host"
    exit 1
fi

# --- Copy Keytab Locally ---
print_status "Copying keytab to local directory..."

scp -i "$SSH_KEY" "${SSH_USER}@${DATAMART_HOST}:/tmp/hive.keytab" "./${KEYTAB_FILE}" 2>/dev/null
if [ $? -ne 0 ]; then
    print_error "Failed to copy keytab file"
    exit 1
fi

# --- Copy krb5.conf for reference ---
print_status "Copying krb5.conf for reference..."
scp -i "$SSH_KEY" "${SSH_USER}@${DATAMART_HOST}:/etc/krb5.conf" "./krb5.conf" 2>/dev/null
if [ $? -ne 0 ]; then
    print_warning "Failed to copy krb5.conf (not critical)"
fi

# --- Verify Local Files ---
print_status "Verifying gathered assets:"
echo "Files in current directory:"
ls -la "$KEYTAB_FILE" krb5.conf 2>/dev/null | awk '{print "  " $9 " (" $5 " bytes, " $1 ")"}'

if [ -f "$KEYTAB_FILE" ]; then
    echo
    print_status "Keytab principals:"
    klist -kt "$KEYTAB_FILE" 2>/dev/null | grep -v "^Keytab" | grep -v "^KVNO" | grep -v "^----" | head -10 || echo "  (klist not available locally)"
fi

print_status "Hive keytab retrieved successfully!"
echo
print_status "You can now update your main gather script to use this keytab"

# Clean up sensitive variables
unset DATAMART_SUDO_PASSWORD