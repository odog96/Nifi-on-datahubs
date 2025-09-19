#!/bin/bash

# =============================================================================
# Keytab Exploration Script
# 
# Explores the data engineering cluster to find available keytabs
# =============================================================================

# --- Configuration ---
DATAMART_HOSTS_FILE="hive-node-list.txt"
SSH_KEY="$HOME/.ssh/cloudera-datahub-key"
SSH_USER="ozarate"

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# --- Functions ---
print_status() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

print_header() {
    echo -e "${BLUE}========================================${NC}"
    echo -e "${BLUE}$1${NC}"
    echo -e "${BLUE}========================================${NC}"
}

# --- Pre-flight Checks ---
print_status "Running pre-flight checks..."
[ ! -f "$DATAMART_HOSTS_FILE" ] && { print_error "Datamart hosts file not found: $DATAMART_HOSTS_FILE"; exit 1; }
[ ! -f "$SSH_KEY" ] && { print_error "SSH key not found: $SSH_KEY"; exit 1; }

DATAMART_HOST=$(head -1 "$DATAMART_HOSTS_FILE")
print_status "Target data mart host: $DATAMART_HOST"
echo

# --- Run exploration commands ---
print_header "EXPLORING KEYTABS ON $DATAMART_HOST"

ssh -i "$SSH_KEY" "${SSH_USER}@${DATAMART_HOST}" << 'REMOTE_COMMANDS'
echo "===== 1. CHECKING COMMON KEYTAB LOCATIONS ====="
echo

echo "--- /etc/security/keytabs/ ---"
ls -la /etc/security/keytabs/ 2>/dev/null || echo "Directory not accessible or doesn't exist"
echo

echo "--- /var/run/cloudera-scm-agent/process/ (last 5 directories) ---"
if [ -d "/var/run/cloudera-scm-agent/process/" ]; then
    find /var/run/cloudera-scm-agent/process/ -name "*.keytab" 2>/dev/null | tail -5 || echo "No keytabs found or not accessible"
else
    echo "Directory doesn't exist"
fi
echo

echo "--- /opt/cloudera/security/ ---"
ls -la /opt/cloudera/security/*.keytab 2>/dev/null || echo "No keytabs found or directory doesn't exist"
echo

echo "--- Home directory ---"
ls -la ~/*.keytab ~/*.kt 2>/dev/null || echo "No keytabs in home directory"
echo

echo "===== 2. SEARCHING FOR ALL ACCESSIBLE KEYTAB FILES ====="
echo "Searching in /etc, /var, /opt (this may take a moment)..."
find /etc /var /opt -name "*.keytab" -o -name "*.kt" 2>/dev/null | while read keytab; do
    if [ -r "$keytab" ]; then
        echo "READABLE: $keytab"
    else
        echo "FOUND (not readable): $keytab"
    fi
done | head -20
echo

echo "===== 3. CHECKING HADOOP/HIVE SERVICE CONFIGURATIONS ====="
echo

echo "--- Checking for Hive service principal ---"
grep -h "hive.server2.authentication.kerberos.principal" /etc/hive/conf/*.xml 2>/dev/null | head -2
grep -h "hive.server2.authentication.kerberos.keytab" /etc/hive/conf/*.xml 2>/dev/null | head -2
echo

echo "--- Checking for HDFS service principal ---"
grep -h "dfs.namenode.kerberos.principal" /etc/hadoop/conf/*.xml 2>/dev/null | head -2
grep -h "dfs.namenode.keytab.file" /etc/hadoop/conf/*.xml 2>/dev/null | head -2
echo

echo "===== 4. CHECKING CURRENT USER KERBEROS TICKETS ====="
klist 2>/dev/null || echo "No active Kerberos tickets"
echo

echo "===== 5. CHECKING KERBEROS CONFIGURATION ====="
echo "--- Default realm ---"
grep 'default_realm' /etc/krb5.conf | head -1
echo

echo "--- KDC servers ---"
grep -A5 'realms' /etc/krb5.conf | grep 'kdc' | head -3
echo

echo "===== 6. CHECKING PROCESSES USING KEYTABS ====="
ps aux | grep -i keytab | grep -v grep | head -5 || echo "No processes found using keytabs in their command line"
echo

echo "===== 7. CHECKING YOUR USER'S GROUPS ====="
echo "Your user ($(whoami)) belongs to these groups:"
groups
echo

echo "===== 8. CHECKING SUDO PRIVILEGES ====="
sudo -n -l 2>/dev/null || echo "Cannot list sudo privileges without password"
echo

echo "===== 9. LOOKING FOR KEYTAB REFERENCES IN ENVIRONMENT ====="
env | grep -i keytab || echo "No keytab references in environment variables"
echo

echo "===== 10. CHECKING FOR SERVICE KEYTABS WITH SUDO (will prompt for password) ====="
echo "If you have sudo access, you can check these locations:"
echo "  sudo ls -la /etc/security/keytabs/"
echo "  sudo find /var/run/cloudera-scm-agent/ -name '*.keytab'"
echo "  sudo klist -kt /path/to/keytab"
echo
echo "Try these commands manually if needed."

REMOTE_COMMANDS

print_header "EXPLORATION COMPLETE"
print_status "Based on the output above, identify:"
echo "  1. Any readable keytab files"
echo "  2. The location of service keytabs (even if not directly readable)"
echo "  3. The Kerberos realm and principal naming convention"
echo "  4. Whether you need sudo access to read certain keytabs"
echo
print_status "Once you find a suitable keytab, we can update the main script"