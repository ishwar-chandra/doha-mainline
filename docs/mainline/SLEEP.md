# Sleep on Android mainline: suspend, alarms, power key, Doze

Ticket #256 (part of #87, milestone M11 of #159). Battery drain and the
SoC-wide sleep state are #232; the alarm crash and its fixes are in
`AUDIO.md` ("After an ADSP restart") and `SENSORS.md` ("ADSP crash at
every suspend"). This page says where natural sleep stands and what is
left to test. State of 2026-12-18, desk review of the logs below; nothing
new was run on the phone for it.

## Where it stands

| Part | State | Evidence |
|---|---|---|
| Android suspends by itself, screen off, cable out | **works** | p1221d owner run (`~/doha/mainline/logs/p1221d/owner-logcat3.txt`): suspend at 13:34:44, one wake at 13:35:31 (Doze's own alarm, see below), asleep again 13:35:33 to 13:46:31, when the power key woke it. 11 minutes in one piece, so no HAL or daemon kept it awake in that window |
| Sleep state | s2idle only | `mem_sleep=[s2idle]`: the firmware offers no PSCI SYSTEM_SUSPEND. CPUs and both clusters reach their deepest states (#232, `SM6125-STATUS.md`), but crystal-off / minimum voltage for the whole SoC is not reached: plan in #232 (`deepsleep-232.md`), measure first |
| Cable in a USB host | stays awake, on purpose | `dwc3-link` wakeup source (#195, patch 0065). A charger without data lines should not hold it (not tested) |
| Clock alarm wakes it | **works** | p1221d, 13:33:00, after the fastrpc fix and `suspend.post_resume_min_stay_awake_time_millis=2000` (`device.mk`). The alarmtimer path (Android alarm, PM6125 RTC) is also proven by the Doze alarm at 13:35:31 |
| Power key wakes it | works, 3 times so far | u195f-run2 (#195), p1221a and p1221d (#256). The 10 rounds in a row are not done |
| Doze | starts by itself | Overlay `config_autoPowerModeUseMotionSensor=false` (no significant-motion sensor, p1216b). p1221d with real suspend: INACTIVE 13:27:44, light idle 13:32:45, IDLE_PENDING 13:34:15, deep IDLE 13:35:31. Those are not the normal timeouts (30 + 30 min); the constants of that boot were not recorded, so Doze with the normal timeouts is still open |
| Wake reason | not visible | Android's suspend service logs `failed to read suspend time` and `failed to read wakeup reasons` after every resume: `/sys/kernel/wakeup_reasons` exists only in the Android common kernel. Harmless (statistics and the short-suspend backoff only), but neither batterystats nor we can see what woke the phone. `CONFIG_PM_DEBUG` was off too, so `/sys/power/pm_wakeup_irq` was missing. Fix below |
| Bring-up timer | unaffected | Its RTC alarm (`aie_timer`) and alarmtimer's are separate timers in the RTC core (`alarms-256.md`). Tests must not write `wakealarm` (disarms it) or open `/dev/rtc0` (the timer holds it) |
| Fingerprint wake | not possible yet | needs the fingerprint HAL (#130) |

Two log lines that look like faults but aren't:
- `ath10k_snoc: wow wakeup host reason WOW_REASON_UNSPECIFIED` comes at
  every resume, also when the power key woke the phone: it's printed on
  resume, it doesn't mean Wi-Fi woke it.
- `ISupplicantStaIface.setSuspendModeEnabled failed` at every screen on
  and off: upstream nl80211 has no driver command for it. It doesn't stop
  suspend; whether Wi-Fi then uses more power while asleep is a #232
  question.

## Changes on branch `sleep-256` (not built yet)

- `mainline/config-android.fragment`: `CONFIG_PM_DEBUG=y`. Gives
  `/sys/power/pm_wakeup_irq` (the IRQ that ended the last suspend) and
  `/sys/power/pm_debug_messages` (logs `PM: Triggering wakeup from IRQ
  n`). Both are off or passive until read or written; `pm_print_times`
  follows `initcall_debug`, which is off. Not porting the Android
  `wakeup_reasons` code: the IRQ number is enough for us.
- `mainline/android/sleep-check.sh`: the unattended step 1 below.

## Plan

Each step names its phone test. All keep the bring-up timer working: none
writes the RTC alarm or opens `/dev/rtc0`.

1. **Unattended long sleep, cable out, adb over Wi-Fi**
   (`sleep-check.sh --wifi <run> 105`). The cable-in run (p1221z, no
   `--wifi`) never suspended: `dwc3-link` was held 6401 of 6420 s because
   the USB host stays attached, and `udc` stayed `configured` although adb
   and the gadget were off. So the real run goes over Wi-Fi: with the cable
   still in the script checks Wi-Fi is connected, takes the IP, runs `adb
   tcpip 5555`, arms `persist.vendor.doha.adbwifi` (WoWLAN, #220), connects
   and checks root over TCP, prints the battery level and asks the owner to
   unplug. After the unplug it prints the level again, starts the phone
   script and disconnects. In this mode the phone script leaves adbd and
   the gadget alone, and the host makes **no contact** until the end time
   (each poll wakes the phone; an open adb TCP session also holds a wake
   lock), then reconnects, retrying for about 20 minutes. Owner-attended
   command: `mainline/android/sleep-check.sh --wifi p1222x-sleep 105`,
   phone on Wi-Fi with a SIM or none (data off unless it is a SIM with a data plan).
   Without `--wifi` it is the cable-in mode (adb and gadget off), which
   only exercises the script and Doze. Only one instance runs (host
   `flock`, phone `mkdir` lock): p1221z's doubled `log.txt` lines were two
   instances, adbd received the start command twice 6 s apart.
   Image: the next build with `CONFIG_PM_DEBUG` and a bring-up timer
   (`androidboot.doha.timeout`) of at least minutes + 20: 7800 s
   for 105 minutes (125 minutes is 7500 s, rounded up; the drain images
   use 4 h). The phone records its
   counters (`suspend_stats`, `/sys/class/wakeup`, `/proc/interrupts`,
   `qcom_stats`, `dumpsys deviceidle`, `suspend_control_internal`,
   `alarm`) and the Doze constants, sets a DeskClock alarm 105 minutes
   ahead at the lowest alarm volume, fakes unplug for Doze (`dumpsys
   battery unplug`), turns the screen off (cable-in mode only: then turns adb and the USB
   gadget off, which does not release `dwc3-link`). Each time it is awake it logs the
   suspend count and `pm_wakeup_irq`. At the alarm it takes a wake lock,
   saves logcat and dmesg, dismisses the alarm and turns adb back on; the
   host pulls the logs and releases the wake lock. 105 minutes: on p1221z
   (screen off, defaults, `device_idle_constants` unset) Doze reached
   light idle after 0.5 min and deep IDLE after 2.5 min, not after 60
   (cause not looked into), with a maintenance exit at 60 min; 105 keeps
   that window plus about 40 minutes of deep IDLE, and Doze postpones each
   step while an alarm clock is less than 30 minutes away. It also tests the alarm from deep Doze
   (`audio.txt`, logcat).
   - Pass: asleep at least 90 % of the window (boottime minus monotonic),
     Doze at deep IDLE within a few minutes after screen off (p1221z
     measured 2.5) and a maintenance exit at about 60 minutes, the alarm woke the phone on time, every wake has an IRQ.
   - Stop and file a ticket: asleep under 50 % (top wakeup source and
     IRQ named), or a wake source more often than about once a minute.
   - If adb does not come back within 125 minutes: the alarm or the adb
     restart failed. Wait for the timer, then read the `sleep256:` lines
     in pstore from LineageOS. First use of the method: the script leaves
     adbd's cgroup before turning adb off (init kills the whole cgroup);
     if that is refused, the script dies with adb off and the timer brings
     the phone back. That outcome is a script bug, not a sleep result.
   - **Run A (#256, 2026-12-19): the same `--wifi` run with WoWLAN off**
     (`WOW=0 mainline/android/sleep-check.sh --wifi p1222c-sleep 105`),
     to see whether the WLAN firmware assert in suspend seen on p1222a
     (728.99 s, `wlan_process ... cmnos_thread.c:3968`, then the modem SSR
     and a reboot at 733 s) needs the WoWLAN patterns of `doha-adbwifi`.
     Image `p1222a-t7800-enforcing-adbkey` (timer 7800 s), Wi-Fi from the
     host's test AP (`wifi-ap/run-ap.sh start wpa2.conf`, `doha206test`)
     so no owner credentials are needed. Read pstore afterwards for a
     modem/WLAN crash before any reset (#328: the first modem restart after
     a cold boot resets the phone).
     **Result (2026-12-19, run p1222c-sleep): pass.** Cable out 09:36,
     window 6374 s, asleep 6280 s (99 %), 25 suspends, battery 92 % at both
     ends, Wi-Fi adb reachable at every alarm (wake IRQ 104). dmesg has no
     `firmware crashed` and only the boot-time `modem is now up`, so no WLAN
     assert and no modem SSR. Logs `~/doha/mainline/logs/p1222c-sleep/`.
     Correction: `WOW=0` does not turn WoWLAN off. AOSP's
     `wpa_supplicant_template.conf` sets `wowlan_triggers=magic_pkt`, so
     run A stayed associated in WoW through every suspend; `doha-adbwifi`
     only swaps that for `disconnect` plus 3 patterns. Run A also used the
     host test AP, while p1222a ran on a home network (two BSSIDs,
     roams, action-frame wakes, reason 38). So run A does not tell the
     triggers from the AP. The assert is `wlan_ps_sta_health_monitor_timeout`
     (station power-save watchdog). Desk research and ranked hypotheses:
     `~/doha/mainline/m5-orchestration/research/256-wowlan-assert.md`,
     #256 comment 11677. Next: run B (`WOW=1`, test AP); if it passes,
     run C (`WOW=0`, home network).
   - **Run C (#256): phone-only, home network, WoWLAN patches 0176/0177.**
     Image `~/doha/mainline/android/p1219w-t86400-enforcing-adbkey`:
     p1219w-t7800 (kernel branch `wow-256`) with only
     `androidboot.doha.timeout=86400` (24 h) in the cmdline, so nobody has
     to be at the host when the run ends; the logs wait on the phone.
     `PHONE_ONLY=1` makes `sleep-check.sh` set the phone up over USB
     (Bluetooth off and checked, `ble_scan_always_enabled` 0 because the
     BT stack's watchdog killed run B, `doha-adbwifi` armed, adb on 5555),
     start the phone script and exit. The phone script waits for the
     unplug itself (polls `dumpsys battery`, gives up after 30 min), runs
     105 minutes by default, then writes stats, suspend counts, wakeup
     sources, dmesg and `logcat -d` to `/data/local/tmp/sleep256/`, writes
     `DONE` there and **releases** its wake lock so the phone sleeps until
     somebody reads it. Host commands, in order (phone on the image, USB):
     ```
     mainline/android/test-boot.sh run ~/doha/mainline/android/p1219w-t86400-enforcing-adbkey p1219w-c super
     adb -s <test-unit> root; adb -s <test-unit> shell cmd wifi connect-network <SSID> wpa2 <PASS>
     WOW=1 PHONE_ONLY=1 mainline/android/sleep-check.sh p1219w-c-sleep 105
     # unplug when it says so; leave the phone alone
     ```
     Next day: plug the cable in (the USB host wakes the phone; adb is on),
     then `mainline/android/sleep-check.sh collect p1219w-c-sleep` (pulls to
     `~/doha/mainline/logs/p1219w-c-sleep/sleep256/`, prints `DONE`).
     **Pull the logs over USB BEFORE `/vendor/bin/doha_return.sh`**: it wipes
     `/data`, and so does the timer when it fires. The timer is 24 h, not
     minutes + 20: the run is 105 minutes plus the unplug wait, and if it
     hangs hard (kernel or modem reset into nothing, no wake) there is **no
     auto-recovery for 24 h**; the owner can still hold the power key. A
     reset that reboots into the image loses `/data`'s log only if
     userdata is wiped, which the image does only at its return. After a
     crash read pstore (`/sys/fs/pstore/console-ramoops-0`) from
     LineageOS or the image. Check the mobile-data steps in `CLAUDE.md`
     for the SIM in.
2. **Owner, cable out, 2 hours**, the same run as #232's `drain-base`
   measurement (`drain.sh`), with the step 1 snapshots added at start and
   end, Wi-Fi on, a SIM in (data off unless it is a SIM with a data plan, per
   `CLAUDE.md`). Pass: asleep at least 95 %, each wake named. This is the
   real-world figure; step 1 runs with VBUS present.
3. **Owner, power key 10 rounds**, cable out, no adb during the rounds
   (adb over Wi-Fi would wake the phone). Per round: screen off, wait 60
   s, press the key once, check the screen comes on. Afterwards over USB:
   `suspend_stats/success` rose by at least 10 and each `PM: suspend exit`
   is followed by `pm_wakeup_irq` = the `pm8941_pwrkey` IRQ (from
   `/proc/interrupts`). Pass: 10/10.
4. **Owner, alarm with normal Doze** only if step 1 or 2 fails to show
   it: alarm 100 minutes ahead, cable out, owner listens.
5. Later: fingerprint wake with #130; a plain charger (no data lines)
   should let the phone sleep, check once with the owner.

**Ticket status after these:** alarm and a single power-key wake already
pass. #256 is done when step 1 (or 2) passes and step 3 is 10/10;
anything else goes into a fix ticket with this page updated.
