#!/bin/bash
# Copyright 1999-2018 Alibaba Group Holding Ltd.
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at

#      http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
set -e
export CUSTOM_SEARCH_NAMES="application"
export CUSTOM_SEARCH_LOCATIONS=file:${BASE_DIR}/conf/
export MEMBER_LIST="$MEMBER_LIST"
PLUGINS_DIR="/home/nacos/plugins/peer-finder"
DEFAULT_LOADER_PATH="${BASE_DIR}/plugins,${BASE_DIR}/plugins/health,${BASE_DIR}/plugins/cmdb,${BASE_DIR}/plugins/selector"

# Keep bundled archives outside the data volume so an empty bind mount can be initialized.
# Existing archives and plugin state belong to the volume and must survive container replacement.
mkdir -p "${BASE_DIR}/logs" "${BASE_DIR}/data"
for archive in skills-data.zip agentspec-data.zip; do
  if [[ -f "${BASE_DIR}/data-seed/${archive}" && ! -e "${BASE_DIR}/data/${archive}" ]]; then
    cp "${BASE_DIR}/data-seed/${archive}" "${BASE_DIR}/data/${archive}"
  fi
done
function print_servers() {
   if [[ ! -d "${PLUGINS_DIR}" ]]; then
    echo "" >"$CLUSTER_CONF"
    for server in ${NACOS_SERVERS}; do
      echo "$server" >>"$CLUSTER_CONF"
    done
  else
    bash $PLUGINS_DIR/plugin.sh
    sleep 30
  fi
}

function join_if_exist() {
    if [ -n "$2" ]; then
        echo "$1$2"
    else
        echo ""
    fi
}

# Logback can fall back to DEBUG for a misspelled level. Check only console settings, before starting Java.
function validate_console_levels() {
  local key level
  for key in "${!NACOS_LOG_CONSOLE_@}"; do
    case "${key#NACOS_LOG_CONSOLE_}" in
      LEVEL|ADDRESS_LEVEL|AI_LEVEL|AUTH_LEVEL|CMDB_LEVEL|CONFIG_LEVEL|CONFIG_TRACE_LEVEL|CORE_LEVEL|\
      ISTIO_LEVEL|JRAFT_LEVEL|K8S_LEVEL|NAMING_LEVEL|PERSISTENCE_LEVEL|PLUGIN_LEVEL) ;;
      *_LEVEL)
        echo "Unsupported console log setting: ${key}" >&2
        exit 1
        ;;
      *) continue ;;
    esac
    level=${!key}
    case "${level^^}" in
      "") unset "${key}" ;;
      TRACE|DEBUG|INFO|WARN|ERROR|OFF) export "${key}=${level^^}" ;;
      *)
        echo "${key} must be TRACE, DEBUG, INFO, WARN, ERROR or OFF." >&2
        exit 1
        ;;
    esac
  done
}

LOGGING_CONFIG_FILE="${BASE_DIR}/conf/nacos-logback.xml"
if [[ "${NACOS_LOG_CONSOLE_ENABLED}" == "true" ]]; then
  validate_console_levels
  LOGGING_CONFIG_FILE="${BASE_DIR}/conf/nacos-logback-console.xml"
fi

#===========================================================================================
# JVM Configuration
#===========================================================================================
Xms=$(join_if_exist "-Xms" ${JVM_XMS})
Xmx=$(join_if_exist "-Xmx" ${JVM_XMX})
Xmn=$(join_if_exist "-Xmn" ${JVM_XMN})
XX_MS=$(join_if_exist "-XX:MetaspaceSize=" ${JVM_MS})
XX_MMS=$(join_if_exist "-XX:MaxMetaspaceSize=" ${JVM_MMS})

if [[ "${MODE}" == "standalone" ]]; then
  JAVA_OPT="${JAVA_OPT} $Xms $Xmx $Xmn"
  JAVA_OPT="${JAVA_OPT} -Dnacos.standalone=true"
else
  if [[ "${EMBEDDED_STORAGE}" == "embedded" ]]; then
    JAVA_OPT="${JAVA_OPT} -DembeddedStorage=true"
  fi
  JAVA_OPT="${JAVA_OPT} -server $Xms $Xmx $Xmn $XX_MS $XX_MMS"
  if [[ "${NACOS_DEBUG}" == "y" ]]; then
    JAVA_OPT="${JAVA_OPT} -agentlib:jdwp=transport=dt_socket,server=y,suspend=n,address=*:9555"
  fi
  JAVA_OPT="${JAVA_OPT} -XX:-OmitStackTraceInFastThrow -XX:+HeapDumpOnOutOfMemoryError -XX:HeapDumpPath=${BASE_DIR}/logs/java_heapdump.hprof"
  JAVA_OPT="${JAVA_OPT} -XX:-UseLargePages"
  print_servers
fi

#===========================================================================================
# Setting system properties
#===========================================================================================
# set  mode that Nacos Server function of split
if [[ "${FUNCTION_MODE}" == "config" ]]; then
  JAVA_OPT="${JAVA_OPT} -Dnacos.functionMode=config"
elif [[ "${FUNCTION_MODE}" == "naming" ]]; then
  JAVA_OPT="${JAVA_OPT} -Dnacos.functionMode=naming"
elif [[ "${FUNCTION_MODE}" == "microservice" ]]; then
  JAVA_OPT="${JAVA_OPT} -Dnacos.functionMode=microservice"
elif [[ "${FUNCTION_MODE}" == "ai" ]]; then
  JAVA_OPT="${JAVA_OPT} -Dnacos.functionMode=ai"
fi
# set nacos server ip
if [[ ! -z "${NACOS_SERVER_IP}" ]]; then
  JAVA_OPT="${JAVA_OPT} -Dnacos.server.ip=${NACOS_SERVER_IP}"
fi

if [[ ! -z "${USE_ONLY_SITE_INTERFACES}" ]]; then
  JAVA_OPT="${JAVA_OPT} -Dnacos.inetutils.use-only-site-local-interfaces=${USE_ONLY_SITE_INTERFACES}"
fi

if [[ ! -z "${PREFERRED_NETWORKS}" ]]; then
  JAVA_OPT="${JAVA_OPT} -Dnacos.inetutils.preferred-networks=${PREFERRED_NETWORKS}"
fi

if [[ ! -z "${IGNORED_INTERFACES}" ]]; then
  JAVA_OPT="${JAVA_OPT} -Dnacos.inetutils.ignored-interfaces=${IGNORED_INTERFACES}"
fi

### If turn on auth system:
if [[ ! -z "${NACOS_AUTH_ENABLE}" ]]; then
  JAVA_OPT="${JAVA_OPT} -Dnacos.core.auth.enabled=${NACOS_AUTH_ENABLE}"
fi

if [[ ! -z "${NACOS_AUTH_ADMIN_ENABLE}" ]]; then
  JAVA_OPT="${JAVA_OPT} -Dnacos.core.auth.admin.enabled=${NACOS_AUTH_ADMIN_ENABLE}"
fi

if [[ ! -z "${NACOS_AUTH_CONSOLE_ENABLE}" ]]; then
  JAVA_OPT="${JAVA_OPT} -Dnacos.core.auth.console.enabled=${NACOS_AUTH_CONSOLE_ENABLE}"
fi

if [[ -z "${NACOS_AUTH_TOKEN}" ]]; then
  echo "env NACOS_AUTH_TOKEN must be set with Base64 String."
  exit 255
fi

if [[ -z "${NACOS_AUTH_IDENTITY_KEY}" ]]; then
  echo "env NACOS_AUTH_IDENTITY_KEY must be set."
  exit 255
fi

if [[ -z "${NACOS_AUTH_IDENTITY_VALUE}" ]]; then
  echo "env NACOS_AUTH_IDENTITY_VALUE must be set."
  exit 255
fi

if [[ "${PREFER_HOST_MODE}" == "hostname" ]]; then
  JAVA_OPT="${JAVA_OPT} -Dnacos.preferHostnameOverIp=true"
fi
JAVA_OPT="${JAVA_OPT} -Dnacos.member.list=${MEMBER_LIST}"

if [[ ! -z "${NACOS_DEPLOYMENT_TYPE}" ]]; then
  JAVA_OPT="${JAVA_OPT} -Dnacos.deployment.type=${NACOS_DEPLOYMENT_TYPE}"
fi

JAVA_MAJOR_VERSION=$($JAVA -version 2>&1 | sed -E -n 's/.* version "([0-9]*).*$/\1/p')
if [[ "$JAVA_MAJOR_VERSION" -ge "9" ]]; then
  JAVA_OPT="${JAVA_OPT} -Xlog:gc*:file=${BASE_DIR}/logs/nacos_gc.log:time,tags:filecount=10,filesize=102400"
  JAVA_OPT="${JAVA_OPT} --add-opens=java.base/java.lang=ALL-UNNAMED"
  JAVA_OPT="${JAVA_OPT} --add-opens=java.base/java.lang.reflect=ALL-UNNAMED"
  JAVA_OPT="${JAVA_OPT} --add-opens=java.base/java.util=ALL-UNNAMED"
else
  JAVA_OPT="${JAVA_OPT} -XX:+UseConcMarkSweepGC -XX:+UseCMSCompactAtFullCollection -XX:CMSInitiatingOccupancyFraction=70 -XX:+CMSParallelRemarkEnabled -XX:SoftRefLRUPolicyMSPerMB=0 -XX:+CMSClassUnloadingEnabled -XX:SurvivorRatio=8 "
  JAVA_OPT_EXT_FIX="-Djava.ext.dirs=${JAVA_HOME}/jre/lib/ext:${JAVA_HOME}/lib/ext"
  JAVA_OPT="${JAVA_OPT} -Xloggc:${BASE_DIR}/logs/nacos_gc.log -verbose:gc -XX:+PrintGCDetails -XX:+PrintGCDateStamps -XX:+PrintGCTimeStamps -XX:+UseGCLogFileRotation -XX:NumberOfGCLogFiles=10 -XX:GCLogFileSize=100M"
fi

LOADER_PATH="${DEFAULT_LOADER_PATH}"
if [[ -n "${NACOS_EXT_PLUGIN_DIRS}" ]]; then
  LOADER_PATH="${LOADER_PATH},${NACOS_EXT_PLUGIN_DIRS}"
fi

JAVA_OPT="${JAVA_OPT} -Dloader.path=${LOADER_PATH}"
JAVA_OPT="${JAVA_OPT} -Dnacos.home=${BASE_DIR}"
JAVA_OPT="${JAVA_OPT} -jar ${BASE_DIR}/target/nacos-server.jar"
JAVA_OPT="${JAVA_OPT} ${JAVA_OPT_EXT}"
JAVA_OPT="${JAVA_OPT} --spring.config.additional-location=${CUSTOM_SEARCH_LOCATIONS}"
JAVA_OPT="${JAVA_OPT} --spring.config.name=${CUSTOM_SEARCH_NAMES}"
JAVA_OPT="${JAVA_OPT} --logging.config=${LOGGING_CONFIG_FILE}"
JAVA_OPT="${JAVA_OPT} --server.max-http-request-header-size=524288"

echo "Nacos is starting, you can docker logs your container"
exec $JAVA ${JAVA_OPT}
