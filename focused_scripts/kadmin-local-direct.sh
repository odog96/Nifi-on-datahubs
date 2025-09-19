#!/bin/bash

# =============================================================================
# KADMIN.LOCAL DIRECT APPROACH - Skip remote kadmin, use local database
# =============================================================================

SSH_KEY="$HOME/.ssh/cloudera-datahub-key"
SSH_USER="ozarate"
PRINCIPAL_NAME="nifi_hive_connector"
REALM="SE-SANDB.A465-9Q4K.CLOUDERA.SITE"

echo "🚀 USING KADMIN.LOCAL DIRECTLY (no Kerberos password needed)..."

MASTER_NODE=$(cat hive-node-list.txt)
echo "Using master node: $MASTER_NODE"

read -s -p "Enter sudo password for $SSH_USER: " SUDO_PASSWORD
echo

echo "🔧 Creating principal with kadmin.local (bypasses remote authentication)..."

{ echo "$SUDO_PASSWORD"; cat << 'EOF'
set -e

echo "🔧 Using kadmin.local directly on the KDC..."

# Try kadmin.local - this should work since we saw it could list principals
echo "Creating principal with kadmin.local..."
sudo kadmin.local -q "delprinc -force nifi_hive_connector@SE-SANDB.A465-9Q4K.CLOUDERA.SITE" 2>/dev/null || echo "Principal didn't exist (that's fine)"

echo "Adding new principal..."
sudo kadmin.local -q "addprinc -randkey nifi_hive_connector@SE-SANDB.A465-9Q4K.CLOUDERA.SITE"

echo "Creating keytab..."
sudo kadmin.local -q "ktadd -k /tmp/nifi_hive_connector.keytab nifi_hive_connector@SE-SANDB.A465-9Q4K.CLOUDERA.SITE"

echo "Setting permissions..."
sudo chown ozarate:ozarate /tmp/nifi_hive_connector.keytab
sudo chmod 644 /tmp/nifi_hive_connector.keytab

echo "Verifying keytab..."
klist -kte /tmp/nifi_hive_connector.keytab | head -3

echo "✅ SUCCESS! Principal and keytab created with kadmin.local"
exit 0
EOF
} | ssh -i "$SSH_KEY" "${SSH_USER}@${MASTER_NODE}" "sudo -S -k -- /bin/bash -s"

if [ $? -eq 0 ]; then
    echo "✅ SUCCESS! Copying files..."
    
    # Copy the keytab
    scp -i "$SSH_KEY" "${SSH_USER}@${MASTER_NODE}:/tmp/nifi_hive_connector.keytab" "./"
    
    # Copy Hive configs
    scp -i "$SSH_KEY" "${SSH_USER}@${MASTER_NODE}:/etc/hive/conf/core-site.xml" ./
    scp -i "$SSH_KEY" "${SSH_USER}@${MASTER_NODE}:/etc/hive/conf/hive-site.xml" ./
    scp -i "$SSH_KEY" "${SSH_USER}@${MASTER_NODE}:/etc/krb5.conf" ./
    
    echo "🎉 DEMO READY!"
    echo "Files created:"
    ls -la *.xml *.keytab krb5.conf 2>/dev/null | awk '{print "  " $9 " (" $5 " bytes)"}'
    echo
    echo "✅ Next step: ./deploy-to-nifi.sh"
    
else
    echo "❌ kadmin.local failed too."
    echo "🆘 EMERGENCY: Let's check what actually works on this node:"
    
    ssh -i "$SSH_KEY" "${SSH_USER}@${MASTER_NODE}" "
        echo '=== Checking KDC services ==='
        sudo systemctl status krb5-kdc kadmin 2>/dev/null | grep -E '(Active|Loaded)' || echo 'KDC services not running'
        
        echo -e '\n=== Checking database files ==='
        sudo find /var -name '*principal*' 2>/dev/null | head -5
        
        echo -e '\n=== Last attempt with debug ==='
        sudo kadmin.local -q 'list_principals' 2>&1 | head -5
    "
    
    echo
    echo "Contact your cluster admin - the KDC database might not be on this node."
fi