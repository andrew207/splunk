#!/bin/sh

# Enable arbitrary users in OpenShift
if ! whoami &> /dev/null; then
  if [ -w /etc/passwd ]; then
    echo "${USER_NAME:-default}:x:$(id -u):0:${USER_NAME:-default} user:${HOME}:/sbin/nologin" >> /etc/passwd
  fi
fi

# Set timezone
cp /usr/share/zoneinfo/$TZ /etc/localtime && echo $TZ >/etc/timezone

FILE=`echo $DOWNLOAD_TARGET | sed -r 's/^.+(splunk-[^-]+).+$/\1/g'`
if ! test -f "$FILE.tar.gz"; then
  echo "$FILE.tar.gz does not exist, was it correctly downloaded in the base image? Killing container..."
  exit 1
fi

# If Splunk is not installed yet (eg. etc/bin were mounted over as empty volumes), install it
if ! test -f "$SPLUNK_HOME/bin/splunk"; then
  echo "Splunk not installed, installing from $FILE.tar.gz..."
  tar xzf $SPLUNK_HOME/$FILE.tar.gz -C /opt
fi
PATH=$PATH:$SPLUNK_HOME/bin

# Apply Docker optimisations. These run on every start because etc/ and system/local
# may be empty volume mounts that shadow whatever was baked into the image.
echo "Applying Docker optimisations..."

mkdir -p $SPLUNK_HOME/etc/system/local

# Fix "unusable filesystem" when Splunkd tries to create files
# Set Splunk DB to volume directory
if ! grep -q 'OPTIMISTIC_ABOUT_FILE_LOCKING' $SPLUNK_HOME/etc/splunk-launch.conf; then
  printf "\nOPTIMISTIC_ABOUT_FILE_LOCKING = 1\nSPLUNK_DB=/splunkdata" >> $SPLUNK_HOME/etc/splunk-launch.conf
fi

# Move KVStore to non-persistent directory due to permissions issues (key file permissions never set correctly when in volume)
if ! grep -q '^\[kvstore\]' $SPLUNK_HOME/etc/system/local/server.conf; then
  printf "\n[kvstore]\ndbPath = $SPLUNK_HOME/var/lib/splunk/kvstore" >> $SPLUNK_HOME/etc/system/local/server.conf
fi

# Set admin password (only honoured by Splunk until the admin user exists)
printf '[user_info]\nUSERNAME = admin\nPASSWORD = %s' "$ADMIN_PASSWORD" > $SPLUNK_HOME/etc/system/local/user-seed.conf

# Reduce/remove log noise:
# splunkd hitting its own web interface
# Splunk changing target indexer successfully
# deploymentserver phonehome successfully
# Reduce historical log files from 5 to 1
# TODO: remove UI access logs as kube-probe health checks hit them constantly and it's useless noise
printf '[splunkd]\ncategory.AutoLoadBalancedConnectionStrategy=WARN\ncategory.HttpPubSubConnection=WARN\ncategory.UiHttpListener=ERROR\ncategory.TcpOutputProc=WARN\nappender.license_usage_maxBackupIndex=1\nappender.license_usage_summary.maxBackupIndex=1\nappender.metrics.maxBackupIndex=1\nappender.audittrail.maxBackupIndex=1\nappender.accesslog.maxBackupIndex=1\nappender.uiaccess.maxBackupIndex=1\nappender.scheduler.maxBackupIndex=1\nappender.remotesearches.maxBackupIndex=1\nappender.idata_ResourceUsage.maxBackupIndex=1\nappender.conf.maxBackupIndex=1\nappender.idata_DiskObjects.maxBackupIndex=1\nappender.idata_KVStore.maxBackupIndex=1\nappender.kvstore_appender.maxBackupIndex=1\nappender.idata_HttpEventCollector.maxBackupIndex=1\nappender.healthreporter.maxBackupIndex=1\nappender.watchdog_appender.maxBackupIndex=1' > $SPLUNK_HOME/etc/log-local.cfg

## Disable hadoop archiver scheduled search
mkdir -p $SPLUNK_HOME/etc/apps/splunk_archiver/local
printf '[Bucket Copy Trigger]\ndisabled = 1' > $SPLUNK_HOME/etc/apps/splunk_archiver/local/savedsearches.conf

## Disable journald input as it's not relevant to our OS
mkdir -p $SPLUNK_HOME/etc/apps/journald_input/local
printf '[journald]\ndisabled = 1' > $SPLUNK_HOME/etc/apps/journald_input/local/inputs.conf
printf '[install]\nstate = disabled' > $SPLUNK_HOME/etc/apps/journald_input/local/app.conf

echo "Starting Splunkd..."

if [ "$(id -u)" = "0" ]; then
  case " $SPLUNK_CLI_ARGS " in
    *" --run-as-root "*) ;;
    *) SPLUNK_CLI_ARGS="$SPLUNK_CLI_ARGS --run-as-root" ;;
  esac
fi

# Run Splunk
if ! /opt/splunk/bin/splunk start $SPLUNK_CLI_ARGS; then
  echo "Splunk failed to start, check args/logs. SPLUNK_CLI_ARGS=$SPLUNK_CLI_ARGS"
  exit 1
fi

# Keep container running
tail -f $SPLUNK_HOME/var/log/splunk/splunkd.log
