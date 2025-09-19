#!/bin/bash

# Try worker0 as the KDC server
SSH_KEY="$HOME/.ssh/cloudera-datahub-key"
SSH_USER="ozarate"
WORKER_NODE="datamart-iqvia-2-poc-worker0.se-sandb.a465-9q4k.cloudera.site"

echo "Testing worker0 as potential KDC server: $WORKER_NODE"

read -s -p "Enter sudo password for $SSH_USER: " SUDO_PASSWORD
echo

# Check if worker0 has the KDC database and create principal
{ echo "$SUDO_PASSWORD"; cat << 'EOF'
echo "Checking for KDC database on worker0..."

if [ -f /var/kerberos/krb5kdc/principal ]; then
    echo "✅ FOUND KDC DATABASE ON WORKER0!"
    
    echo "Creating nifi_hive_connector principal..."
    sudo kadmin.local -q "delprinc -force nifi_hive_connector@SE-SANDB.A465-9Q4K.CLOUDERA.SITE" 2>/dev/null || echo "Principal didn't exist"
    sudo kadmin.local -q "addprinc -randkey nifi_hive_connector@SE-SANDB.A465-9Q4K.CLOUDERA.SITE"
    sudo kadmin.local -q "ktadd -k /tmp/nifi_hive_connector.keytab nifi_hive_connector@SE-SANDB.A465-9Q4K.CLOUDERA.SITE"
    sudo chown ozarate:ozarate /tmp/nifi_hive_connector.keytab
    
    echo "✅ SUCCESS! Principal created on worker0"
    echo "Verifying keytab:"
    klist -kte /tmp/nifi_hive_connector.keytab | head -3
    exit 0
else
    echo "❌ No KDC database on worker0"
    echo "Checking KDC services:"
    sudo systemctl status krb5-kdc 2>/dev/null | grep Active || echo "krb5-kdc not running"
    exit 1
fi
EOF
} | ssh -i "$SSH_KEY" "${SSH_USER}@${WORKER_NODE}" "sudo -S -k -- /bin/bash -s"

if [ $? -eq 0 ]; then
    echo "✅ Found KDC on worker0! Copying files..."
    
    # Update the node list to point to worker0
    echo "$WORKER_NODE" > hive-node-list.txt
    echo "Updated hive-node-list.txt to use worker0"
    
    # Copy files
    scp -i "$SSH_KEY" "${SSH_USER}@${WORKER_NODE}:/tmp/nifi_hive_connector.keytab" "./"
    scp -i "$SSH_KEY" "${SSH_USER}@${WORKER_NODE}:/etc/hive/conf/core-site.xml" ./
    scp -i "$SSH_KEY" "${SSH_USER}@${WORKER_NODE}:/etc/hive/conf/hive-site.xml" ./
    scp -i "$SSH_KEY" "${SSH_USER}@${WORKER_NODE}:/etc/krb5.conf" ./
    
    echo "🎉 SUCCESS! All files ready:"
    ls -la *.xml *.keytab krb5.conf 2>/dev/null
    echo
    echo "Next: ./deploy-to-nifi.sh"
    
else
    echo "Worker0 doesn't have KDC either. Let's check worker1..."
    
    WORKER1="datamart-iqvia-2-poc-worker1.se-sandb.a465-9q4k.cloudera.site"
    echo "Trying $WORKER1..."
    
    { echo "$SUDO_PASSWORD"; echo "[ -f /var/kerberos/krb5kdc/principal ] && echo 'KDC FOUND ON WORKER1' || echo 'No KDC on worker1'"; } | ssh -i "$SSH_KEY" "${SSH_USER}@${WORKER1}" "sudo -S -k -- /bin/bash -s"
fi