#!/bin/bash

# =============================================================================
# Build Hive JDBC URL from Configuration
#
# This script reads a hive-site.xml file, extracts the properties needed
# for a Zookeeper Service Discovery connection, and constructs the full
# JDBC URL.
# =============================================================================

HIVE_SITE_FILE="hive-site.xml"

# --- Pre-flight Check ---
if [ ! -f "$HIVE_SITE_FILE" ]; then
    echo "Error: '$HIVE_SITE_FILE' not found in the current directory."
    exit 1
fi

# --- Helper function to get a property's value from the XML ---
get_property_value() {
    local property_name=$1
    # Grep for the property block, isolate the value line, and extract the content.
    grep -A 2 "<name>${property_name}</name>" "$HIVE_SITE_FILE" | \
    grep '<value>' | \
    sed 's/.*<value>\(.*\)<\/value>.*/\1/'
}

# --- Extract Connection Properties ---
echo "Reading properties from $HIVE_SITE_FILE..."

IS_DYNAMIC=$(get_property_value "hive.server2.support.dynamic.service.discovery")
if [ "$IS_DYNAMIC" != "true" ]; then
    echo "Error: This script is for configurations with Zookeeper Service Discovery enabled."
    exit 1
fi

ZK_QUORUM=$(get_property_value "hive.zookeeper.quorum")
ZK_PORT=$(get_property_value "hive.zookeeper.client.port")
ZK_NAMESPACE=$(get_property_value "hive.server2.zookeeper.namespace")
SERVICE_PRINCIPAL=$(get_property_value "hive.server2.authentication.kerberos.principal")
USE_SSL=$(get_property_value "hive.server2.use.SSL")

# --- Validate that we found the essential properties ---
if [ -z "$ZK_QUORUM" ] || [ -z "$ZK_NAMESPACE" ] || [ -z "$SERVICE_PRINCIPAL" ]; then
    echo "Error: Could not find all required Zookeeper/Kerberos properties in the file."
    exit 1
fi

# --- Assemble the JDBC URL ---
URL="jdbc:hive2://${ZK_QUORUM}:${ZK_PORT}/default"
URL="${URL};serviceDiscoveryMode=zooKeeper;zooKeeperNamespace=${ZK_NAMESPACE}"
URL="${URL};principal=${SERVICE_PRINCIPAL}"

if [ "$USE_SSL" == "true" ]; then
    URL="${URL};ssl=true"
fi

# --- Output the Result ---
echo
echo "Successfully constructed Hive JDBC URL:"
echo "$URL"