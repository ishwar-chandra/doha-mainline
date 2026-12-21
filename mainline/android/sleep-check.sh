#!/bin/bash
# Unattended natural-sleep check for Android on mainline (#256,
# docs/mainline/SLEEP.md, step 1). The USB cable stays in, but a USB host
# keeps the phone awake (dwc3-link, #195), so the phone turns adb and the
# USB gadget off by itself, sleeps, wakes for a DeskClock alarm at the end
# (alarm stream at its lowest volume), turns adb back on and holds the
# wake lock "sleep256" until this script has pulled the logs.
#
# Usage: mainline/android/sleep-check.sh [--wifi] <runname> [minutes]   (default 105)
#        PHONE_ONLY=1 mainline/android/sleep-check.sh <runname> [minutes]
#        mainline/android/sleep-check.sh collect <runname>
# PHONE_ONLY=1 (#256 run C): no host, no session during or after the run.
# The host sets the phone up over USB (BT off, Wi-Fi adb for the WoWLAN
# helper), starts the phone script and exits. The phone script waits for
# the owner to unplug the cable (it polls the battery service, up to 30
# min), runs, writes everything to /data/local/tmp/sleep256/ at the end,
# writes the marker file DONE there and RELEASES its wake lock, so the
# phone sleeps until someone plugs the cable in and runs "collect".
# Needs a bring-up timer of at least minutes + 50 (30 min unplug wait,
# 20 min margin): 86400 s (24 h) in p1219w-t86400. Implies --wifi.
# "collect <run>" pulls the log dir over USB to ~/doha/mainline/logs/<run>/
# (run it BEFORE /vendor/bin/doha_return.sh: that wipes /data).
#   (WIFI=1 in the environment is the same as --wifi)
# Needs: a test image whose bring-up timer (androidboot.doha.timeout) is
# at least minutes + 20 (7800 s for 105 minutes; the drain images have 4 h);
# adb root.
# Cable-in mode: the phone turns adb and the USB gadget off by itself.
# That does NOT let it sleep, though: the USB host keeps dwc3-link held
# (#195; p1221z, 105 min: asleep 0 s, udc stayed "configured"). Only useful
# to check the script and the Doze steps.
# --wifi mode (the real test): adb over Wi-Fi, the owner unplugs the cable
# when asked. The device script then leaves adbd and the gadget alone. The
# host doesn't talk to the phone during the run (every poll wakes it), then
# reconnects at the end time and retries; the alarm wakes the phone and the
# wake lock holds it. Needs Wi-Fi connected, and wants the image's
# doha-adbwifi service (persist.vendor.doha.adbwifi, #220: arms WoWLAN so
# the reconnect can wake a sleeping phone). WOW=0 in the environment skips
# that (run A of #256: WoWLAN off).
# 105 minutes: measured on p1221z (cable in, screen off 16:58, constants
# unset = defaults): light idle after 0.5 min, deep IDLE after 2.5 min (not
# 60: the build's Doze timeouts are short, cause not looked into), then a
# maintenance exit exactly 60 min later (18:00:40), after which Doze went
# back to idle for the rest of the run. 105 stays because it holds that
# 60 min maintenance window plus about 40 min of deep IDLE after it, and
# Doze postpones each step while an alarm clock is less than 30 minutes
# away (the alarm is the last 30 minutes of the run).
# Doesn't touch the RTC alarm or /dev/rtc0 (the bring-up timer's). If the
# alarm fails to wake the phone, the timer still returns it to LineageOS;
# the device script's progress lines ("sleep256:") are then in pstore.
set -u
S=${DOHA_SERIAL:-<test-unit>}
if [ "${1:-}" = collect ]; then
	[ $# -eq 2 ] || { echo "usage: $0 collect <runname>"; exit 2; }
	out=$HOME/doha/mainline/logs/$2
	mkdir -p "$out"
	adb -s "$S" wait-for-device
	adb -s "$S" pull /data/local/tmp/sleep256 "$out" > /dev/null || { echo "pull failed"; exit 1; }
	cat "$out/sleep256/DONE" 2> /dev/null || echo "NO DONE marker: the run did not finish (read log.txt)"
	tail -3 "$out/sleep256/log.txt"
	echo "pulled to $out/sleep256; the phone still holds nothing. Now: adb -s $S shell /vendor/bin/doha_return.sh"
	exit 0
fi
wifi=${WIFI:-0}
phone_only=${PHONE_ONLY:-0}
[ $phone_only = 1 ] && wifi=1
[ "${1:-}" = --wifi ] && { wifi=1; shift; }
[ $# -ge 1 ] || { echo "usage: $0 [--wifi] <runname> [minutes]"; exit 2; }
run=$1; min=${2:-105}
out=$HOME/doha/mainline/logs/$run
mkdir -p "$out"
# A second host instance (p1221z: adbd got the start command twice, 6 s
# apart, so every line in log.txt was doubled and the two scripts raced)
exec 9> /tmp/sleep-check.lock
flock -n 9 || { echo "another sleep-check.sh is running"; exit 2; }
A="adb -s $S"
$A root > /dev/null; sleep 3; $A wait-for-device
dev=$(mktemp)
cat > "$dev" <<'EOF'
#!/system/bin/sh
M=$1; W=$2; P=${3:-0}; D=/data/local/tmp/sleep256
# one instance only: mkdir is atomic (the host removes a stale lock)
mkdir /data/local/tmp/sleep256.lock 2> /dev/null || { echo "sleep256: second instance, exiting" > /dev/kmsg; exit 1; }
rm -rf $D; mkdir -p $D
# adbd's stop below kills its whole cgroup, setsid or not: leave it.
echo $$ > /sys/fs/cgroup/cgroup.procs 2> /dev/null
batt() { dumpsys battery | awk '/^  level:/ { l = $2 } /^  status:/ { s = $2 } /^  AC powered:/ { a = $3 } /^  USB powered:/ { u = $3 } END { printf "level %s status %s ac %s usb %s", l, s, a, u }'; }
log() { echo "sleep256: $*" > /dev/kmsg; echo "$(date +%T) $*" >> $D/log.txt; }
up() { read u _ < /proc/uptime; echo ${u%.*}; }
mono() { awk '/^now at/ { print int($3 / 1000000000); exit }' /proc/timer_list; }
snap() {
	{ echo "boottime $(up) monotonic $(mono) date $(date +%s)"
	  for f in success fail failed_suspend last_failed_dev; do
		echo "$f $(cat /sys/power/suspend_stats/$f)"; done
	  echo "wake_lock $(cat /sys/power/wake_lock)"; } > $D/$1-stats.txt
	for w in /sys/class/wakeup/wakeup*; do
		echo "$(cat $w/name) active=$(cat $w/active_count) event=$(cat $w/event_count) wakeup=$(cat $w/wakeup_count) total_ms=$(cat $w/total_time_ms)"
	done > $D/$1-wakeup.txt
	cat /proc/interrupts > $D/$1-irq.txt
	grep -r . /sys/kernel/debug/qcom_stats > $D/$1-qcom_stats.txt 2>&1
	dumpsys deviceidle > $D/$1-deviceidle.txt
	dumpsys suspend_control_internal > $D/$1-suspend.txt 2>&1
	dumpsys alarm > $D/$1-alarm.txt
}
mount -t debugfs debugfs /sys/kernel/debug 2> /dev/null
# "PM: Triggering wakeup from IRQ n" in the log (CONFIG_PM_DEBUG, #256)
echo 1 > /sys/power/pm_debug_messages 2> /dev/null
{ echo "device_idle_constants=$(settings get global device_idle_constants)"
  device_config list device_idle; getprop | grep -i 'suspend\|small_battery'; } > $D/config.txt
if [ "$P" = 1 ]; then
	# Phone-only: the owner unplugs the cable now. The battery service
	# shows the real state until "dumpsys battery unplug" below.
	log "waiting for the cable to be unplugged (up to 30 min)"
	n=0; g=0
	while [ $g -lt 3 ]; do
		if dumpsys battery | grep -Eq '^  (AC|USB|Wireless|Dock) powered: true'; then g=0; else g=$((g + 1)); fi
		n=$((n + 1))
		if [ $n -gt 900 ]; then
			log "cable not unplugged after 30 min, aborting"
			echo "aborted: no unplug $(date)" > $D/DONE
			exit 1
		fi
		sleep 2
	done
	log "cable gone, starting in 5 s"
	sleep 5
fi
e=$(( $(date +%s) + M * 60 )); e=$(( e - e % 60 + 60 ))
set -- $(date -d @$e '+%H %M')
settings put global stay_on_while_plugged_in 0
cmd media_session volume --stream 4 --set 1 > /dev/null 2>&1
am start -a android.intent.action.SET_ALARM \
	--ei android.intent.extra.alarm.HOUR $((10#$1)) \
	--ei android.intent.extra.alarm.MINUTES $((10#$2)) \
	--ez android.intent.extra.alarm.SKIP_UI true \
	--es android.intent.extra.alarm.MESSAGE sleep256 > /dev/null
B0=$(batt)
dumpsys battery unplug
snap start
input keyevent KEYCODE_SLEEP
sleep 5
if [ "$W" = 1 ]; then
	log "start (wifi): alarm $1:$2, screen $(dumpsys power | grep -o -m1 'mWakefulness=[A-Za-z]*'), adb stays on, battery $B0"
else
	log "start: alarm $1:$2, screen $(dumpsys power | grep -o -m1 'mWakefulness=[A-Za-z]*'), adb and USB gadget off, battery $B0"
	settings put global adb_enabled 0
	svc usb setFunctions > /dev/null 2>&1
fi
sleep 10
log "usb state $(getprop sys.usb.state), udc $(cat /sys/class/udc/*/state 2> /dev/null)"
last=$(cat /sys/power/suspend_stats/success)
while [ $(date +%s) -lt $e ]; do
	sleep 5
	s=$(cat /sys/power/suspend_stats/success)
	[ "$s" = "$last" ] && continue
	log "awake: suspends $s boottime $(up) monotonic $(mono) irq $(cat /sys/power/pm_wakeup_irq 2> /dev/null)"
	last=$s
done
echo sleep256 > /sys/power/wake_lock
log "alarm time reached, boottime $(up) monotonic $(mono)"
sleep 10
dumpsys audio > $D/audio.txt
am start -a android.intent.action.DISMISS_ALARM \
	--es android.intent.extra.alarm.SEARCH_MODE android.all > /dev/null
snap end
log "battery at end: $(batt)"
logcat -d -b all > $D/logcat.txt
dmesg > $D/dmesg.txt
dumpsys battery reset
[ "$W" = 1 ] || settings put global adb_enabled 1
if [ "$P" = 1 ]; then
	# Nobody comes to release the lock: marker first, then release, so the
	# phone sleeps until the logs are collected.
	sync
	echo "done $(date), $(cat /sys/power/suspend_stats/success) suspends, log.txt complete" > $D/DONE
	log "done, wake lock sleep256 released, DONE written; collect over USB"
	sync
	echo sleep256 > /sys/power/wake_unlock
else
	log "done, holding wake lock sleep256 until the host releases it"
fi
EOF
$A shell rmdir /data/local/tmp/sleep256.lock > /dev/null 2>&1   # stale lock of an earlier run
$A push "$dev" /data/local/tmp/sleep256.sh > /dev/null && rm -f "$dev"
if [ $wifi = 1 ]; then
	# Cable still in: Wi-Fi, IP, adb over TCP.
	st=$($A shell cmd wifi status | tr -d '\r')
	echo "$st" | grep -q '^Wifi is connected' || { echo "Wi-Fi is not connected: $(echo "$st" | head -2)"; exit 1; }
	ip=$($A shell ip -4 addr show wlan0 | tr -d '\r' | sed -n 's/.*inet \([0-9.]*\)\/.*/\1/p' | head -1)
	[ -n "$ip" ] || { echo "no IPv4 address on wlan0"; exit 1; }
	T=$ip:5555
	# WoWLAN so a reconnect can wake the sleeping phone (#220); harmless if
	# the image lacks the service
	# WOW=0 (#256 "run A"): leave WoWLAN unarmed, to see whether the WLAN
	# firmware crash in suspend (p1222a) needs it. The phone then can't be
	# woken by the reconnect; the alarm wakes it and the host retries.
	[ "${WOW:-1}" = 0 ] || $A shell setprop persist.vendor.doha.adbwifi 1
	$A tcpip 5555 > /dev/null; sleep 3; $A wait-for-device
	adb connect $T | tail -1
	sleep 2
	[ "$(adb -s $T shell id -u 2> /dev/null | tr -d '\r')" = 0 ] || { echo "adb over Wi-Fi ($T) doesn't answer as root"; exit 1; }
	echo "adbwifi service: $(adb -s $T shell 'getprop persist.vendor.doha.adbwifi; dmesg | grep -c doha-adbwifi' | tr '\r\n' '  ')(prop, kernel log lines; 0 lines = image lacks it)"
	echo "adb over Wi-Fi works: $T"
	echo "battery before unplug: $($A shell dumpsys battery | grep -E '^  (level|status):' | tr -d '\r\n')"
	echo
	if [ $phone_only = 1 ]; then
		# BT off: its stack watchdog killed run B (p1222d) and its wake lock kept the phone awake
		$A shell settings put global ble_scan_always_enabled 0
		$A shell cmd bluetooth_manager disable > /dev/null 2>&1
		$A shell svc bluetooth disable > /dev/null 2>&1
		n=0
		while [ "$($A shell settings get global bluetooth_on | tr -d '\r')" != 0 ]; do
			n=$((n + 1)); [ $n -gt 15 ] && { echo "Bluetooth did not turn off"; exit 1; }
			sleep 1
		done
		echo "Bluetooth off: bluetooth_on=0, $($A shell dumpsys bluetooth_manager | grep -m1 -i 'state:' | tr -d '\r')"
		tmo=$($A shell 'tr " " "\n" < /proc/cmdline | sed -n s/androidboot.doha.timeout=//p' | tr -d '\r')
		[ "${tmo:-0}" -ge $(( (min + 50) * 60 )) ] || { echo "bring-up timer $tmo s is shorter than $(( (min + 50) * 60 )) s (minutes + 50)"; exit 1; }
		echo "bring-up timer $tmo s"
	else
	echo "=== UNPLUG THE USB CABLE NOW (leave the phone alone, screen on) ==="
	n=0
	while adb devices | grep -q "^$S"; do
		n=$((n + 1)); [ $n -gt 120 ] && { echo "cable not unplugged after 10 min"; exit 1; }
		sleep 5
	done
	echo "$(date +%T) cable gone"
	sleep 5
	adb -s $T shell id -u > /dev/null 2>&1 || { adb connect $T > /dev/null; sleep 2; }
	echo "battery after unplug: $(adb -s $T shell dumpsys battery | grep -E '^  (level|status|USB powered):' | tr -d '\r\n')"
	A="adb -s $T"
	fi
fi
$A shell "setsid sh /data/local/tmp/sleep256.sh $min $wifi $phone_only < /dev/null > /dev/null 2>&1 &"
if [ $phone_only = 1 ]; then
	# Phone-only: the phone script waits for the unplug by itself.
	n=0
	until $A shell grep -q waiting /data/local/tmp/sleep256/log.txt 2> /dev/null; do
		n=$((n + 1)); [ $n -gt 10 ] && { echo "phone script did not start"; exit 1; }
		sleep 2
	done
	adb disconnect "$T" > /dev/null 2>&1
	echo "$(date +%T) phone script waiting for the unplug; run $min min after that."
	echo "=== UNPLUG THE CABLE NOW and leave the phone alone. Afterwards: $0 collect $run ==="
	exit 0
fi
t0=$(date +%s)
if [ $wifi = 1 ]; then
	# No contact until the end time: every poll would wake the phone.
	# (An open adb TCP session holds a wake lock too: disconnect.)
	sleep 5; adb disconnect $T > /dev/null
	end=$((t0 + min * 60))
	echo "$(date +%T) started, $min min; no polls until $(date -d @$end +%T), then reconnecting to $T"
	sleep $((end - $(date +%s)))
	n=0; ok=0
	while [ $n -lt 60 ]; do   # about 20 minutes
		adb connect $T > /dev/null 2>&1
		if timeout 15 adb -s $T shell true > /dev/null 2>&1; then ok=1; break; fi
		n=$((n + 1)); sleep 15
	done
	[ $ok = 1 ] || { echo "no adb over Wi-Fi after 20 min: the alarm or Wi-Fi failed (IP changed?). Wait for the bring-up timer, then read pstore (sleep256: lines)."; exit 1; }
	n=0
	until timeout 15 $A shell grep -q '^[0-9:]* done' /data/local/tmp/sleep256/log.txt 2> /dev/null; do
		n=$((n + 1)); [ $n -gt 18 ] && break; sleep 10
	done
else
	echo "$(date +%T) started, $min min; waiting for adb (up to $((min + 20)) min)"
	sleep 60
	if ! timeout $(( (min + 20) * 60 )) $A wait-for-device; then
		echo "no adb: the alarm or the adb restart failed. Wait for the bring-up timer, then read pstore (sleep256: lines) from LineageOS."
		exit 1
	fi
	sleep 20
fi
$A pull /data/local/tmp/sleep256 "$out" > /dev/null
$A shell 'echo sleep256 > /sys/power/wake_unlock'
cat "$out/sleep256/log.txt"
for t in start end; do sed -n 1p "$out/sleep256/$t-stats.txt"; done |
	awk '{ b[NR] = $2; m[NR] = $4 } END { d = b[2] - b[1]; s = d - (m[2] - m[1]);
		printf "window %d s, asleep %d s (%.0f %%)\n", d, s, d ? 100 * s / d : 0 }'
grep -h 'I device_idle' "$out/sleep256/logcat.txt" | tail -8
