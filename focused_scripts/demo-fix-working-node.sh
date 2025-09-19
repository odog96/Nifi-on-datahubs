#!/bin/bash

# =============================================================================
# DEMO FIX - Use correct principal format
# =============================================================================

SSH_KEY="$HOME/.ssh/cloudera-datahub-key"
SSH_USER="ozarate"
PRINCIPAL_NAME="nifi_hive_connector"
REALM="SE-SANDB.A465-9Q4K.CLOUDERA.SITE"

echo "🚀 CREATING PRINCIPAL WITH CORRECT AUTHENTICATION..."

MASTER_NODE=$(cat hive-node-list.txt)
echo "Using master node: $MASTER_NODE"

# We know KDC is at 10.10.2.215 and port 88 is open
KDC_IP="10.10.2.215"

echo "🔧 Using KDC at $KDC_IP with correct principal format..."

read -s -p "Enter sudo password for $SSH_USER: " SUDO_PASSWORD
echo

# Create the principal using the regular user principal (not /admin)
{ echo "$SUDO_PASSWORD"; cat << 'EOF'
set -e

echo "🔧 Creating Kerberos principal with correct authentication..."

# Create temporary krb5.conf pointing to the working KDC
export KRB5_CONFIG=/tmp/temp_krb5.conf
cat > /tmp/temp_krb5.conf << KRBEOF
[libdefaults]
default_realm = SE-SANDB.A465-9Q4K.CLOUDERA.SITE
dns_lookup_kdc = false
dns_lookup_realm = false
ticket_lifetime = 24h
renew_lifetime = 7d
forwardable = true

[realms]
SE-SANDB.A465-9Q4K.CLOUDERA.SITE = {
    kdc = 10.10.2.215:88
    admin_server = 10.10.2.215:749
}

[domain_realm]
.se-sandb.a465-9q4k.cloudera.site = SE-SANDB.A465-9Q4K.CLOUDERA.SITE
se-sandb.a465-9q4k.cloudera.site = SE-SANDB.A465-9Q4K.CLOUDERA.SITE
KRBEOF

echo "📋 Testing authentication with regular user principal..."

# Method 1: Try with just the username (ozarate@REALM)
echo "Testing: ozarate@SE-SANDB.A465-9Q4K.CLOUDERA.SITE"
if echo "list_principals" | timeout 15 kadmin -p ozarate@SE-SANDB.A465-9Q4K.CLOUDERA.SITE 2>/dev/null | head -1; then
    echo "✅ Authentication works with ozarate@REALM!"
    
    # Create the service principal
    echo "Creating nifi_hive_connector principal..."
    echo "addprinc -randkey nifi_hive_connector@SE-SANDB.A465-9Q4K.CLOUDERA.SITE" | kadmin -p ozarate@SE-SANDB.A465-9Q4K.CLOUDERA.SITE
    echo "ktadd -k /tmp/nifi_hive_connector.keytab nifi_hive_connector@SE-SANDB.A465-9Q4K.CLOUDERA.SITE" | kadmin -p ozarate@SE-SANDB.A465-9Q4K.CLOUDERA.SITE
    
    if [ -f /tmp/nifi_hive_connector.keytab ]; then
        sudo chown ozarate:ozarate /tmp/nifi_hive_connector.keytab
        echo "✅ SUCCESS! Principal created"
        exit 0
    fi
fi

# Method 2: Check if there's a different admin principal
echo "Checking what admin principals exist..."
if sudo kadmin.local -q 'list_principals' 2>/dev/null | grep -E '(admin|kadmin)'; then
    echo "Found admin principals above - you might need to use one of those"
fi

# Method 3: Try to use kadmin.local after all (maybe the error was misleading)
echo "Trying kadmin.local one more time..."
if sudo kadmin.local -q 'list_principals' >/dev/null 2>&1; then
    echo "✅ kadmin.local actually works!"
    sudo kadmin.local -q "delprinc -force nifi_hive_connector@SE-SANDB.A465-9Q4K.CLOUDERA.SITE" 2>/dev/null || true
    sudo kadmin.local -q "addprinc -randkey nifi_hive_connector@SE-SANDB.A465-9Q4K.CLOUDERA.SITE"
    sudo kadmin.local -q "ktadd -k /tmp/nifi_hive_connector.keytab nifi_hive_connector@SE-SANDB.A465-9Q4K.CLOUDERA.SITE"
    sudo chown ozarate:ozarate /tmp/nifi_hive_connector.keytab
    echo "✅ SUCCESS with kadmin.local!"
    exit 0
fi

# If nothing works, let's at least see what principals exist
echo "🔍 Showing existing principals (to use an existing one):"
sudo kadmin.local -q 'list_principals' 2>/dev/null | grep -E '(hive|hdfs|yarn|HTTP)' | head -10 || echo "Cannot list principals"

echo "❌ Could not create principal"
exit 1
EOF
} | ssh -i "$SSH_KEY" "${SSH_USER}@${MASTER_NODE}" "sudo -S -k -- /bin/bash -s"

if [ $? -eq 0 ]; then
    echo "✅ SUCCESS! Copying files..."
    
    # Copy everything
    scp -i "$SSH_KEY" "${SSH_USER}@${MASTER_NODE}:/tmp/nifi_hive_connector.keytab" "./"
    scp -i "$SSH_KEY" "${SSH_USER}@${MASTER_NODE}:/etc/hive/conf/core-site.xml" ./
    scp -i "$SSH_KEY" "${SSH_USER}@${MASTER_NODE}:/etc/hive/conf/hive-site.xml" ./
    scp -i "$SSH_KEY" "${SSH_USER}@${MASTER_NODE}:/etc/krb5.conf" ./
    
    echo "🎉 READY FOR DEMO!"
    ls -la *.xml *.keytab krb5.conf
    echo
    echo "Next: ./deploy-to-nifi.sh"
    
else
    echo "🚨 FASTEST DEMO OPTION - Use existing service principal:"
    echo "Let's see what service principals already exist that you can use..."
    
    ssh -i "$SSH_KEY" "${SSH_USER}@${MASTER_NODE}" "sudo kadmin.local -q 'list_principals' 2>/dev/null | grep -E '(hive|hdfs)/' | head -5" || echo "Checking other nodes..."
    
    echo
    echo "If you see any hive/hostname or hdfs/hostname principals above,"
    echo "you can use those in NiFi instead of creating a new one!"
fi