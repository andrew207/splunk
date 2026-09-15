# Grab base Alpine
FROM alpine:3.17.1
LABEL author="atunnecliffe <andrew@atunnecliffe.com>"

# Set environment variables
ENV HOME /root
ENV SPLUNK_HOME /opt/splunk
ENV DEBIAN_FRONTEND noninteractive
ENV LC_ALL C.UTF-8
ENV LANG en_GB.UTF-8
ENV LANGUAGE en_GB.UTF-8

# ARGS
ARG DOWNLOAD_TARGET=https://download.splunk.com/products/splunk/releases/10.4.3/linux/splunk-10.4.3-4174a2deda5d-linux-amd64.tgz
ARG SPLUNK_CLI_ARGS="--accept-license --no-prompt --run-as-root"
ARG ADMIN_PASSWORD=changeme2019
ARG TZ=Etc/UTC

# ENVS based on ARGS (so you can configure either at build time or runtime)
ENV DOWNLOAD_TARGET $DOWNLOAD_TARGET
ENV SPLUNK_CLI_ARGS $SPLUNK_CLI_ARGS
ENV ADMIN_PASSWORD $ADMIN_PASSWORD
ENV TZ=$TZ

# Add Splunk to env
ENV PATH=${SPLUNK_HOME}/bin:${PATH} HOME=$SPLUNK_HOME

# Add indexed data dir
RUN mkdir -p /splunkdata

# Prepare startup script
WORKDIR ${SPLUNK_HOME}
COPY gosplunk.sh ./gosplunk.sh
RUN chmod +x ./gosplunk.sh

# Install Splunk from the bundled tarball and fix permissions
# Configure user nobody to match unRAID's settings
# Splunk expects users to have an entry in /etc/passwd, OpenShift doesn't generate this so we will create one. 
# See additional code in entrypoint script for writing the file.	
COPY splunk-10.4.3.tar.gz /tmp/splunk.tar.gz

RUN FILE=`echo $DOWNLOAD_TARGET | sed -r 's/^.+(splunk-[^-]+).+$/\1/g'` && \
    tar xzf /tmp/splunk.tar.gz -C /opt && \
    mv /tmp/splunk.tar.gz $SPLUNK_HOME/$FILE.tar.gz && \
    mkdir -p ${SPLUNK_HOME}/etc/system/local && \
    grep -q OPTIMISTIC_ABOUT_FILE_LOCKING ${SPLUNK_HOME}/etc/splunk-launch.conf || \
    printf "\nOPTIMISTIC_ABOUT_FILE_LOCKING = 1\nSPLUNK_DB=/splunkdata" >> ${SPLUNK_HOME}/etc/splunk-launch.conf; \
    grep -q '\[kvstore\]' ${SPLUNK_HOME}/etc/system/local/server.conf || \
    printf "\n[kvstore]\ndbPath = ${SPLUNK_HOME}/var/lib/splunk/kvstore" >> ${SPLUNK_HOME}/etc/system/local/server.conf; \
    printf '[user_info]\nUSERNAME = admin\nPASSWORD = %s' "$ADMIN_PASSWORD" > ${SPLUNK_HOME}/etc/system/local/user-seed.conf && \
    chgrp -R 0 ${SPLUNK_HOME} && \
    chmod -R g=u ${SPLUNK_HOME} && \
    chmod -R 755 ${SPLUNK_HOME} && \
    chgrp -R 0 /splunkdata && \
    chmod -R g=u /splunkdata && \
    chmod -R 755 /splunkdata && \
    chmod -R g=u /etc/passwd

# Install dependancies
# tar: for installing Splunk
# alpine-sdk: provides linkers/builders (gcc -> libgcc/libgcc_s.so.1, binutils) that mongod and other
#             bundled Splunk binaries link against at runtime. Dropping it breaks the internal KVStore:
#             mongod-8.0: error while loading shared libraries: libgcc_s.so.1
# ca-certificates: required to securely download modified glibc
# procps: required as Splunk uses ps with non-busybox arguments
# tzdata: required to set timezone
RUN apk add --no-cache --virtual .deps tar alpine-sdk ca-certificates procps tzdata

# Install custom glibc builder compatible with Splunk
RUN wget -q -O /etc/apk/keys/sgerrand.rsa.pub https://alpine-pkgs.sgerrand.com/sgerrand.rsa.pub && \
    wget https://github.com/sgerrand/alpine-pkg-glibc/releases/download/2.29-r0/glibc-2.29-r0.apk && \
    apk add --force-overwrite glibc-2.29-r0.apk && \
    rm -f glibc-2.29-r0.apk

# Set up ports and volumes
VOLUME ["/apps", "${SPLUNK_HOME}", "/splunkdata"]
EXPOSE 8000 8089 9997 8088 514
 
# Startup
WORKDIR ${SPLUNK_HOME}
ENTRYPOINT [ "./gosplunk.sh" ]
