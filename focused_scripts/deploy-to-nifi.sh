#!/bin/bash

# =============================================================================
# NiFi Hive and Kerberos Configuration Deployment Script
#
# This script deploys Hive configs, the Kerberos keytab, AND the master
# Kerberos configuration (`krb5.conf`) to all NiFi nodes.
# 
# Enhanced with:
# - Automatic testing of Kerberos authentication
# - Proper permission handling for both testing and production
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
[ ! -f "krb5.conf" ] && check_error 1 "'krb5.conf' not found locally."

# Extract realm from krb5.conf for testing
REALM=$(grep 'default_realm' krb5.conf | awk '{print $3}')
#PRINCIPAL="nifi_hive_connector@${REALM}"
# Temp work around
#PRINCIPAL="HTTP/datamart-iqvia-2-poc-master0.se-sandb.a465-9q4k.cloudera.site@${REALM}"
PRINCIPAL="HTTP/$(cat hive-node-list.txt)@${REALM}"



print_status "Detected Kerberos realm: $REALM"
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
    print_status "Copying all config files and keytab to $HOSTNAME..."
    scp -i "$SSH_KEY" core-site.xml hive-site.xml "$KEYTAB_FILE" krb5.conf "${SSH_USER}@${HOSTNAME}:" 2>/dev/null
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
        
        # # Backup existing krb5.conf
        # if [ -f /etc/krb5.conf ]; then
        #     sudo cp /etc/krb5.conf /etc/krb5.conf.backup.$(date +%Y%m%d_%H%M%S)
        #     echo "Backed up existing krb5.conf"
        # fi
        
        # # Deploy the new krb5.conf
        # sudo mv /home/SSH_USER/krb5.conf /etc/krb5.conf
        # sudo chown root:root /etc/krb5.conf
        # sudo chmod 644 /etc/krb5.conf
        # echo "Deployed new krb5.conf"
        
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
        
        # IMPORTANT: Set keytab readable for testing, then lock it down
        echo -e "${YELLOW}Testing Kerberos authentication...${NC}"
        
        # First test with relaxed permissions as current user
        sudo chmod 644 /var/lib/nifi/keytabs/KEYTAB_FILE
        
        # Test kinit with debug output
        echo "Testing as current user (SSH_USER)..."
        if sudo -u SSH_USER bash -c "KRB5_TRACE=/tmp/krb_test.log kinit -kt /var/lib/nifi/keytabs/KEYTAB_FILE PRINCIPAL 2>&1"; then
            echo -e "${GREEN}✓ Kerberos authentication successful as SSH_USER${NC}"
            sudo -u SSH_USER klist
            sudo -u SSH_USER kdestroy
        else
            echo -e "${RED}✗ Kerberos authentication failed as SSH_USER${NC}"
            if [ -f /tmp/krb_test.log ]; then
                echo "Debug trace:"
                cat /tmp/krb_test.log | head -20
            fi
        fi
        
        # Now test as nifi user with proper permissions
        echo "Setting production permissions and testing as nifi user..."
        sudo chmod 400 /var/lib/nifi/keytabs/KEYTAB_FILE
        sudo chown nifi:nifi /var/lib/nifi/keytabs/KEYTAB_FILE
        
        if sudo -u nifi bash -c "kinit -kt /var/lib/nifi/keytabs/KEYTAB_FILE PRINCIPAL 2>&1"; then
            echo -e "${GREEN}✓ Kerberos authentication successful as nifi user${NC}"
            sudo -u nifi klist | head -5
            sudo -u nifi kdestroy
            echo -e "${GREEN}✓ ALL TESTS PASSED${NC}"
            EXIT_CODE=0
        else
            echo -e "${RED}✗ Kerberos authentication failed as nifi user${NC}"
            echo -e "${YELLOW}Note: Authentication works for SSH_USER but not nifi user.${NC}"
            echo -e "${YELLOW}This might be an SSSD or PAM configuration issue.${NC}"
            EXIT_CODE=1
        fi
        
        # Show final file permissions
        echo "Final file permissions:"
        ls -la /var/lib/nifi/keytabs/KEYTAB_FILE
        ls -la /etc/krb5.conf | grep krb5.conf
        
        echo -e "${GREEN}--- Remote Execution End ---${NC}"
        exit $EXIT_CODE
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
    print_warning "Common issues:"
    echo "  - SSSD interference (may need to restart sssd service)"
    echo "  - SELinux contexts (may need to run restorecon)"
    echo "  - Network connectivity to KDC"
fi

echo "========================================="

# --- Manual Test Instructions ---
echo
print_status "To manually test Kerberos on any node:"
echo "  1. SSH to the node: ssh -i $SSH_KEY ${SSH_USER}@<hostname>"
echo "  2. Test with debug: KRB5_TRACE=/dev/stdout kinit -kt /var/lib/nifi/keytabs/${KEYTAB_FILE} ${PRINCIPAL}"
echo "  3. Check ticket: klist"
echo "  4. Clean up: kdestroy"

if [ ${#FAILED_HOSTS[@]} -eq 0 ]; then
    echo
    print_status "All deployments successful! ✓"
    exit 0
else
    echo
    print_warning "Some deployments had issues. Review the logs above."
    exit 1
fi