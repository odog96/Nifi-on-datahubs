#!/bin/bash

# =============================================================================
# NiFi Kerberos Ticket Cache Permissions Fixer
#
# This script changes the permissions of a specific Kerberos ticket cache
# to make it readable by the NiFi service.
# WARNING: This is for demo/testing purposes only due to security risks.
# =============================================================================

# --- Configuration ---
HOSTS_FILE="nifi-node-list.txt"
SSH_KEY="$HOME/.ssh/cloudera-datahub-key"
SSH_USER="ozarate"
TICKET_CACHE_PATH="/tmp/krb5cc_5200339"

# Color codes for output
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# --- Pre-flight Checks ---
echo -e "${GREEN}--- Running Pre-flight Checks ---${NC}"
if [ ! -f "$HOSTS_FILE" ]; then
    echo -e "${RED}[FATAL] Host file '$HOSTS_FILE' not found.${NC}"
    exit 1
fi
echo "Host file found. Starting execution..."
echo "-------------------------------------------------"

# --- Prompt for Sudo Password ---
read -s -p "Enter the sudo password for user '$SSH_USER' on remote hosts: " REMOTE_SUDO_PASSWORD
echo
echo

# --- Main Loop ---
while IFS= read -r HOSTNAME || [[ -n "$HOSTNAME" ]]; do
    if [ -z "$HOSTNAME" ]; then continue; fi

    echo -e "${GREEN}Processing host: $HOSTNAME${NC}"

    # --- SSH into the node and run the chmod command ---
    REMOTE_SCRIPT=$(cat <<EOF
        set -e
        echo "    - Checking for ticket cache: ${TICKET_CACHE_PATH}"
        if [ -f "${TICKET_CACHE_PATH}" ]; then
            echo "    - File found. Changing permissions to 644..."
            sudo chmod 644 "${TICKET_CACHE_PATH}"
            echo "    - Verifying new permissions:"
            ls -l "${TICKET_CACHE_PATH}"
        else
            echo -e "${YELLOW}    - WARNING: Ticket cache not found at ${TICKET_CACHE_PATH}. Skipping.${NC}"
        fi
EOF
)

    # Execute the remote script
    { echo "$REMOTE_SUDO_PASSWORD"; echo "$REMOTE_SCRIPT"; } | ssh -i "$SSH_KEY" "${SSH_USER}@${HOSTNAME}" "sudo -S -k -- /bin/bash -s"

    if [ ${PIPESTATUS[0]} -eq 0 ]; then
        echo -e "${GREEN}  ✓ Permissions check/update completed on $HOSTNAME${NC}"
    else
        echo -e "${RED}  ✗ An error occurred on $HOSTNAME. Please review the output.${NC}"
    fi
    echo "-------------------------------------------------"

done < "$HOSTS_FILE"

echo "Script finished."