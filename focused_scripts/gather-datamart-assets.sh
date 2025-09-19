#!/bin/bash

# =============================================================================
# Hive Details Gathering Script (gather-hive-details.sh)
#
# Connects to a data mart cluster to gather:
# 1. Hadoop/Hive configuration files (core-site.xml, hive-site.xml)
# 2. The existing Hive service keytab for NiFi Kerberos authentication
# 3. Kerberos configuration (krb5.conf) for reference
# =============================================================================

# --- Configuration ---
DATAMART_HOSTS_FILE="hive-node-list.txt"
SSH_KEY="$HOME/.ssh/cloudera-datahub-key"
SSH_USER="ozarate"
KEYTAB_FILE="hive.keytab"  # Target name for the keytab we will gather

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