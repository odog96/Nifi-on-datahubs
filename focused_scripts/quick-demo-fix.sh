#!/bin/bash

# =============================================================================
# QUICK DEMO FIX - Create principal on IPA server (where NiFi will look)
# =============================================================================

SSH_KEY="$HOME/.ssh/cloudera-datahub-key"
SSH_USER="ozarate"
PRINCIPAL_NAME="nifi_hive_connector"
REALM="SE-SANDB.A465-9Q4K.CLOUDERA.SITE"

echo "🚀 QUICK DEMO FIX - Creating principal where NiFi will actually look for it..."

# Go straight to first IPA server (most likely to work)
IPA_SERVER="ipaserver0.se-sandb.a465-9q4k.cloudera.site"

echo "Creating principal on $IPA_SERVER (where SSSD will direct NiFi)..."

# Prompt for password once
read -s -p "Enter sudo password for $SSH_USER: " SUDO_PASSWORD
echo

# Create principal and keytab in one shot
{ echo "$SUDO_PASSWORD"; cat << 'EOF'
set -e
echo "🔧 Creating principal on IPA server..."

# Method 1: Try kadmin.local first (fastest)
if sudo kadmin.local -q 'list_principals' >/dev/null 2>&1; then
    echo "✅ KDC database accessible"
    sudo kadmin.local -q "delprinc -force nifi_hive_connector@SE-SANDB.A465-9Q4K.CLOUDERA.SITE" 2>/dev/null || true
    sudo kadmin.local -q "addprinc -randkey nifi_hive_connector@SE-SANDB.A465-9Q4K.CLOUDERA.SITE"
    sudo kadmin.local -q "ktadd -k /tmp/nifi_hive_connector.keytab nifi_hive_connector@SE-SANDB.A465-9Q4K.CLOUDERA.SITE"
    sudo chown ozarate:ozarate /tmp/nifi_hive_connector.keytab
    echo "✅ Principal created successfully"
    exit 0
fi

# Method 2: Try IPA commands
if command -v ipa >/dev/null 2>&1; then
    echo "Trying IPA service command..."
    # Create as service principal
    echo "Adding service principal..."
    sudo ipa service-add nifi-hive-connector/$(hostname -f) 2>/dev/null || echo "Service may exist"
    
    # Get keytab
    sudo ipa-getkeytab -s $(hostname -f) -p nifi-hive-connector/$(hostname -f) -k /tmp/nifi_hive_connector.keytab
    sudo chown ozarate:ozarate /tmp/nifi_hive_connector.keytab
    echo "✅ Service principal created"
    exit 0
fi

echo "❌ Neither kadmin.local nor ipa commands worked on this server"
exit 1
EOF
} | ssh -i "$SSH_KEY" "${SSH_USER}@${IPA_SERVER}" "sudo -S -k -- /bin/bash -s"

if [ $? -eq 0 ]; then
    echo "✅ Principal created! Copying keytab..."
    
    # Copy keytab
    scp -i "$SSH_KEY" "${SSH_USER}@${IPA_SERVER}:/tmp/nifi_hive_connector.keytab" "./nifi_hive_connector.keytab"
    
    # Copy the existing Hive configs from your current master
    HIVE_MASTER=$(cat hive-node-list.txt)
    echo "📁 Copying Hive configs from $HIVE_MASTER..."
    scp -i "$SSH_KEY" "${SSH_USER}@${HIVE_MASTER}:/etc/hive/conf/core-site.xml" ./
    scp -i "$SSH_KEY" "${SSH_USER}@${HIVE_MASTER}:/etc/hive/conf/hive-site.xml" ./
    
    # Use the IPA server's krb5.conf (which NiFi nodes already have)
    scp -i "$SSH_KEY" "${SSH_USER}@${IPA_SERVER}:/etc/krb5.conf" ./
    
    echo "🎉 READY FOR DEMO!"
    echo "Files created:"
    ls -la *.xml *.keytab krb5.conf 2>/dev/null
    echo
    echo "Next: Run ./deploy-to-nifi.sh to deploy to your NiFi nodes"
    
else
    echo "❌ Failed. Trying next IPA server..."
    
    # Try second IPA server
    IPA_SERVER="ipaserver1.se-sandb.a465-9q4k.cloudera.site"
    echo "Trying $IPA_SERVER..."
    
    { echo "$SUDO_PASSWORD"; echo 'sudo kadmin.local -q "addprinc -randkey nifi_hive_connector@SE-SANDB.A465-9Q4K.CLOUDERA.SITE"'; echo 'sudo kadmin.local -q "ktadd -k /tmp/nifi_hive_connector.keytab nifi_hive_connector@SE-SANDB.A465-9Q4K.CLOUDERA.SITE"'; echo 'sudo chown ozarate:ozarate /tmp/nifi_hive_connector.keytab'; } | ssh -i "$SSH_KEY" "${SSH_USER}@${IPA_SERVER}" "sudo -S -k -- /bin/bash -s"
    
    if [ $? -eq 0 ]; then
        scp -i "$SSH_KEY" "${SSH_USER}@${IPA_SERVER}:/tmp/nifi_hive_connector.keytab" "./nifi_hive_connector.keytab"
        echo "✅ Got it from second IPA server!"
    else
        echo "❌ Both IPA servers failed. Check permissions or contact admin."
        exit 1
    fi
fi

echo
echo "🚀 Ready to deploy! Run: ./deploy-to-nifi.sh"