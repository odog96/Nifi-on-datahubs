#!/bin/bash
HOSTS_FILE="nifi-node-list.txt"
SSH_KEY="$HOME/.ssh/cloudera-datahub-key"
SSH_USER="ozarate"

echo "Enter sudo password:"
read -s SUDO_PASS
echo

while read -r HOST; do
    echo "Resetting $HOST to original state..."
    ssh -i "$SSH_KEY" "${SSH_USER}@${HOST}" << INNER_EOF
# Restore SSSD plugin if we disabled it
echo "$SUDO_PASS" | sudo -S bash -c '
    if [ -f /usr/lib64/krb5/plugins/libkrb5/sssd_krb5_locator_plugin.so.disabled ]; then
        mv /usr/lib64/krb5/plugins/libkrb5/sssd_krb5_locator_plugin.so.disabled /usr/lib64/krb5/plugins/libkrb5/sssd_krb5_locator_plugin.so
        echo "  Restored SSSD plugin"
    fi
    
    # Restore krb5.conf.d if we moved it
    if [ -d /etc/krb5.conf.d.backup ]; then
        rm -rf /etc/krb5.conf.d 2>/dev/null
        mv /etc/krb5.conf.d.backup /etc/krb5.conf.d
        echo "  Restored krb5.conf.d"
    fi
    
    # Restore original krb5.conf
    if ls /etc/krb5.conf.backup* 1>/dev/null 2>&1; then
        cp /etc/krb5.conf.backup* /etc/krb5.conf
        echo "  Restored original krb5.conf"
    else
        echo "  No krb5.conf backup found - leaving current"
    fi
    
    # Restart SSSD to apply changes
    systemctl restart sssd
    echo "  Restarted SSSD"
'
echo "Reset complete for $HOST"
echo "---"
INNER_EOF
done < "$HOSTS_FILE"

echo "All nodes reset. The system is back to its original state."
EOF

chmod +x reset_all_nodes.sh
./reset_all_nodes.sh