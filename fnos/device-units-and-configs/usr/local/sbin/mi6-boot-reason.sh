#!/bin/sh
OUT=/var/log/boot-reason.log
{
  echo "===================================================="
  echo "BOOT_TIME=$(date '+%F %T') BOOT_ID=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
  echo "UPTIME=$(uptime 2>/dev/null)"
  echo "--- cmdline ---"; cat /proc/cmdline 2>/dev/null
  echo "--- dmesg reset/pon/pmic/watchdog ---"
  dmesg 2>/dev/null | grep -iE "pon|power.on|reset reason|restart reason|warm reset|hard reset|kpdpwr|pmic|uvlo|ovlo|brown|watchdog|wdt|ramdump|dload|download mode|abnormal|q6v5.*(fatal|crash)" | head -120
  echo "--- PON sysfs ---"
  for d in /sys/devices/platform/soc/800f000.spmi/spmi-0/0-00/*pon*; do
    [ -e "$d" ] || continue
    echo "DIR $d"
    ls -la "$d" 2>/dev/null
    find "$d" -maxdepth 2 -type f 2>/dev/null | while read -r f; do
      echo "$f = $(cat "$f" 2>&1 | head -c 300)"
    done
  done
  echo "--- reboot-reason devices ---"
  find /sys/devices/platform -maxdepth 5 \( -iname "*reset*reason*" -o -iname "*reboot*reason*" -o -iname "*dload*" \) 2>/dev/null | head -20
  echo "--- pwrkey/resin interrupts ---"
  grep -E 'pm8941_(pwrkey|resin)' /proc/interrupts 2>/dev/null || true
  echo "--- PMIC PON registers (base 0x800, read-only) ---"
  PONREG=/sys/kernel/debug/regmap/0-00/registers
  if [ -r "$PONREG" ]; then
    PON_DUMP=$(timeout 10 cat "$PONREG" 2>/dev/null | awk '/^08(0[0-9a-fA-F]|1[0-9a-fA-F]):/ {print}')
    echo "$PON_DUMP"
    pon_get() { echo "$PON_DUMP" | awk -v a="$1" '$1 == a ":" {print $2; exit}'; }
    pon_bits() {
      v=$((0x${1:-00})); i=0
      while [ "$v" -gt 0 ]; do
        if [ $((v & 1)) -eq 1 ]; then
          case "$i" in
            0) n=HARD_RESET;;
            1) n=SMPL_SUDDEN_MOMENTARY_POWER_LOSS;;
            2) n=RTC_ALARM;;
            3) n=DC_CHARGER_INSERTION;;
            4) n=USB_CHARGER_INSERTION;;
            5) n=PON1_SECONDARY_PMIC;;
            6) n=CBL_EXTERNAL_SUPPLY;;
            7) n=KPDPWR_POWER_KEY;;
            *) n=PON_BIT_$i;;
          esac
          printf '%s ' "$n"
        fi
        v=$((v >> 1)); i=$((i + 1))
      done
      echo
    }
    poff_bits() {
      v=${1:-0}; i=0
      while [ "$v" -gt 0 ]; do
        if [ $((v & 1)) -eq 1 ]; then
          case "$i" in
            0) n=SOFT_SOFTWARE;;
            1) n=PS_HOLD_MSM_CONTROLLED_SHUTDOWN;;
            2) n=PMIC_WATCHDOG;;
            3) n=GP1_KEYPAD_RESET1;;
            4) n=GP2_KEYPAD_RESET2;;
            5) n=KPDPWR_AND_RESIN;;
            6) n=RESIN_N_RESET_LINE_OR_VOLUME_DOWN;;
            7) n=KPDPWR_N_LONG_POWER_KEY_HOLD;;
            11) n=CHARGER_ENUM_TIMER_BOOT_DONE;;
            12) n=TFT_THERMAL_FAULT_TOLERANCE;;
            13) n=UVLO_UNDER_VOLTAGE_LOCKOUT;;
            14) n=OTST3_OVER_TEMPERATURE;;
            15) n=STAGE3_RESET;;
            *) n=POFF_BIT_$i;;
          esac
          printf '%s ' "$n"
        fi
        v=$((v >> 1)); i=$((i + 1))
      done
      echo
    }
    PON1=$(pon_get 0808); PON2=$(pon_get 0809)
    WARM1=$(pon_get 080a); WARM2=$(pon_get 080b)
    POFF1=$(pon_get 080c); POFF2=$(pon_get 080d)
    RTSTS=$(pon_get 0810)
    POFFV=$(( (0x${POFF2:-00} << 8) | 0x${POFF1:-00} ))
    WARMV=$(( (0x${WARM2:-00} << 8) | 0x${WARM1:-00} ))
    echo "DECODE PON_REASON1=${PON1} PON_REASON2=${PON2} -> $(pon_bits "$PON1")"
    echo "DECODE WARM_RESET_REASON=${WARM1} ${WARM2} value=${WARMV} -> $(poff_bits "$WARMV")"
    echo "DECODE POFF_REASON=${POFF1} ${POFF2} value=${POFFV} -> $(poff_bits "$POFFV")"
    echo "DECODE RT_STS=${RTSTS} (bit0=KPDPWR_N, bit1=RESIN_N, bit2=CBLPWR_N, bit4=RESIN_BARK, bit5=KPDPWR_RESIN_BARK)"
  else
    echo "regmap not readable: $PONREG"
  fi
  echo "--- watchdog class ---"
  for w in /sys/class/watchdog/watchdog*; do
    [ -e "$w" ] || continue
    echo "$w identity=$(cat "$w/identity" 2>/dev/null) state=$(cat "$w/state" 2>/dev/null) bootstatus=$(cat "$w/bootstatus" 2>/dev/null) timeout=$(cat "$w/timeout" 2>/dev/null)"
  done
  echo "--- pstore ---"; ls -la /sys/fs/pstore 2>&1
  echo "--- sysctl panic ---"
  for k in kernel.panic kernel.panic_on_oops kernel.panic_on_warn kernel.hung_task_panic kernel.softlockup_panic kernel.panic_on_rcu_stall; do
    echo "$k=$(sysctl -n "$k" 2>&1)"
  done
  echo "--- previous journal tail ---"
  timeout 15 journalctl -b -1 --no-pager -n 120 2>&1 | tail -120
  echo "--- last 30 power samples ---"; tail -30 /var/log/power-live.log 2>/dev/null
  echo "END_BOOT_RECORD"
} >> "$OUT" 2>&1
