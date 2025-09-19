# NiFi Demo Build Playbook

This document outlines the step-by-step process to rebuild the NiFi data ingestion demo environment from scratch.

## Phase 1: Cluster Creation

### 1. Create NiFi Data Hub

- **Template:** Flow Management Light Duty
- This cluster will host the NiFi UI and services.

### 2. Create Data Engineering Data Hub

- **Template:** Data Engineering
- This cluster will host Hive and the flights_optimized table.

### 3. Permissions

#### Initial Setup
- Go to each data hub cluster → manage access, and make sure you have DataHubAdmin and DataHubUser roles
- Check data lake and environment for appropriate permissions

#### Configure Access Within Each Cluster
Go to manage access within each cluster:

> ![Alt text](manage-access-1.png ) *Screenshot showing the cluster management interface with "Manage Access" option highlighted*

For your user, select update roles, and select the appropriate roles:

> ![Alt text](manage-access-2.png ) *Screenshot showing the cluster management interface with "Manage Access" option highlighted*

## Phase 2: Data Preparation (on Data Engineering Hub)

### 1. Create the Hive Table

1. Log into Hue on the Data Engineering cluster
2. Run the following all-in-one SQL script to create the flights_optimized table:

#### Step 1: Create a temporary external table to read the raw CSV data

```sql
CREATE EXTERNAL TABLE IF NOT EXISTS default.flights_external (
    Year INT, 
    Month INT, 
    DayofMonth INT, 
    DayOfWeek INT, 
    FlightDate STRING,
    UniqueCarrier STRING, 
    FlightNum INT, 
    Origin STRING, 
    Dest STRING,
    ArrDelay INT, 
    DepDelay INT, 
    Distance INT
)
ROW FORMAT SERDE 'org.apache.hadoop.hive.serde2.OpenCSVSerde'
WITH SERDEPROPERTIES (
    "separatorChar" = ",", 
    "quoteChar" = "\"",
    "escapeChar" = "\\"
)
STORED AS TEXTFILE
LOCATION 's3a://goes-se-sandbox/data/airlinedata-csv/flights/'
TBLPROPERTIES ("skip.header.line.count"="1");
```

#### Step 2: Create the final, optimized, managed table with a record_id

```sql
CREATE TABLE default.flights_optimized
STORED AS ORC
AS
SELECT *, ROW_NUMBER() OVER() as record_id FROM default.flights_external;
```

#### Step 3: Clean up the temporary table

```sql
DROP TABLE default.flights_external;
```

---

## Additional Resources

### Creating Data Hub with CDP CLI

To create the Data Engineering Data Hub using CDP CLI:

```bash
cdp datahub create-aws-cluster \
--cluster-name datamart-iqvia-poc \
--environment-name se-sandbox-aws \
--cluster-template-name "7.3.1 - Data Engineering: Apache Spark3, Apache Hive, Apache Oozie" \
--instance-groups \
nodeCount=1,instanceGroupName=master,instanceGroupType=GATEWAY,instanceType=m5.4xlarge,attachedVolumeConfiguration=[{volumeSize=100,volumeCount=1,volumeType=gp3}],recoveryMode=MANUAL,volumeEncryption={enableEncryption=false} \
nodeCount=3,instanceGroupName=worker,instanceGroupType=CORE,instanceType=r5d.2xlarge,attachedVolumeConfiguration=[{volumeSize=100,volumeCount=1,volumeType=gp3}],recoveryMode=MANUAL,volumeEncryption={enableEncryption=false} \
nodeCount=1,instanceGroupName=compute,instanceGroupType=CORE,instanceType=r5d.2xlarge,attachedVolumeConfiguration=[{volumeSize=300,volumeCount=1,volumeType=ephemeral}],recoveryMode=MANUAL,volumeEncryption={enableEncryption=false} \
nodeCount=0,instanceGroupName=gateway,instanceGroupType=CORE,instanceType=m5.2xlarge,attachedVolumeConfiguration=[{volumeSize=100,volumeCount=1,volumeType=gp3}],recoveryMode=MANUAL,volumeEncryption={enableEncryption=false} \
--no-multi-az \
--image id=4cddeb69-f611-4d94-bcf1-ee5f59ee0c90,catalogName=cdp-default \
--no-enable-load-balancer
```

---

## Phase 3: Configuration Setup

**Goal:** Securely connect the NiFi cluster to the Hive cluster using automated scripts.

### Prerequisites
- Ensure you have the automation scripts: `gather-hive-details.sh` and `deploy-to-nifi.sh`
- Your SSH private key should be at `~/.ssh/cloudera-datahub-key` (or update the `SSH_KEY` variable in both scripts)

### Step 1: Set Script Permissions
```bash
chmod +x gather-hive-details.sh
chmod +x deploy-to-nifi.sh
```

### Step 2: Configure Target Nodes
Create two text files in the same directory as your scripts:

**hive-node.txt** - Add the hostname of your Data Engineering cluster's master node:
```
your-dataeng-master-hostname.cloudera.site
```

**nifi-node-list.txt** - Add all NiFi cluster node hostnames (one per line):
```
nifi-node1.cloudera.site
nifi-node2.cloudera.site
nifi-node3.cloudera.site
```

### Step 3: Run the Scripts
1. **Gather configuration from Hive cluster:**
   ```bash
   ./gather-hive-details.sh
   ```
   - When prompted, enter your workload password

2. **Deploy configuration to NiFi cluster:**
   ```bash
   ./deploy-to-nifi.sh
   ```
   - When prompted, enter your workload password
   - Type `yes` when asked about connecting to new hosts

**What happens:** These scripts create a secure Kerberos identity for NiFi and deploy the necessary configuration files (`core-site.xml`, `hive-site.xml`, and keytab) to all NiFi nodes.

*Note: Phase 4 (Final NiFi Setup & Verification) will be added in subsequent updates.*