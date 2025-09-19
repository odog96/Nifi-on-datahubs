#!/bin/bash
HOSTS_FILE="nifi-node-list.txt"
SSH_KEY="$HOME/.ssh/cloudera-datahub-key"
SSH_USER="ozarate"

echo "Enter sudo password:"
read -s SUDO_PASS

while read -r HOST; do
    echo "Fixing $HOST..."
    ssh -i "$SSH_KEY" "${SSH_USER}@${HOST}" << INNER_EOF
echo "$SUDO_PASS" | sudo -S mv /usr/lib64/krb5/plugins/libkrb5/sssd_krb5_locator_plugin.so /usr/lib64/krb5/plugins/libkrb5/sssd_krb5_locator_plugin.so.disabled 2>/dev/null
echo "$SUDO_PASS" | sudo -S find /var/lib/sss -name "kdcinfo*" -delete 2>/dev/null
echo "$SUDO_PASS" | sudo -S sss_cache -E
echo "$SUDO_PASS" | sudo -S systemctl restart sssd
echo "Testing on $HOST:"
kinit -kt /var/lib/nifi/keytabs/nifi_hive_connector.keytab nifi_hive_connector@SE-SANDB.A465-9Q4K.CLOUDERA.SITE 2>&1
INNER_EOF
done < "$HOSTS_FILE"
