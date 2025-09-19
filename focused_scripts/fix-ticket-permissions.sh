#!/bin/bash

# =============================================================================
# Ticket Cache Permissions Fix Script
# 
# Fixes permissions on Kerberos ticket cache across all NiFi nodes
# to allow NiFi service to read the ticket cache
# =============================================================================

# --- Configuration ---
HOSTS_FILE="nifi-node-list.txt"
SSH_KEY="$HOME/.ssh/cloudera-datahub-key"
SSH_USER="ozarate"
TICKET_CACHE_FILE="/tmp/krb5cc_5200339"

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

print_status "Fixing ticket cache permissions on all NiFi nodes..."

# --- Prompt for Sudo Password ---
read -s -p "Enter sudo password for '$SSH_USER' on NiFi nodes: " REMOTE_SUDO_PASSWORD
echo
echo

# Track results
SUCCESSFUL_HOSTS=()
FAILED_HOSTS=()

# --- Fix Permissions on Each Node ---
while IFS= read -r hostname || [[ -n "$hostname" ]]; do
    if [ -z "$hostname" ]; then continue; fi
    
    print_status "Processing: $hostname"
    
    # Remote script to fix permissions
    REMOTE_SCRIPT=$(cat <<'EOF'
set -e

TICKET_FILE="/tmp/krb5cc_5200339"

echo "[REMOTE] Checking current permissions..."
if [ -f "$TICKET_FILE" ]; then
    echo "[REMOTE] Before: $(ls -la $TICKET_FILE)"
    
    # Fix permissions to allow NiFi user to read
    chmod 644 "$TICKET_FILE"
    
    echo "[REMOTE] After:  $(ls -la $TICKET_FILE)"
    echo "[REMOTE] Permissions fixed successfully"
else
    echo "[REMOTE] ERROR: Ticket cache file not found at $TICKET_FILE"
    exit 1
fi
EOF
)
    
    # Execute the remote script
    { echo "$REMOTE_SUDO_PASSWORD"; echo "$REMOTE_SCRIPT"; } | ssh -i "$SSH_KEY" "${SSH_USER}@${hostname}" "/bin/bash -s" 2>&1 | sed 's/^/  /'
    
    if [ ${PIPESTATUS[0]} -eq 0 ]; then
        print_status "  Successfully fixed permissions on $hostname"
        SUCCESSFUL_HOSTS+=("$hostname")
    else
        print_warning "  Failed to fix permissions on $hostname"
        FAILED_HOSTS+=("$hostname")
    fi
    
    echo "----------------------------------------"
done < "$HOSTS_FILE"

# --- Summary ---
echo
echo "========================================="
echo "       PERMISSION FIX SUMMARY"
echo "========================================="

if [ ${#SUCCESSFUL_HOSTS[@]} -gt 0 ]; then
    print_status "Successfully fixed permissions on ${#SUCCESSFUL_HOSTS[@]} node(s):"
    for host in "${SUCCESSFUL_HOSTS[@]}"; do
        echo "  - $host"
    done
fi

if [ ${#FAILED_HOSTS[@]} -gt 0 ]; then
    print_warning "Failed to fix permissions on ${#FAILED_HOSTS[@]} node(s):"
    for host in "${FAILED_HOSTS[@]}"; do
        echo "  - $host"
    done
fi

echo "========================================="

if [ ${#FAILED_HOSTS[@]} -eq 0 ]; then
    print_status "All permission fixes successful!"
    print_status "You can now try enabling the ClouderaHiveConnectionPool service in NiFi"
else
    print_warning "Some permission fixes failed. Check the output above for details."
fi

# Clean up sensitive variables
unset REMOTE_SUDO_PASSWORD