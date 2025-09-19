#!/bin/bash

# =============================================================================
# Data Mart Asset Gathering Script
# 
# Connects to data mart cluster to gather:
# 1. Hadoop/Hive configuration files
# 2. The existing Hive service keytab (for NiFi Hive connection)
# 3. Kerberos realm information
#****************************************************************************
# (C) Cloudera, Inc. 2020-2025
#  All rights reserved.
#
#  Applicable Open Source License: GNU Affero General Public License v3.0
#
#  NOTE: Cloudera open source products are modular software products
#  made up of hundreds of individual components, each of which was
#  individually copyrighted.  Each Cloudera open source product is a
#  collective work under U.S. Copyright Law. Your license to use the
#  collective work is as provided in your written agreement with
#  Cloudera.  Used apart from the collective work, this file is
#  licensed for your use pursuant to the open source license
#  identified above.
#
#  This code is provided to you pursuant a written agreement with
#  (i) Cloudera, Inc. or (ii) a third-party authorized to distribute
#  this code. If you do not have a written agreement with Cloudera nor
#  with an authorized and properly licensed third party, you do not
#  have any rights to access nor to use this code.
#
#  Absent a written agreement with Cloudera, Inc. (“Cloudera”) to the
#  contrary, A) CLOUDERA PROVIDES THIS CODE TO YOU WITHOUT WARRANTIES OF ANY
#  KIND; (B) CLOUDERA DISCLAIMS ANY AND ALL EXPRESS AND IMPLIED
#  WARRANTIES WITH RESPECT TO THIS CODE, INCLUDING BUT NOT LIMITED TO
#  IMPLIED WARRANTIES OF TITLE, NON-INFRINGEMENT, MERCHANTABILITY AND
#  FITNESS FOR A PARTICULAR PURPOSE; (C) CLOUDERA IS NOT LIABLE TO YOU,
#  AND WILL NOT DEFEND, INDEMNIFY, NOR HOLD YOU HARMLESS FOR ANY CLAIMS
#  ARISING FROM OR RELATED TO THE CODE; AND (D)WITH RESPECT TO YOUR EXERCISE
#  OF ANY RIGHTS GRANTED TO YOU FOR THE CODE, CLOUDERA IS NOT LIABLE FOR ANY
#  DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, PUNITIVE OR
#  CONSEQUENTIAL DAMAGES INCLUDING, BUT NOT LIMITED TO, DAMAGES
#  RELATED TO LOST REVENUE, LOST PROFITS, LOSS OF INCOME, LOSS OF
#  BUSINESS ADVANTAGE OR UNAVAILABILITY, OR LOSS OR CORRUPTION OF
#  DATA.
#

# --- Configuration ---
DATAMART_HOSTS_FILE="hive-node-list.txt"
SSH_KEY="$HOME/.ssh/cloudera-datahub-key"
SSH_USER="ozarate"
KEYTAB_FILE="hive.keytab"  # We are targeting the hive service keytab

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

# --- Prompt for Sudo Password ---
# We only need the sudo password, not the Kerberos password, since we are copying an existing keytab.
read -s -p "Enter sudo password for '$SSH_USER' on data mart host: " DATAMART_SUDO_PASSWORD
echo
echo

# --- Gather Configuration Files ---
print_status "Copying Hadoop/Hive configuration files..."
scp -i "$SSH_KEY" "${SSH_USER}@${DATAMART_HOST}:/etc/hadoop/conf/core-site.xml" . >/dev/null 2>&1
if [ $? -ne 0 ]; then
    print_error "Failed to copy core-site.xml"
    exit 1
fi
scp -i "$SSH_KEY" "${SSH_USER}@${DATAMART_HOST}:/etc/hive/conf/hive-site.xml" . >/dev/null 2>&1
if [ $? -ne 0 ]; then
    print_error "Failed to copy hive-site.xml"
    exit 1
fi
print_status "Configuration files copied successfully"

# --- Get Hive Keytab ---
print_status "Finding and copying the Hive service keytab on data mart host..."

REMOTE_SCRIPT=$(cat <<'EOF'
set -e

# Get the Kerberos realm
REALM=$(grep 'default_realm' /etc/krb5.conf | awk '{print $3}' | head -1)
if [ -z "$REALM" ]; then
    echo "[REMOTE ERROR] Could not determine Kerberos realm" >&2
    exit 1
fi
echo "[REMOTE] Kerberos Realm: $REALM"

# Find the HiveServer2 keytab file (usually in a cloudera-scm-agent process directory)
echo "[REMOTE] Searching for HiveServer2 keytab..."
# CORRECTED LINE: Removed the extra "-print" which caused two lines of output.
HIVE_KEYTAB_PATH=$(echo "DATAMART_SUDO_PASSWORD" | sudo -S find /var/run/cloudera-scm-agent/process -name '*-HIVESERVER2' -type d -exec find {} -name 'hive.keytab' \; -quit 2>/dev/null)

if [ -z "$HIVE_KEYTAB_PATH" ]; then
    echo "[REMOTE ERROR] Could not find the HiveServer2 keytab file." >&2
    echo "[REMOTE] Please check if the HiveServer2 service is running." >&2
    exit 1
fi
echo "[REMOTE] Found keytab at: $HIVE_KEYTAB_PATH"

# Copy the keytab to a temporary, accessible location
echo "[REMOTE] Copying keytab to /tmp/KEYTAB_FILE..."
echo "DATAMART_SUDO_PASSWORD" | sudo -S cp "$HIVE_KEYTAB_PATH" "/tmp/KEYTAB_FILE"
echo "DATAMART_SUDO_PASSWORD" | sudo -S chown SSH_USER:SSH_USER "/tmp/KEYTAB_FILE"
chmod 600 "/tmp/KEYTAB_FILE"

# Extract the principal from the keytab and test it
echo "[REMOTE] Testing the copied keytab..."
PRINCIPAL=$(klist -kt "/tmp/KEYTAB_FILE" | grep -v 'HTTP/' | grep "@$REALM" | awk '{print $4}' | head -1)

if [ -z "$PRINCIPAL" ]; then
    echo "[REMOTE ERROR] Could not extract a valid principal from the keytab." >&2
    exit 1
fi
echo "[REMOTE] Using principal for testing: $PRINCIPAL"

kinit -kt "/tmp/KEYTAB_FILE" "$PRINCIPAL"
if [ $? -eq 0 ]; then
    echo "[REMOTE] Keytab test successful!"
    echo "[REMOTE] Ticket details:"
    klist | head -5
    kdestroy 2>/dev/null || true
    
    echo "[REMOTE] ================================"
    echo "[REMOTE] Summary:"
    echo "[REMOTE]   Realm: $REALM"
    echo "[REMOTE]   Principal: $PRINCIPAL"
    echo "[REMOTE]   Keytab ready at: /tmp/KEYTAB_FILE"
else
    echo "[REMOTE ERROR] Keytab test failed for principal $PRINCIPAL" >&2
    exit 1
fi
EOF
)

# Replace placeholders in the script
REMOTE_SCRIPT="${REMOTE_SCRIPT//SSH_USER/$SSH_USER}"
REMOTE_SCRIPT="${REMOTE_SCRIPT//DATAMART_SUDO_PASSWORD/$DATAMART_SUDO_PASSWORD}"
REMOTE_SCRIPT="${REMOTE_SCRIPT//KEYTAB_FILE/$KEYTAB_FILE}"

# Execute the remote script
echo "$REMOTE_SCRIPT" | ssh -i "$SSH_KEY" "${SSH_USER}@${DATAMART_HOST}" "/bin/bash -s"
if [ $? -ne 0 ]; then
    print_error "Failed to get the Hive service keytab from the data mart host"
    exit 1
fi

# --- Copy Keytab Locally ---
print_status "Copying keytab to local directory..."
scp -i "$SSH_KEY" "${SSH_USER}@${DATAMART_HOST}:/tmp/${KEYTAB_FILE}" "./${KEYTAB_FILE}" >/dev/null 2>&1
if [ $? -ne 0 ]; then
    print_error "Failed to copy keytab file"
    exit 1
fi

# --- Copy krb5.conf for reference ---
print_status "Copying krb5.conf for reference..."
scp -i "$SSH_KEY" "${SSH_USER}@${DATAMART_HOST}:/etc/krb5.conf" "./krb5.conf" >/dev/null 2>&1
if [ $? -ne 0 ]; then
    print_warning "Failed to copy krb5.conf (not critical)"
fi

# --- Verify Local Files ---
print_status "Verifying gathered assets:"
echo "Files in current directory:"
ls -la core-site.xml hive-site.xml "$KEYTAB_FILE" krb5.conf 2>/dev/null | awk '{print "  " $9 " (" $5 " bytes, " $1 ")"}'

# Extract principal from local keytab for instructions
echo
print_status "Keytab contains the following principals:"
klist -kt "$KEYTAB_FILE"