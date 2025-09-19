#!/bin/bash

# =============================================================================
# Temporary Script to Deploy NiFi-Specific Kerberos Configuration
#
# This script creates a custom krb5.conf file on all NiFi nodes,
# which will be used exclusively by the NiFi service to bypass
# the system-wide SSSD/IPA Kerberos configuration.
# =============================================================================

# --- Configuration (matches your deploy script) ---
HOSTS_FILE="nifi-node-list.txt"
SSH_KEY="$HOME/.ssh/cloudera-datahub-key"
SSH_USER="ozarate"

# --- Prompt for Sudo Password ---
read -s -p "Enter the sudo password for user '$SSH_USER' on remote hosts: " REMOTE_SUDO_PASSWORD
echo

# --- Pre-flight Checks ---
echo "--- Running Pre-flight Checks ---"
if [ ! -f "$HOSTS_FILE" ]; then
    echo "[FATAL] Host file '$HOSTS_FILE' not found."
    exit 1
fi
echo "Host file found. Starting deployment of custom krb5.conf..."
echo "-------------------------------------------------"

# --- Main Loop ---
while IFS= read -r HOSTNAME || [[ -n "$HOSTNAME" ]]; do
    if [ -z "$HOSTNAME" ]; then continue; fi
    echo "[INFO] Processing host: $HOSTNAME"

    echo "[INFO] Creating custom krb5.conf on $HOSTNAME..."
    
    # This heredoc defines the script that will run on the remote machine
    REMOTE_SCRIPT=$(cat <<'EOF'
        set -e 
        echo "--- Remote Execution Start ---"
        
        # Create the directory /etc/nifi; -p prevents errors if it already exists
        echo "  Creating directory /etc/nifi..."
        sudo mkdir -p /etc/nifi

        # Create the custom krb5.conf file using a sudo'd subshell
        echo "  Creating /etc/nifi/custom_krb5.conf..."
        sudo bash -c "cat > /etc/nifi/custom_krb5.conf << 'INNER_EOF'
[libdefaults]
    default_realm = SE-SANDB.A465-9Q4K.CLOUDERA.SITE
    dns_lookup_realm = false
    dns_lookup_kdc = false

[realms]
    SE-SANDB.A465-9Q4K.CLOUDERA.SITE = {
        kdc = 10.10.2.209:88
        admin_server = 10.10.2.209:749
    }

[domain_realm]
    .se-sandb.a465-9q4k.cloudera.site = SE-SANDB.A465-9Q4K.CLOUDERA.SITE
    se-sandb.a465-9q4k.cloudera.site = SE-SANDB.A465-9Q4K.CLOUDERA.SITE
INNER_EOF"

        # Set the file permissions to be world-readable
        echo "  Setting permissions on the file..."
        sudo chmod 644 /etc/nifi/custom_krb5.conf
        
        echo "--- Remote Execution End ---"
EOF
)
    # This pipes the password and the script to the remote SSH command
    { echo "$REMOTE_SUDO_PASSWORD"; echo "$REMOTE_SCRIPT"; } | ssh -i "$SSH_KEY" "${SSH_USER}@${HOSTNAME}" "sudo -S -k -- /bin/bash -s"
    
    if [ $? -ne 0 ]; then
        echo "[FATAL] Failed to create custom krb5.conf on $HOSTNAME."
        exit 1
    fi
    
    echo "[SUCCESS] Custom krb5.conf created successfully on $HOSTNAME."
    echo "-------------------------------------------------"
done < "$HOSTS_FILE"

echo "Script finished successfully for all nodes."
echo "✅ You can now proceed to Step 2: Configure NiFi in Cloudera Manager."