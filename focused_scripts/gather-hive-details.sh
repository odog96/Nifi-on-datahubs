#!/bin/bash

# =============================================================================
# Data Engineering Master Node Setup Script
#
# This script connects to the Data Engineering master node to:
# 1. Create a dedicated Kerberos principal and keytab for the NiFi connection.
# 2. Copy the Hive config files, the new keytab, AND a properly configured
#    Kerberos configuration file (`krb5.conf`) to the local directory.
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
REMOTE_KRB5_CONF_PATH="/etc/krb5.conf"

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

# Get the actual IP of this KDC server
KDC_IP=\$(hostname -I | awk '{print \$1}')
echo "[REMOTE] KDC IP Address: \$KDC_IP"

FULL_PRINCIPAL="${NEW_PRINCIPAL_NAME}@\${REALM}"
echo "[REMOTE] Creating principal: \$FULL_PRINCIPAL"

# Delete existing principal if it exists (for clean rerun)
sudo kadmin.local -q "delprinc -force \$FULL_PRINCIPAL" 2>/dev/null || true

# Create new principal
sudo kadmin.local -q "addprinc -randkey \$FULL_PRINCIPAL"
echo "[REMOTE] Creating keytab file at: ${REMOTE_KEYTAB_PATH}"
sudo kadmin.local -q "ktadd -k ${REMOTE_KEYTAB_PATH} \$FULL_PRINCIPAL"
echo "[REMOTE] Changing ownership of keytab to '${SSH_USER}' for easy copying..."
sudo chown ${SSH_USER}:${SSH_USER} ${REMOTE_KEYTAB_PATH}

# Verify the keytab was created correctly
echo "[REMOTE] Verifying keytab contents:"
sudo klist -kte ${REMOTE_KEYTAB_PATH} | head -5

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

# --- Part 2: Get Master Node IP for KDC configuration ---
echo "### STEP 2: Getting Master Node IP Address ###"
MASTER_IP=$(ssh -i "$SSH_KEY" "${SSH_USER}@${MASTER_HOSTNAME}" "hostname -I | awk '{print \$1}'")
echo "Master node IP: $MASTER_IP"

# --- Part 3: Copy and Fix krb5.conf ---
echo "### STEP 3: Creating Fixed krb5.conf ###"

# First, copy the original krb5.conf
scp -i "$SSH_KEY" "${SSH_USER}@${MASTER_HOSTNAME}:${REMOTE_KRB5_CONF_PATH}" ./krb5.conf.orig
if [ $? -ne 0 ]; then echo "[FATAL] Failed to copy krb5.conf."; exit 1; fi

# Create a fixed version with explicit KDC configuration
cp krb5.conf.orig krb5.conf

# Get the realm name from the file
REALM=$(grep 'default_realm' krb5.conf | awk '{print $3}')
echo "Detected realm: $REALM"

# Create a temporary file with the fixed realm configuration
cat > krb5.conf.tmp << EOF
# Configuration created by gather-hive-details.sh
# Modified to explicitly specify KDC location

includedir /etc/krb5.conf.d/

[logging]
 default = FILE:/var/log/krb5libs.log
 kdc = FILE:/var/log/krb5kdc.log
 admin_server = FILE:/var/log/kadmind.log

[libdefaults]
 default_realm = ${REALM}
 dns_lookup_realm = false
 dns_lookup_kdc = false
 ticket_lifetime = 24h
 renew_lifetime = 7d
 forwardable = true
 rdns = false
 default_ccache_name = KEYRING:persistent:%{uid}

[realms]
 ${REALM} = {
  # Explicitly specify the Data Engineering cluster KDC
  kdc = ${MASTER_HOSTNAME}:88
  kdc = ${MASTER_IP}:88
  admin_server = ${MASTER_HOSTNAME}:749
  admin_server = ${MASTER_IP}:749
  # Keep the original pkinit settings if they exist
  pkinit_anchors = FILE:/var/lib/ipa-client/pki/kdc-ca-bundle.pem
  pkinit_pool = FILE:/var/lib/ipa-client/pki/ca-bundle.pem
 }

[domain_realm]
 .se-sandb.a465-9q4k.cloudera.site = ${REALM}
 se-sandb.a465-9q4k.cloudera.site = ${REALM}
EOF

mv krb5.conf.tmp krb5.conf
echo "Created fixed krb5.conf with explicit KDC at ${MASTER_HOSTNAME} (${MASTER_IP})"

# --- Part 4: Copy All Required Files Locally ---
echo "### STEP 4: Copying All Required Files Locally ###"

echo "Copying nifi_hive_connector.keytab..."
scp -i "$SSH_KEY" "${SSH_USER}@${MASTER_HOSTNAME}:${REMOTE_KEYTAB_PATH}" ./${NEW_PRINCIPAL_NAME}.keytab
if [ $? -ne 0 ]; then echo "[FATAL] Failed to copy keytab file."; exit 1; fi

echo "Copying core-site.xml..."
scp -i "$SSH_KEY" "${SSH_USER}@${MASTER_HOSTNAME}:${REMOTE_CORE_SITE_PATH}" ./core-site.xml
if [ $? -ne 0 ]; then echo "[FATAL] Failed to copy core-site.xml."; exit 1; fi

echo "Copying hive-site.xml..."
scp -i "$SSH_KEY" "${SSH_USER}@${MASTER_HOSTNAME}:${REMOTE_HIVE_SITE_PATH}" ./hive-site.xml
if [ $? -ne 0 ]; then echo "[FATAL] Failed to copy hive-site.xml."; exit 1; fi

# --- Part 5: Verify Local Files ---
echo "### STEP 5: Verifying Local Files ###"
echo "Files created in current directory:"
ls -la *.xml *.keytab krb5.conf 2>/dev/null | awk '{print "  " $9 " (" $5 " bytes)"}'

echo
echo "--- Master node setup script finished successfully. ---"
echo "Next step: Run deploy-to-nifi.sh to deploy these files to NiFi nodes."