#!/bin/bash
echo "⭐⭐⭐⭐⭐⭐⭐⭐⭐⭐⭐⭐⭐"
echo "   Starbound Ampere Server   "
echo "⭐⭐⭐⭐⭐⭐⭐⭐⭐⭐⭐⭐⭐"

DIR_SERVER_ROOT="${DIR_SERVER_ROOT:-/server}"
DIR_DATA_ROOT="${DIR_DATA_ROOT:-/data}"
DIR_STEAMCMD_ROOT="${DIR_DATA_ROOT}/steam/steamcmd"
DIR_WORKSHOP_ROOT="${DIR_DATA_ROOT}/steam"
DIR_WORKSHOP_CONTENT="${DIR_WORKSHOP_ROOT}/steamapps/workshop/content/211820"
HOME="${DIR_DATA_ROOT}/steam/home"

PATH_CONFIG_ENV="${DIR_DATA_ROOT}/config/config.env"
PATH_CONFIG_SBINIT="${DIR_DATA_ROOT}/config/sbinit.config"
PATH_CONFIG_WS="${DIR_DATA_ROOT}/config/workshop_data.json"
PATH_LOG="${DIR_DATA_ROOT}/container.log"

CONTAINER_ABORT_RECORD="${DIR_SERVER_ROOT}/abort.log"
CONTAINER_ABORT_MAX=3

CONTAINER_HALT() {
    rm -f "${CONTAINER_ABORT_RECORD}"
    trap "exit 0" SIGINT
    echo "⏸️ HALT: $*"
    while true; do
        sleep 1
    done
}

CONTAINER_ABORT() {
    CONTAINER_ABORT_COUNT=0
    if [[ -f "$CONTAINER_ABORT_RECORD" ]]; then
        CONTAINER_ABORT_COUNT=$(<"${CONTAINER_ABORT_RECORD}")
        if [[ ! $CONTAINER_ABORT_COUNT =~ ^[0-9]+$ ]]; then
            CONTAINER_ABORT_COUNT=0
        fi
    fi
    ((CONTAINER_ABORT_COUNT++))
    echo "❌ ABORT (${CONTAINER_ABORT_COUNT}/${CONTAINER_ABORT_MAX}): $*" >&2
    echo "${CONTAINER_ABORT_COUNT}" > "${CONTAINER_ABORT_RECORD}"
    if [[ $CONTAINER_ABORT_COUNT -ge $CONTAINER_ABORT_MAX ]]; then
        CONTAINER_HALT "Failing too much, manual restart required."
    fi
    sleep 0.5 # Yeah, this gives time for tee to write
    exit 1
}

echo "🚧 Preparing data directories..."
DATA_DIRECTORIES=("${DIR_DATA_ROOT}"
                  "${DIR_DATA_ROOT}/asset"
                  "${DIR_DATA_ROOT}/backup"
                  "${DIR_DATA_ROOT}/config"
                  "${DIR_DATA_ROOT}/mods"
                  "${DIR_DATA_ROOT}/steam"
                  "${DIR_DATA_ROOT}/steam/steamapps"
                  "${DIR_DATA_ROOT}/steam/steamcmd"
                  "${DIR_DATA_ROOT}/storage"
                  "${HOME}"
                 )
for LOOP_DATA_DIRECTORIES in "${DATA_DIRECTORIES[@]}"; do
    if [[ -d $LOOP_DATA_DIRECTORIES ]]; then
        if ! [[ -r $LOOP_DATA_DIRECTORIES && -w $LOOP_DATA_DIRECTORIES && -x $LOOP_DATA_DIRECTORIES ]]; then
            echo "  ❌ $LOOP_DATA_DIRECTORIES is not accessable by $(id -u):$(id -g), paused until this is resolved."
            until [[ -r $LOOP_DATA_DIRECTORIES && -w $LOOP_DATA_DIRECTORIES && -x $LOOP_DATA_DIRECTORIES ]]; do
                stat -c "    ❌ Current permission of [$LOOP_DATA_DIRECTORIES]: %A(%a) %U(%u) %G(%g)" $LOOP_DATA_DIRECTORIES
                sleep 5
            done
        fi
        echo "  ✔️ $LOOP_DATA_DIRECTORIES"
    else
        mkdir -m 755 -p "${LOOP_DATA_DIRECTORIES}" || CONTAINER_ABORT "Failed to create ${LOOP_DATA_DIRECTORIES}..."
        echo "  ✔️ $LOOP_DATA_DIRECTORIES (Created)"
    fi
done

echo "🚧 Logging started" | tee "$PATH_LOG"
exec 3>&1 4>&2
{
if [[ ! -f "${PATH_CONFIG_ENV}" ]]; then
    echo "🚧 Creating config file..."
    tee "${PATH_CONFIG_ENV}" <<EOF >/dev/null
# Your Steam credentials, required to download retail asset, workshop mods are always downloaded anonymously.
# Default: "anonymous"
# Example: "myusername mypassword"
STEAM_LOGIN="$STEAM_LOGIN"

# Starbound will be launched after all update operations (if any) are finished. If packed.pak is missing, this script will not launch the game.
# Default: true
LAUNCH_GAME=$LAUNCH_GAME

# Backup save data on start, before any update and game launch.
# Default: true
BACKUP_ENABLED=$BACKUP_ENABLED

# Decides how many copies of backup data will be kept.
# Default: 10
BACKUP_VERSIONS=$BACKUP_VERSIONS

# Number of seconds that must be passed before a backup task can run again, this is to prevent backups being overwritten by broken repeatedly restarting container.
# Default: 1800
BACKUP_COOLDOWN=$BACKUP_COOLDOWN

# Include manual mods in backup.
# Default: false
BACKUP_MODS_MANUAL=$BACKUP_MODS_MANUAL

# Include workshop mods in backup.
# Default: false
BACKUP_MODS_WORKSHOP=$BACKUP_MODS_WORKSHOP

# Decides whether to download retail asset or not, need to set STEAM_LOGIN for this. Only need to run once to get the file.
# Default: false
UPDATE_RETAIL_ASSET=$UPDATE_RETAIL_ASSET

# Decides whether to update workshop mods or not, whilst skipping already installed mods.
# Default: false
UPDATE_WORKSHOP=$UPDATE_WORKSHOP

# A list of Steam workshop ids of individual mods, the id can be obtained from the URL of the item page,
# the following URL has the id of 1115920474, this is what we needed.
# https://steamcommunity.com/workshop/filedetails/?id=1115920474
# Default: (empty)
# Example: 1115920474,729427436
WORKSHOP_ITEMS=$WORKSHOP_ITEMS

# A list of Steam workshop ids, but only for collections.
# Default: (empty)
# Example: 3468099241
WORKSHOP_COLLECTIONS=$WORKSHOP_COLLECTIONS

# Workshop mods are downloaded in groups to avoid downloading a huge list all at once, this option decides the group size, set to 0 to turn off.
# Default: 20
WORKSHOP_CHUNK=$WORKSHOP_CHUNK

# Number of retries should be performed when there are errors downloading mods, container will exit after all retries are exhausted.
# Default: 3
WORKSHOP_MAX_RETRY=$WORKSHOP_MAX_RETRY

EOF
else
    echo "🚧 Reading config file..."
    source "${PATH_CONFIG_ENV}"
fi

if [[ ! -f "${PATH_CONFIG_SBINIT}" ]]; then
    echo "🚧 Creating sbinit config file..."
    tee "${PATH_CONFIG_SBINIT}" <<EOF >/dev/null
{
    "assetDirectories": [],
    "assetsSettings": {
        "missingImage" : "/assetmissing.png",
        "missingAudio" : "/assetmissing.wav"
    },
    "defaultConfiguration": {
        "allowAssetsMismatch": true,
        "gameServerBind": "*",
        "maxTeamSize": 64,
        "queryServerBind": "*",
        "rconServerBind": "*"
    },
    "includeUGC": false,
    "storageDirectory": ""
}
EOF
else
    echo "🚧 Updating data paths in sbinit config file..."
fi
if ! jq -e . "${PATH_CONFIG_SBINIT}" >> "$PATH_LOG" 2>&1; then
    CONTAINER_HALT "Invalid ${PATH_CONFIG_SBINIT}, please fix or delete it and restart container."
fi
SBINIT_JSON=$(jq --arg O "${DIR_SERVER_ROOT}/osb/assets" \
                 --arg A "${DIR_DATA_ROOT}/asset" \
                 --arg M "${DIR_DATA_ROOT}/mods" \
                 --arg S "${DIR_DATA_ROOT}/storage" \
                 '.assetDirectories=[$O, $A, $M] | .storageDirectory=$S' \
                 "${PATH_CONFIG_SBINIT}") || CONTAINER_HALT "Invalid ${PATH_CONFIG_SBINIT}, please fix or delete it and restart container."
echo "$SBINIT_JSON" > "${PATH_CONFIG_SBINIT}"

# Decide how to run programs.
if [[ "$TARGETPLATFORM" == "linux/amd64" ]]; then
    RUNNER='./'
    echo "🚧 x86"
else
    RUNNER='box64 '
    echo "🚧 arm64, ${RUNNER}"
fi

# Backup save data on start.
if [[ ${BACKUP_ENABLED,,} == true ]]; then
    echo "💾 Backup enabled."
    rm -f "${DIR_DATA_ROOT}/backup/"zi??????
    BACKUP_LATEST=$(find "${DIR_DATA_ROOT}/backup" -type f | grep -E "\/universe_[0-9]{10}.zip$" | sort -r | head -1 | sed -r "s/.*\/universe_([0-9]{10}).zip$/\1/g")
    BACKUP_COOLNESS=$(($(date +%s) - ${BACKUP_LATEST:-0}))
    if [[ $BACKUP_COOLNESS -lt $BACKUP_COOLDOWN ]]; then
        echo "  ❌ There are archive(s) younger than $BACKUP_COOLDOWN seconds ($BACKUP_COOLNESS s), skipping backup task."
    else
        BACKUP_NEWFILE="${DIR_DATA_ROOT}/backup/universe_$(date +%s).zip"
        pushd "${DIR_DATA_ROOT}" > /dev/null
        echo "  📁 Save file"
        zip "${BACKUP_NEWFILE}" -1or "./storage" -x "*/starbound_server.log.*"
        if [[ ${BACKUP_MODS_MANUAL,,} == true ]]; then
            echo "  📁 Manual mods"
            zip "${BACKUP_NEWFILE}" -1uor "./mods" -i "*.pak" -x "*/workshop-*.pak"
        fi
        if [[ ${BACKUP_MODS_WORKSHOP,,} == true ]]; then
            echo "  📁 Workshop mods"
            zip "${BACKUP_NEWFILE}" -1uor "./mods" -i "*/workshop-*.pak"
        fi
        popd > /dev/null
        if unzip -tqq "${BACKUP_NEWFILE}"; then
            echo "  ✔️ $(du -shb "${BACKUP_NEWFILE}")"
            find "${DIR_DATA_ROOT}/backup" -type f | grep -E "\/universe_[0-9]{10}.zip$" | sort | head -n -$BACKUP_VERSIONS | xargs -n1 rm -fv
        else
            mv "${BACKUP_NEWFILE}" "${BACKUP_NEWFILE/%.zip/.fail}"
            echo "  ❌ Backup verification failed, skipping rotation."
        fi
    fi
else
    echo "💾 Backup disabled."
fi

# SteamCMD functions...
STEAMCMD_VERBOSE=false
STEAMCMD_RUN() {
    (
        cd "${DIR_STEAMCMD_ROOT}" || exit 1
        if [[ ! -f "linux64/steamcmd" ]]; then
            echo "❌ SteamCMD is not installed..."
            exit 1
        fi
        for ((STEAMCMD_RETRY = 1; STEAMCMD_RETRY <= 5; STEAMCMD_RETRY++)); do
            if [[ ${STEAMCMD_VERBOSE,,} == true ]]; then
                ${RUNNER}linux64/steamcmd "$@"
            else
                ${RUNNER}linux64/steamcmd "$@" >> "$PATH_LOG"
            fi
            STEAMCMD_STATUS=$?
            if [[ ${STEAMCMD_STATUS} -ne 42 ]]; then
                exit ${STEAMCMD_STATUS}
            fi
            echo "🚧 SteamCMD requested a restart (${STEAMCMD_RETRY}/5)..."
        done
        echo "❌ SteamCMD kept asking for a restart (exit code 42)."
        exit 1
    )
}

STEAMCMD_PREPARE() {
    (
        cd "${DIR_STEAMCMD_ROOT}" || exit 1
        if [[ ! -f "linux64/steamcmd" ]]; then
            echo "🚧 Installing SteamCMD..."
            rm -rf linux32 linux64 package public siteserverui steamcmd.sh
            curl -fL -O "https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz" || exit 1
            tar zxvf "steamcmd_linux.tar.gz" || exit 1
            rm "steamcmd_linux.tar.gz"
            ${RUNNER}linux32/steamcmd +quit >> "$PATH_LOG"
            echo "  📖 Exit code: $?"
            if [[ ! -f "linux64/steamcmd" ]]; then
                echo "❌ Installation failed."
                exit 1
            fi
        fi
        echo "🚧 Warming up SteamCMD..."
        STEAMCMD_RUN +quit
    ) || CONTAINER_ABORT "Unable to prepare SteamCMD..."
}

# Download the reatil packed.pak
# Pinned asset manifest 2755498507246012069
# sha256 fd2daa44332fa1b834ec6b52bdbf027235c4dcb8560aac9d265f7ab6d6d462fb
# https://steamdb.info/depot/533831/
if [[ ${UPDATE_RETAIL_ASSET,,} == true ]]; then
    echo "🚧 Downloading Starbound asset..."
    PATH_RETAIL_ASSET="${DIR_DATA_ROOT}/steam/steamcmd/linux64/steamapps/content/app_533830/depot_533831/assets/packed.pak"
    HASH_RETAIL_ASSET="fd2daa44332fa1b834ec6b52bdbf027235c4dcb8560aac9d265f7ab6d6d462fb"
    if [[ -f "${DIR_DATA_ROOT}/asset/packed.pak" ]] && echo "${HASH_RETAIL_ASSET} ${DIR_DATA_ROOT}/asset/packed.pak" | sha256sum --check --status; then
        echo "  ✔️ packed.pak already matches the pinned manifest."
    else
        STEAMCMD_PREPARE
        STEAMCMD_VERBOSE=true
        STEAMCMD_RUN +login $STEAM_LOGIN +download_depot 533830 533831 2755498507246012069 +quit
        STEAMCMD_VERBOSE=false
        if [[ ! -f "${PATH_RETAIL_ASSET}" ]]; then
            CONTAINER_ABORT "Unable to download Starbound asset, file not found..."
        fi
        if echo "${HASH_RETAIL_ASSET} ${PATH_RETAIL_ASSET}" | sha256sum --check --status; then
            cp -fv "${PATH_RETAIL_ASSET}" "${DIR_DATA_ROOT}/asset/packed.pak"
            echo "  ✔️ Download finished."
        else
            echo "  ❌ Hash mismatch: $(sha256sum "${PATH_RETAIL_ASSET}")"
            echo "  ❌ Expect ${HASH_RETAIL_ASSET}"
            CONTAINER_ABORT "Unable to download Starbound asset, file corrupted..."
        fi
    fi
fi

if [[ ${UPDATE_WORKSHOP,,} == true ]]; then
    echo "⚙️ Workshop content update enabled."
    WORKSHOP_SCRIPT_BASE="+@NoPromptForPassword 1 +@sSteamCmdForcePlatformType linux +@sSteamCmdForcePlatformBitness 64 +force_install_dir ${DIR_WORKSHOP_ROOT}"

    # Removes anything non-digit, keep numbers that are 9-10 digits, deduplication and sort, and output a json array.
    WORKSHOP_LIST_TO_ARRAY() {
        jq --null-input --arg LIST "$1" '[$LIST | scan("\\b[0-9]{9,10}\\b")] | unique'
    }

    # Convert the json array to comma list.
    WORKSHOP_ARRAY_TO_LIST() {
        jq --null-input --raw-output --argjson LIST "$1" '$LIST | join(",")'
    }

    # Convert the json array to Steam API POST body.
    WORKSHOP_ARRAY_TO_QUERY() {
        jq --null-input --raw-output --arg NAME "$1" --argjson IDS "$2" '"\($NAME)=\($IDS | length)&" + ($IDS | to_entries | map("publishedfileids[\(.key)]=\(.value)") | join("&"))'
    }

    WORKSHOP_ITEMS_JSON=$(WORKSHOP_LIST_TO_ARRAY "$WORKSHOP_ITEMS")
    WORKSHOP_ITEMS_COUNT=$(echo "$WORKSHOP_ITEMS_JSON" | jq 'length')
    echo "  📖 Items (${WORKSHOP_ITEMS_COUNT}): $(WORKSHOP_ARRAY_TO_LIST "$WORKSHOP_ITEMS_JSON")"

    WORKSHOP_COLLECTIONS_JSON=$(WORKSHOP_LIST_TO_ARRAY "$WORKSHOP_COLLECTIONS")
    WORKSHOP_COLLECTIONS_COUNT=$(echo "$WORKSHOP_COLLECTIONS_JSON" | jq 'length')
    echo "  📖 Collections (${WORKSHOP_COLLECTIONS_COUNT}): $(WORKSHOP_ARRAY_TO_LIST "$WORKSHOP_COLLECTIONS_JSON")"

    echo "  🔧 Combining all the ids..."
    if [[ $WORKSHOP_COLLECTIONS_COUNT -gt 0 ]]; then
        # https://steamapi.xpaw.me/ISteamRemoteStorage#GetCollectionDetails
        WORKSHOP_COLLECTIONS_EXPANDED=$(
            curl -fsS "https://api.steampowered.com/ISteamRemoteStorage/GetCollectionDetails/v1/" -d "$(WORKSHOP_ARRAY_TO_QUERY collectioncount "$WORKSHOP_COLLECTIONS_JSON")" |
            jq '[.response.collectiondetails[].children[]?.publishedfileid]'
        )
        if [[ -z "$WORKSHOP_COLLECTIONS_EXPANDED" ]]; then
            CONTAINER_ABORT "Steam API GetCollectionDetails failed."
        fi
    else
        WORKSHOP_COLLECTIONS_EXPANDED="[]"
    fi

    WORKSHOP_COMBINED_JSON=$(jq --null-input --argjson I "$WORKSHOP_ITEMS_JSON" --argjson C "$WORKSHOP_COLLECTIONS_EXPANDED" '$I + $C | unique')
    WORKSHOP_COMBINED_COUNT=$(echo "$WORKSHOP_COMBINED_JSON" | jq 'length')

    if [[ $WORKSHOP_COMBINED_COUNT -gt 0 ]]; then
        # https://steamapi.xpaw.me/ISteamRemoteStorage#GetPublishedFileDetails
        WORKSHOP_FINAL_JSON=$(
            curl -fsS "https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/" -d "$(WORKSHOP_ARRAY_TO_QUERY itemcount "$WORKSHOP_COMBINED_JSON")" |
            jq '[.response.publishedfiledetails[] | select(.consumer_app_id == 211820) | {title, publishedfileid, time_updated, file_size}]'
        )
        if [[ -z "$WORKSHOP_FINAL_JSON" ]]; then
            CONTAINER_ABORT "Steam API GetPublishedFileDetails failed."
        fi
    else
        WORKSHOP_FINAL_JSON="[]"
    fi

    WORKSHOP_FINAL_COUNT=$(echo "$WORKSHOP_FINAL_JSON" | jq 'length')
    echo "      📖 ${WORKSHOP_ITEMS_COUNT} item(s) + ${WORKSHOP_COLLECTIONS_COUNT} collection(s) -> ${WORKSHOP_COMBINED_COUNT} checked -> ${WORKSHOP_FINAL_COUNT} valid."

    echo "  🔧 Checking existing workshop content..."
    if ! jq -e 'type == "array"' "${PATH_CONFIG_WS}" >> "$PATH_LOG" 2>&1; then
        echo "[]" > "${PATH_CONFIG_WS}"
    fi
    WORKSHOP_CURRENT_JSON=$(<"${PATH_CONFIG_WS}")
    WORKSHOP_CURRENT_IDS=$(echo "$WORKSHOP_CURRENT_JSON" | jq --raw-output '.[].publishedfileid')
    WORKSHOP_CURRENT_MISMATCH=()

    for DIR in "${DIR_WORKSHOP_CONTENT}"/*/; do
        ID=${DIR%/}
        ID=${ID##*/}
        if ! echo "$WORKSHOP_CURRENT_IDS" | grep -Fxq -- "$ID"; then
            echo "      🗑️ ${ID}: Exists on disk but not in record."
            rm -rfv "${DIR}"
            continue
        fi
        RECORDED=$(echo "$WORKSHOP_CURRENT_JSON" | jq --arg ID "$ID" --raw-output '.[] | select(.publishedfileid == $ID) | .file_size // 0')
        SIZE=$(du -bs "${DIR}" | cut -f1)
        if [[ "$SIZE" -ne "$RECORDED" ]]; then
            echo "      ⚠️ ${ID}: Size mismatch (disk ${SIZE}, record ${RECORDED})."
            rm -rfv "${DIR}"
            WORKSHOP_CURRENT_MISMATCH+=("${ID}")
        fi
    done

    for ID in $WORKSHOP_CURRENT_IDS; do
        if [[ ! -d "${DIR_WORKSHOP_CONTENT}/${ID}" ]]; then
            echo "      ⚠️ ${ID}: Exists in record but not on disk (could be deleted by the size check)."
            WORKSHOP_CURRENT_MISMATCH+=("${ID}")
        fi
    done

    if [[ ${#WORKSHOP_CURRENT_MISMATCH[@]} -gt 0 ]]; then
        WORKSHOP_CURRENT_MISMATCH_JSON=$(WORKSHOP_LIST_TO_ARRAY "$(printf '%s,' "${WORKSHOP_CURRENT_MISMATCH[@]}")")
        WORKSHOP_CURRENT_JSON=$(jq --null-input --argjson C "$WORKSHOP_CURRENT_JSON" --argjson M "$WORKSHOP_CURRENT_MISMATCH_JSON" '$C | map(if (.publishedfileid as $ID | ($M | index($ID))) then .file_size = "0" else . end)')
    fi

    WORKSHOP_DELTA_JSON=$(jq --null-input --argjson F "$WORKSHOP_FINAL_JSON" --argjson C "$WORKSHOP_CURRENT_JSON" '
        [$F[].publishedfileid] as $FIDS |
        [$C[].publishedfileid] as $CIDS |
        {
            NEW:    [$F[] | select(.publishedfileid as $ID | ($CIDS | index($ID) | not))],
            DELETE: [$C[] | select(.publishedfileid as $ID | ($FIDS | index($ID) | not))],
            MODIFY: [$F[] | . as $f
                        | $C[] | select(.publishedfileid == $f.publishedfileid)
                        | select(.time_updated != $f.time_updated or .file_size != $f.file_size)
                        | $f]
        }')

    WORKSHOP_DELTA_NEW_COUNT=$(echo "$WORKSHOP_DELTA_JSON" | jq '.NEW | length')
    WORKSHOP_DELTA_DELETE_COUNT=$(echo "$WORKSHOP_DELTA_JSON" | jq '.DELETE | length')
    WORKSHOP_DELTA_MODIFY_COUNT=$(echo "$WORKSHOP_DELTA_JSON" | jq '.MODIFY | length')

    echo "      📖 Changes: ${WORKSHOP_DELTA_NEW_COUNT} new, ${WORKSHOP_DELTA_MODIFY_COUNT} updated, ${WORKSHOP_DELTA_DELETE_COUNT} removed."

    if [[ $WORKSHOP_DELTA_DELETE_COUNT -gt 0 ]]; then
        echo "  🔧 Removing ${WORKSHOP_DELTA_DELETE_COUNT} unlisted mod(s)..."
        for ID in $(echo "$WORKSHOP_DELTA_JSON" | jq --raw-output '.DELETE[].publishedfileid'); do
            echo "      🗑️ ${ID}"
            rm -rfv "${DIR_WORKSHOP_CONTENT}/${ID}"
        done
    fi

    if [[ $WORKSHOP_DELTA_NEW_COUNT -gt 0 || $WORKSHOP_DELTA_MODIFY_COUNT -gt 0 ]]; then
        STEAMCMD_PREPARE
        WORKSHOP_ALL=$(echo "$WORKSHOP_DELTA_JSON" | jq --raw-output '.NEW+.MODIFY | [.[].publishedfileid] | join(",")')
        WORKSHOP_ALL_COUNT=$(echo $WORKSHOP_ALL, | tr -cd "," | wc -c)
        echo "  🔧 $WORKSHOP_ALL_COUNT item(s) to download."
        echo "    📖 $WORKSHOP_ALL"
        echo "  🔧 Currently installed workshop mods: "$(find "${DIR_WORKSHOP_CONTENT}" -mindepth 1 -maxdepth 1 -type d | wc -l)
        LOOP_COUNT=0
        LOOP_TMP_PREVIOUS_START=1
        LOOP_TMP_WORKSHOP_ID=""
        LOOP_TMP_WORKSHOP_ID_RETRY=""
        LOOP_TMP_WORKSHOP_SCRIPT=""
        LOOP_TMP_WORKSHOP_SCRIPT_RETRY=""
        if [[ $WORKSHOP_CHUNK == 0 ]]; then
            # A hacky way to turn it off, because we can't devide by zero.
            WORKSHOP_CHUNK=99999
        fi
        for LOOP_TMP_ITEM in ${WORKSHOP_ALL//,/ }; do
            ((LOOP_COUNT++))
            LOOP_TMP_WORKSHOP_ID+=$LOOP_TMP_ITEM,
            LOOP_TMP_WORKSHOP_SCRIPT+="+workshop_download_item 211820 $LOOP_TMP_ITEM validate "
            if [[ $(($LOOP_COUNT%$WORKSHOP_CHUNK)) == 0 || $LOOP_COUNT == $WORKSHOP_ALL_COUNT ]]; then
                LOOP_TMP_WORKSHOP_ID=${LOOP_TMP_WORKSHOP_ID%*,}
                echo "  🔧 Downloading mod $LOOP_TMP_PREVIOUS_START to $LOOP_COUNT"
                echo "    📖 $LOOP_TMP_WORKSHOP_ID"
                # This will loop 1+WORKSHOP_MAX_RETRY times.
                for ((LOOP_TEMP_WORKSHOP_RETRY = 0 ; LOOP_TEMP_WORKSHOP_RETRY <= WORKSHOP_MAX_RETRY ; LOOP_TEMP_WORKSHOP_RETRY++ )); do
                    rm -f "${HOME}/Steam/logs/workshop_log.txt"
                    STEAMCMD_RUN $WORKSHOP_SCRIPT_BASE +login anonymous $LOOP_TMP_WORKSHOP_SCRIPT +quit
                    # Check if this group is downloaded successfully, mark down the unsuccessful ones.
                    LOOP_TEMP_WORKSHOP_SUCCESS=1
                    for LOOP_TMP_WORKSHOP_ID_ITEM in ${LOOP_TMP_WORKSHOP_ID//,/ }; do
                        if grep -swq "Download item $LOOP_TMP_WORKSHOP_ID_ITEM result \: OK" "${HOME}/Steam/logs/workshop_log.txt"; then
                            LOOP_TEMP_WORKSHOP_SUCCESS=$(($LOOP_TEMP_WORKSHOP_SUCCESS & 1))
                            echo "    ✔️ $LOOP_TMP_WORKSHOP_ID_ITEM"
                        else
                            LOOP_TEMP_WORKSHOP_SUCCESS=$(($LOOP_TEMP_WORKSHOP_SUCCESS & 0))
                            echo "    ❌ $LOOP_TMP_WORKSHOP_ID_ITEM"
                            LOOP_TMP_WORKSHOP_ID_RETRY+=$LOOP_TMP_WORKSHOP_ID_ITEM","
                            LOOP_TMP_WORKSHOP_SCRIPT_RETRY+="+workshop_download_item 211820 $LOOP_TMP_WORKSHOP_ID_ITEM validate "
                        fi
                    done
                    # All success       -> Break the loop
                    # Retries available -> Replace the group list with unsuccessful mods, wait 30s and retry
                    # Retries exhausted -> Exit container
                    if [[ $LOOP_TEMP_WORKSHOP_SUCCESS == 0 ]]; then
                        if [[ $LOOP_TEMP_WORKSHOP_RETRY == $WORKSHOP_MAX_RETRY ]]; then
                            CONTAINER_ABORT "Failed to download workshop mods after ${WORKSHOP_MAX_RETRY} retries."
                        else
                            echo "  ❌ Download failed, retry $(($LOOP_TEMP_WORKSHOP_RETRY+1))/$WORKSHOP_MAX_RETRY in 30 seconds."
                            LOOP_TMP_WORKSHOP_ID=${LOOP_TMP_WORKSHOP_ID_RETRY%*,}
                            LOOP_TMP_WORKSHOP_SCRIPT=$LOOP_TMP_WORKSHOP_SCRIPT_RETRY
                            LOOP_TMP_WORKSHOP_ID_RETRY=""
                            LOOP_TMP_WORKSHOP_SCRIPT_RETRY=""
                            sleep 30
                        fi
                    else
                        break
                    fi
                done
                LOOP_TMP_WORKSHOP_ID=""
                LOOP_TMP_WORKSHOP_SCRIPT=""
                LOOP_TMP_PREVIOUS_START=$(($LOOP_COUNT+1))
            fi
        done
    else
        echo "  🔧 Nothing to install."
    fi

    echo "$WORKSHOP_FINAL_JSON" > "${PATH_CONFIG_WS}"
else
    echo "⚙️ Workshop content update disabled."
fi

if [[ ${LAUNCH_GAME,,} == true ]]; then
    if [[ ! -f "${DIR_DATA_ROOT}/asset/packed.pak" ]]; then
        CONTAINER_HALT "packed.pak is missing from ${DIR_DATA_ROOT}/asset, and UPDATE_RETAIL_ASSET is not enabled. Please install packed.pak and restart the container."
    else
        echo "  🔧 Removing old symlinks..."
        find "${DIR_DATA_ROOT}/mods" -path "${DIR_DATA_ROOT}/mods/workshop-*" -xtype l -delete
        if [[ -d "${DIR_WORKSHOP_CONTENT}" ]]; then
            echo "  🔧 Recreating workshop symlinks..."
            # Extract parts from .pak path
            # /data/steam/steamapps/workshop/content/211820/123456789/foobar.pak
            # (\1                                                              )
            #                                               (\2     ) (\3      )
            # Use the parts to create the link's path
            # /data/mods/workshop-123456789-foobar.pak
            #                     (\2     ) (\3      )
            # And then just create symlink with ln -r and both full paths, let ln to handle relative paths and have less regex madness lol
            find "${DIR_WORKSHOP_CONTENT}" -mindepth 2 -maxdepth 2 -type f -name "*.pak" -print0 | sed -znr "s#^(.*/211820/([0-9]+)/(.*))\$#\1\x00${DIR_DATA_ROOT}/mods/workshop-\2-\3#p" | xargs -0 -r -n2 ln -vfsr
        fi
        echo "🎮 Launching Starbound..."
    fi
    set -m
    "${DIR_SERVER_ROOT}/osb/linux/starbound_server" -bootconfig "${PATH_CONFIG_SBINIT}" >&3 2>&4 &
    GAME_PID=$!
    GAME_STATUS=0
    trap "kill -SIGINT ${GAME_PID}" SIGINT
    while kill -0 "${GAME_PID}" 2>/dev/null; do
        wait "${GAME_PID}"
        GAME_STATUS=$?
    done
    if [[ $GAME_STATUS -ne 0 ]]; then
        CONTAINER_ABORT "Starbound exited with status ${GAME_STATUS}."
    fi
    rm -f "${CONTAINER_ABORT_RECORD}"
else
    rm -f "${CONTAINER_ABORT_RECORD}"
    # Uncomment to keep the container alive for debugging
    #CONTAINER_HALT "LAUNCH_GAME is not enabled."
fi
} > >(tee -a "$PATH_LOG") 2>&1