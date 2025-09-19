#!/bin/bash

# Print current environment for debugging
echo "=== Current Environment ==="
echo "KRB5CCNAME: ${KRB5CCNAME}"
echo "User: $(whoami)"
echo "Ticket cache location: /tmp/krb5cc_390000663"
ls -la /tmp/krb5cc_390000663
echo "Klist output:"
klist
echo "=========================="

# Set environment
export KRB5CCNAME=FILE:/tmp/krb5cc_390000663
export HADOOP_OPTS="-Djava.security.krb5.conf=/etc/krb5.conf \
  -Djavax.security.auth.useSubjectCredsOnly=false \
  -Dsun.security.krb5.debug=true \
  -Djava.security.krb5.ticket.cache=/tmp/krb5cc_390000663"

echo "Starting beeline with debug enabled..."
beeline "$@"
