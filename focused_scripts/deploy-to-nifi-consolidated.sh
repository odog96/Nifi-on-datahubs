#!/bin/bash

# =============================================================================
# NiFi Hive and Kerberos Configuration Deployment Script (Consolidated)
#
# This script deploys Hive configs and Kerberos keytab to all NiFi nodes,
# creates ticket caches for authentication, and ensures proper permissions.
# 
# Enhanced with:
# - Automatic ticket cache creation on all nodes
# - Proper permission handling for NiFi access
# - No system krb5.conf modification (uses existing config)
# - Validation of deployment success
# =============================================================================

# --- Configuration ---
HOSTS_FILE="nifi-node-list.txt"
SSH_KEY="$HOME/.ssh/cloudera-datahub-key"
SSH_USER="ozarate"
KEYTAB_FILE="nifi_hive_connector.keytab"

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

check_error() {
    if [ $1 -ne 0 ]; then 
        print_error "$2"
        exit 1
    fi
}

# --- Prompt for Sudo Password ---
read -s -p "Enter the sudo password for user '$SSH_USER' on remote hosts: " REMOTE_SUDO_PASSWORD
echo
echo

# --- Pre-flight Checks ---
echo "--- Running Pre-flight Checks ---"
[ ! -f "$HOSTS_FILE" ] && check_error 1 "Host file not found."
[ ! -f "$SSH_KEY" ] && check_error 1 "SSH key not found."
[ ! -f "core-site.xml" ] && check_error 1 "'core-site.xml' not found locally."
[ ! -f "hive-site.xml" ] && check_error 1 "'hive-site.xml' not found locally."
[ ! -f "$KEYTAB_FILE" ] && check_error 1 "'$KEYTAB_FILE' not found locally."
[ ! -f "hive-node-list.txt" ] && check_error 1 "'hive-node-list.txt' not found locally."

# Extract principal information
HIVE_HOST=$(cat hive-node-list.txt | head -1)
# Extract realm from existing krb5.conf on local system
if [ -f "/etc/krb5.conf" ]; then
    REALM=$(grep 'default_realm' /etc/krb5.conf | awk '{print $3}' | head -1)
else
    print_error "Cannot determine Kerberos realm - /etc/krb5.conf not found locally"
    exit 1
fi

PRINCIPAL="HTTP/${HIVE_HOST}@${REALM}"

print_status "Detected Kerberos realm: $REALM"
print_status "Target Hive host: $HIVE_HOST"
print_status "Will test with principal: $PRINCIPAL"

echo "All required local files found. Starting deployment..."
echo "-------------------------------------------------"

# Track deployment results
SUCCESSFUL_HOSTS=()
FAILED_HOSTS=()

# --- Main Loop ---
while IFS= read -r HOSTNAME || [[ -n "$HOSTNAME" ]]; do
    if [ -z "$HOSTNAME" ]; then continue; fi
    
    echo
    print_status "Processing host: $HOSTNAME"
    
    # --- Copy files to the node's home directory ---
    print_status "Copying config files and keytab to $HOSTNAME..."
    scp -i "$SSH_KEY" core-site.xml hive-site.xml "$KEYTAB_FILE" "${SSH_USER}@${HOSTNAME}:" 2>/dev/null
    if [ $? -ne 0 ]; then
        print_error "Failed to copy files to $HOSTNAME."
        FAILED_HOSTS+=("$HOSTNAME")
        continue
    fi
    print_status "Files copied successfully."
    
    # --- SSH into the node and run all operations ---
    print_status "Applying configuration on $HOSTNAME..."
    REMOTE_SCRIPT=$(cat <<'EOF'
        set -e
        
        # Color codes for remote output
        RED='\033[0;31m'
        GREEN='\033[0;32m'
        YELLOW='\033[1;33m'
        NC='\033[0m'
        
        echo -e "${GREEN}--- Remote Execution Start ---${NC}"
        
        # Place XML files in /var/lib/nifi/conf
        sudo mkdir -p /var/lib/nifi/conf
        sudo mv /home/SSH_USER/core-site.xml /home/SSH_USER/hive-site.xml /var/lib/nifi/conf/
        sudo chown -R nifi:nifi /var/lib/nifi/conf
        sudo chmod 750 /var/lib/nifi/conf
        sudo chmod 640 /var/lib/nifi/conf/core-site.xml
        sudo chmod 640 /var/lib/nifi/conf/hive-site.xml
        echo "Deployed Hive configuration files"
        
        # Place Keytab file in /var/lib/nifi/keytabs
        sudo mkdir -p /var/lib/nifi/keytabs
        sudo mv /home/SSH_USER/KEYTAB_FILE /var/lib/nifi/keytabs/
        sudo chown -R nifi:nifi /var/lib/nifi/keytabs
        sudo chmod 750 /var/lib/nifi/keytabs
        sudo chmod 400 /var/lib/nifi/keytabs/KEYTAB_FILE
        sudo chown nifi:nifi /var/lib/nifi/keytabs/KEYTAB_FILE
        echo "Deployed keytab file"
        
        # Create/refresh Kerberos ticket cache for current user
        echo -e "${YELLOW}Creating Kerberos ticket cache...${NC}"
        
        # First create ticket with relaxed keytab permissions for testing
        sudo chmod 644 /var/lib/nifi/keytabs/KEYTAB_FILE
        
        # Test kinit as current user
        echo "Creating ticket cache as current user (SSH_USER)..."
        if sudo -u SSH_USER bash -c "kinit -kt /var/lib/nifi/keytabs/KEYTAB_FILE PRINCIPAL 2>&1"; then
            echo -e "${GREEN}Kerberos authentication successful as SSH_USER${NC}"
            
            # Get the ticket cache path
            TICKET_CACHE=$(sudo -u SSH_USER klist | grep 'Ticket cache:' | awk '{print $3}' | cut -d: -f2)
            echo "Ticket cache created at: ${TICKET_CACHE}"
            
            # Fix permissions for NiFi access
            if [ -f "${TICKET_CACHE}" ]; then
                sudo chmod 644 "${TICKET_CACHE}"
                echo "Ticket cache permissions updated for NiFi access"
                ls -la "${TICKET_CACHE}"
            else
                echo -e "${YELLOW}WARNING: Could not find ticket cache file${NC}"
            fi
            
            # Show ticket details
            sudo -u SSH_USER klist | head -5
            
        else
            echo -e "${RED}Kerberos authentication failed as SSH_USER${NC}"
            EXIT_CODE=1
        fi
        
        # Restore proper keytab permissions
        sudo chmod 400 /var/lib/nifi/keytabs/KEYTAB_FILE
        sudo chown nifi:nifi /var/lib/nifi/keytabs/KEYTAB_FILE
        
        # Show final file permissions
        echo "Final file permissions:"
        ls -la /var/lib/nifi/keytabs/KEYTAB_FILE
        if [ ! -z "${TICKET_CACHE}" ] && [ -f "${TICKET_CACHE}" ]; then
            ls -la "${TICKET_CACHE}"
        fi
        
        echo -e "${GREEN}--- Remote Execution End ---${NC}"
        exit ${EXIT_CODE:-0}
EOF
)
    
    # Replace placeholders in the script
    REMOTE_SCRIPT="${REMOTE_SCRIPT//SSH_USER/$SSH_USER}"
    REMOTE_SCRIPT="${REMOTE_SCRIPT//KEYTAB_FILE/$KEYTAB_FILE}"
    REMOTE_SCRIPT="${REMOTE_SCRIPT//PRINCIPAL/$PRINCIPAL}"
    
    # Execute the remote script
    { echo "$REMOTE_SUDO_PASSWORD"; echo "$REMOTE_SCRIPT"; } | ssh -i "$SSH_KEY" "${SSH_USER}@${HOSTNAME}" "sudo -S -k -- /bin/bash -s" 2>&1 | tee /tmp/deploy_${HOSTNAME}.log
    
    if [ ${PIPESTATUS[0]} -eq 0 ]; then
        print_status "Configuration applied successfully on $HOSTNAME"
        SUCCESSFUL_HOSTS+=("$HOSTNAME")
    else
        print_warning "Configuration applied but Kerberos test failed on $HOSTNAME"
        print_warning "Check /tmp/deploy_${HOSTNAME}.log for details"
        FAILED_HOSTS+=("$HOSTNAME")
    fi
    
    echo "-------------------------------------------------"
done < "$HOSTS_FILE"

# --- Summary Report ---
echo
echo "========================================="
echo "         DEPLOYMENT SUMMARY"
echo "========================================="

if [ ${#SUCCESSFUL_HOSTS[@]} -gt 0 ]; then
    print_status "Successfully deployed to ${#SUCCESSFUL_HOSTS[@]} host(s):"
    for host in "${SUCCESSFUL_HOSTS[@]}"; do
        echo "  ✓ $host"
    done
fi

if [ ${#FAILED_HOSTS[@]} -gt 0 ]; then
    print_warning "Failed or partially failed on ${#FAILED_HOSTS[@]} host(s):"
    for host in "${FAILED_HOSTS[@]}"; do
        echo "  ✗ $host"
    done
    echo
    print_warning "For failed hosts, check the log files in /tmp/deploy_*.log"
fi

echo "========================================="

# --- Post-deployment Instructions ---
echo
print_status "Next Steps:"
echo "  1. Update your NiFi ClouderaHiveConnectionPool to point to: ${HIVE_HOST}"
echo "  2. Use KerberosTicketCacheUserService with the ticket cache paths shown above"
echo "  3. Update connection URL to use the new datamart cluster"
echo

print_status "To manually verify Kerberos on any node:"
echo "  1. SSH to the node: ssh -i $SSH_KEY ${SSH_USER}@<hostname>"
echo "  2. Check ticket: klist"
echo "  3. Test connection: kinit -kt /var/lib/nifi/keytabs/${KEYTAB_FILE} ${PRINCIPAL}"

if [ ${#FAILED_HOSTS[@]} -eq 0 ]; then
    echo
    print_status "All deployments successful!"
    exit 0
else
    echo
    print_warning "Some deployments had issues. Review the logs above."
    exit 1
fi