#!/system/bin/sh

# Xiaomi Battery Protection Pseudo-Backport
# Xiaomi Night Charging

# Logging
MODDIR=${0%/*}
LOGDIR="$MODDIR/logs"
LOGFILE="$LOGDIR/night_charging.log"

mkdir -p "$LOGDIR"

log()
{
    echo "$(date '+%Y-%m-%d %H:%M:%S') $1" >> "$LOGFILE"

    # Keep log size under control (1MB max)
    if [ -f "$LOGFILE" ] && [ "$(wc -c < "$LOGFILE")" -gt 1048576 ]; then
        tail -n 200 "$LOGFILE" > "$LOGFILE.tmp"
        mv "$LOGFILE.tmp" "$LOGFILE"
    fi
}

log "Xiaomi Night Charging service starting"

# Defines system nodes for easy reference.
NIGHT_CHARGING="/sys/class/qcom-battery/night_charging"
BAT_STATUS=""

# Auto detect battery status node
log "detecting battery status node"
for NODE in \
    "/sys/class/power_supply/battery/status" \
    "/sys/class/power_supply/bms/status" \
    "/sys/class/power_supply/main/status"; do
    log "checking battery status node: $NODE"
    if [ -e "$NODE" ]; then
        BAT_STATUS="$NODE"
        log "battery status node found: $BAT_STATUS"
        break
    else
        log "battery status node not found: $NODE"
    fi
done


# Looks for the "night_charging" ($NIGHT_CHARGING) file. The script runs continuously until the file is found.  
# If the file ($NIGHT_CHARGING) is not found, the script pauses for 5 seconds before searching again.  
# After it is found ($NIGHT_CHARGING), the script pauses for 10 seconds before continuing to the next step.  
# Wait for night_charging node like original implementation.
while [ ! -e "$NIGHT_CHARGING" ]; do
    log "waiting for night_charging node"
    sleep 5
done

# Check node permission only for logging, do not stop execution.
if [ -w "$NIGHT_CHARGING" ]; then
    log "night_charging node writable"
else
    log "night_charging node not writable"
fi

# Verify battery status node exists before entering the loop.
if [ ! -e "$BAT_STATUS" ]; then
    log "battery status node not found"
else
    log "battery status node found: $BAT_STATUS"
fi

log "device check passed, battery node: $BAT_STATUS"

# Allow battery driver initialization to finish.
sleep 10

# Write helper with result checking
write_night_charging()
{
    VALUE="$1"
    echo "$VALUE" > "$NIGHT_CHARGING"
    if [ $? -eq 0 ]; then
        log "night_charging set to $VALUE"
    else
        log "night_charging write failed: $VALUE"
    fi
}

# Flags. Basically like a seal. Later in the script, this will be triggered.

LAST_STATUS="" # remembers the last known battery state (Charging or Discharging)
HAS_CHARGED=0 # stays 0 until the phone is plugged in at least once
TOGGLE_TIMER=0 # counts seconds to know when to re-toggle every 60s

# If ($STATUS or $BAT_STAUTUS) is "Charging" (for example if device is plugged in), it toggles (0) off and (1) on) every 60 seconds. Otherwise (let's say if device is unplugged), (0) off is written once, and done.
# The reason it toggles between (0) off and (1) on, is to keep the PMIC in check, to keep "night_charging" active, which limits battery to 80%.

while true; do
    STATUS=$(cat "$BAT_STATUS" 2>/dev/null)

    # Detect first plug-in since boot
    if [ "$STATUS" = "Charging" ]; then
        HAS_CHARGED=1
    fi

    # Only react once the phone has been plugged in at least once
    if [ "$HAS_CHARGED" -eq 1 ]; then
        # Detect state changes
        if [ "$STATUS" != "$LAST_STATUS" ]; then
            if [ "$STATUS" = "Charging" ]; then
                write_night_charging 0
                log "night_charging disable requested"
                sleep 1
                write_night_charging 1
                log "night_charging enable requested"
                TOGGLE_TIMER=0
            else
                write_night_charging 0
                log "night_charging disabled (not charging)"
            fi
            log "battery status changed: $LAST_STATUS -> $STATUS"
            LAST_STATUS="$STATUS"
        fi

        # While still charging, check night_charging state every 60 seconds.
        # Recover only if the state is not active.
        if [ "$STATUS" = "Charging" ]; then
            TOGGLE_TIMER=$((TOGGLE_TIMER + 1))
            if [ "$TOGGLE_TIMER" -ge 60 ]; then
                NIGHT_STATE=$(cat "$NIGHT_CHARGING" 2>/dev/null)

                if [ "$NIGHT_STATE" != "1" ]; then
                    log "night_charging state abnormal: $NIGHT_STATE"
                    log "night_charging recovery triggered"
                    write_night_charging 0
                    sleep 1
                    write_night_charging 1
                fi

                TOGGLE_TIMER=0
            fi
        else
            TOGGLE_TIMER=0
        fi
    fi

    sleep 1
done &