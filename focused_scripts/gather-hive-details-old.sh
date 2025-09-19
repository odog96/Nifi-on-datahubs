#!/bin/bash

# =============================================================================
# Data Engineering Master Node Setup Script
#
# This script connects to the Data Engineering master node to:
# 1. Create a dedicated Kerberos principal and keytab for the NiFi connection.
# 2. Copy the Hive config files, the new keytab, AND the master Kerberos
#    configuration file (`krb5.conf`) to the local directory.
# =============================================================================

# --- Configuration ---
MASTER_NODE_FILE="hive-node-list.txt"
SSH_KEY="$HOME/.ssh/cloudera-datahub-key"
SSH_USER="ozarate"
NEW_PRINCIPAL_NAME="nifi_hive_connector"
REMOTE_KEYTAB_PATH="/tmp/${NEW_PRINCIPAL_NAME}.keytab"

# --- Hive & Kerberos Config File Paths (on the Master Node) ---
REMOTE_CORE_SITE_PATH="/etc/hive/conf/core-site.xml"
REMOTE_HIVE_SITE_PATH="/etc/hive/conf/hive-site.xml"
REMOTE_KRB5_CONF_PATH="/etc/krb5.conf" # Added krb5.conf path


# --- Pre-flight Checks ---
echo "--- Running Pre-flight Checks ---"
[ ! -f "$MASTER_NODE_FILE" ] && { echo "[FATAL] Master node file not found at '$MASTER_NODE_FILE'."; exit 1; }
[ ! -f "$SSH_KEY" ] && { echo "[FATAL] SSH key not found at '$SSH_KEY'."; exit 1; }
echo "All required local files found."
echo

# --- Prompt for Sudo Password ---
read -s -p "Enter sudo password for '$SSH_USER' on the master node: " REMOTE_SUDO_PASSWORD
echo
echo

# --- Main Execution ---
MASTER_HOSTNAME=$(cat "$MASTER_NODE_FILE")
echo "--- Starting setup on master node: $MASTER_HOSTNAME ---"

# --- Part 1: Create Kerberos Principal and Keytab ---
echo "### STEP 1: Creating Kerberos Principal and Keytab ###"
REMOTE_SCRIPT=$(cat <<EOF
set -e
echo "[REMOTE] Discovering Kerberos realm..."
REALM=\$(sudo grep 'default_realm' /etc/krb5.conf | awk '{print \$3}')
if [ -z "\$REALM" ]; then
    echo "[REMOTE FATAL] Could not determine Kerberos realm."
    exit 1
fi
FULL_PRINCIPAL="${NEW_PRINCIPAL_NAME}@\${REALM}"
echo "[REMOTE] Creating principal: \$FULL_PRINCIPAL"
sudo kadmin.local -q "addprinc -randkey \$FULL_PRINCIPAL"
echo "[REMOTE] Creating keytab file at: ${REMOTE_KEYTAB_PATH}"
sudo kadmin.local -q "ktadd -k ${REMOTE_KEYTAB_PATH} \$FULL_PRINCIPAL"
echo "[REMOTE] Changing ownership of keytab to '${SSH_USER}' for easy copying..."
sudo chown ${SSH_USER}:${SSH_USER} ${REMOTE_KEYTAB_PATH}
echo "[REMOTE] --- Kerberos setup complete ---"
EOF
)

# Execute the remote script for Kerberos setup
{ echo "$REMOTE_SUDO_PASSWORD"; echo "$REMOTE_SCRIPT"; } | ssh -i "$SSH_KEY" "${SSH_USER}@${MASTER_HOSTNAME}" "sudo -S -k -- /bin/bash -s"
if [ $? -ne 0 ]; then
    echo "[FATAL] An error occurred during Kerberos setup on $MASTER_HOSTNAME."
    exit 1
fi
echo "--- Successfully created principal and keytab on $MASTER_HOSTNAME ---"
echo

# --- Part 2: Copy All Required Files Locally ---
echo "### STEP 2: Copying All Required Files Locally ###"

echo "Copying nifi_hive_connector.keytab..."
scp -i "$SSH_KEY" "${SSH_USER}@${MASTER_HOSTNAME}:${REMOTE_KEYTAB_PATH}" ./${NEW_PRINCIPAL_NAME}.keytab
if [ $? -ne 0 ]; then echo "[FATAL] Failed to copy keytab file."; exit 1; fi

echo "Copying core-site.xml..."
scp -i "$SSH_KEY" "${SSH_USER}@${MASTER_HOSTNAME}:${REMOTE_CORE_SITE_PATH}" ./core-site.xml
if [ $? -ne 0 ]; then echo "[FATAL] Failed to copy core-site.xml."; exit 1; fi

echo "Copying hive-site.xml..."
scp -i "$SSH_KEY" "${SSH_USER}@${MASTER_HOSTNAME}:${REMOTE_HIVE_SITE_PATH}" ./hive-site.xml
if [ $? -ne 0 ]; then echo "[FATAL] Failed to copy hive-site.xml."; exit 1; fi

# NEW STEP: Copy the krb5.conf file
echo "Copying krb5.conf..."
scp -i "$SSH_KEY" "${SSH_USER}@${MASTER_HOSTNAME}:${REMOTE_KRB5_CONF_PATH}" ./krb5.conf
if [ $? -ne 0 ]; then echo "[FATAL] Failed to copy krb5.conf."; exit 1; fi

echo "--- Successfully copied all required files to the current directory. ---"
echo
echo "Master node setup script finished successfully."
