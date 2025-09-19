#!/bin/bash

# =============================================================================
# NiFi Deployment Script
# 
# Deploys Hadoop/Hive configs and the Hive service keytab to all NiFi nodes
# with proper permissions for the NiFi service.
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
# =============================================================================

# --- Configuration ---
HOSTS_FILE="nifi-node-list.txt"
SSH_KEY="$HOME/.ssh/cloudera-datahub-key"
SSH_USER="ozarate"
KEYTAB_FILE="hive.keytab"
# Add SSH options to auto-accept new host keys for smoother execution
SSH_OPTIONS="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"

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
[ ! -f "$HOSTS_FILE" ] && { print_error "NiFi hosts file not found: $HOSTS_FILE"; exit 1; }
[ ! -f "$SSH_KEY" ] && { print_error "SSH key not found: $SSH_KEY"; exit 1; }
[ ! -f "core-site.xml" ] && { print_error "core-site.xml not found in current directory"; exit 1; }
[ ! -f "hive-site.xml" ] && { print_error "hive-site.xml not found in current directory"; exit 1; }
[ ! -f "$KEYTAB_FILE" ] && { print_error "Keytab file not found: $KEYTAB_FILE"; exit 1; }

print_status "All required files found. Starting deployment..."

# --- Prompt for Sudo Password (once for all nodes) ---
read -s -p "Enter sudo password for '$SSH_USER' on NiFi nodes: " REMOTE_SUDO_PASSWORD
echo
echo

# Track deployment results
SUCCESSFUL_HOSTS=()
FAILED_HOSTS=()

# --- Deploy to Each NiFi Node ---
while IFS= read -r hostname || [[ -n "$hostname" ]]; do
    if [ -z "$hostname" ]; then continue; fi
    
    print_status "Deploying to: $hostname"
    
    # --- Copy Files to Node ---
    print_status "  Copying files..."
    scp $SSH_OPTIONS -i "$SSH_KEY" core-site.xml hive-site.xml "$KEYTAB_FILE" "${SSH_USER}@${hostname}:/home/${SSH_USER}/" >/dev/null 2>&1
    if [ $? -ne 0 ]; then
        print_error "  Failed to copy files to $hostname"
        FAILED_HOSTS+=("$hostname")
        echo "----------------------------------------"
        continue
    fi
    
    # --- Remote Deployment ---
    print_status "  Configuring remote system..."
    
    # Define the script logic in a template
    REMOTE_SCRIPT_TEMPLATE=$(cat <<'EOF'
set -e
echo "[REMOTE] Starting deployment..."

# --- STEP 1: Copy files to destination using 'cp' ---
echo "[REMOTE] Copying files to /var/lib/nifi/conf/..."
echo "${SUDO_PASS}" | sudo -S mkdir -p /var/lib/nifi/conf
echo "${SUDO_PASS}" | sudo -S cp "/home/${REMOTE_USER}/core-site.xml" /var/lib/nifi/conf/
echo "${SUDO_PASS}" | sudo -S cp "/home/${REMOTE_USER}/hive-site.xml" /var/lib/nifi/conf/
echo "${SUDO_PASS}" | sudo -S cp "/home/${REMOTE_USER}/${REMOTE_KEYTAB}" /var/lib/nifi/conf/

# --- STEP 2: Verify copy operation ---
echo "[REMOTE] Verifying files were copied..."
echo "${SUDO_PASS}" | sudo -S ls -la /var/lib/nifi/conf

# --- STEP 3: Set ownership and permissions ---
echo "[REMOTE] Setting final ownership and permissions..."
# FIX: Wrap chown/chmod in 'bash -c' to ensure wildcards are expanded by the root shell
echo "${SUDO_PASS}" | sudo -S bash -c "chown -R nifi:nifi /var/lib/nifi/conf"
echo "${SUDO_PASS}" | sudo -S bash -c "chmod 750 /var/lib/nifi/conf"
echo "${SUDO_PASS}" | sudo -S bash -c "chmod 640 /var/lib/nifi/conf/*.xml"
echo "${SUDO_PASS}" | sudo -S bash -c "chmod 640 /var/lib/nifi/conf/${REMOTE_KEYTAB}"

# --- STEP 4: Final verification ---
echo "[REMOTE] Verifying final permissions..."
echo "${SUDO_PASS}" | sudo -S ls -la /var/lib/nifi/conf

# --- STEP 5: Clean up source files ---
echo "[REMOTE] Cleaning up temporary files from /home/${REMOTE_USER}/"
rm "/home/${REMOTE_USER}/core-site.xml"
rm "/home/${REMOTE_USER}/hive-site.xml"
rm "/home/${REMOTE_USER}/${REMOTE_KEYTAB}"

echo "[REMOTE] Deployment completed successfully"
EOF
)

    # Prepend the variables to the script template to create the final script
    FINAL_REMOTE_SCRIPT=$(cat <<EOF
SUDO_PASS='${REMOTE_SUDO_PASSWORD}'
REMOTE_USER='${SSH_USER}'
REMOTE_KEYTAB='${KEYTAB_FILE}'
${REMOTE_SCRIPT_TEMPLATE}
EOF
)
    
    # Execute remote script
    ssh $SSH_OPTIONS -i "$SSH_KEY" "${SSH_USER}@${hostname}" "/bin/bash -s" <<< "$FINAL_REMOTE_SCRIPT" 2>&1 | sed 's/^/  /'
    
    if [ ${PIPESTATUS[0]} -eq 0 ]; then
        print_status "  ✓ Successfully deployed to $hostname"
        SUCCESSFUL_HOSTS+=("$hostname")
    else
        print_error "  ✗ Deployment failed on $hostname"
        FAILED_HOSTS+=("$hostname")
    fi
    
    echo "----------------------------------------"
done < "$HOSTS_FILE"

# --- Deployment Summary ---
echo
echo "========================================="
echo "         DEPLOYMENT SUMMARY"
echo "========================================="

if [ ${#SUCCESSFUL_HOSTS[@]} -gt 0 ]; then
    print_status "Successfully deployed to ${#SUCCESSFUL_HOSTS[@]} node(s):"
    for host in "${SUCCESSFUL_HOSTS[@]}"; do
        echo "  ✓ $host"
    done
fi

if [ ${#FAILED_HOSTS[@]} -gt 0 ]; then
    print_warning "Failed deployments on ${#FAILED_HOSTS[@]} node(s):"
    for host in "${FAILED_HOSTS[@]}"; do
        echo "  ✗ $host"
    done
fi

echo "========================================="

# --- NiFi Configuration Instructions ---
HIVE_PRINCIPAL=$(klist -kt "$KEYTAB_FILE" 2>/dev/null | grep -v 'HTTP/' | awk '{print $4}' | sort -u | head -1)
echo
print_status "NiFi Configuration Required:"
echo "  1. Create or Update KeytabCredentialsService:"
echo "     - Kerberos Principal: ${HIVE_PRINCIPAL}"
echo "     - Kerberos Keytab: /var/lib/nifi/conf/${KEYTAB_FILE}"
echo
echo "  2. Update HiveConnectionPool:"
echo "     - Select the KeytabCredentialsService you just configured."
echo "     - Hive Configuration Resources: /var/lib/nifi/conf/core-site.xml,/var/lib/nifi/conf/hive-site.xml"
echo
echo "  3. Enable both controller services in NiFi"

# --- Post-deployment Testing ---
if [ ${#SUCCESSFUL_HOSTS[@]} -gt 0 ]; then
    echo
    print_status "To test Kerberos on any deployed node:"
    echo "  ssh -i $SSH_KEY ${SSH_USER}@<hostname>"
    echo "  sudo -u nifi klist -kt /var/lib/nifi/conf/$KEYTAB_FILE"
fi

# Exit status
if [ ${#FAILED_HOSTS[@]} -eq 0 ]; then
    print_status "All deployments successful! ✅"
    exit 0
else
    print_warning "Some deployments failed. Check the output above for details."
    exit 1
fi

# Clean up sensitive variables
unset REMOTE_SUDO_PASSWORD