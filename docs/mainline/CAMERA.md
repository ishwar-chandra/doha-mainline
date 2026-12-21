> This file is the #221 camera and video research (written before the
> Venus work). Its Venus section (7) predates #223's hardware result; see
> `VIDEO.md` for what was built and tested. The camera part is being built
> since #239: section 3.5 has what exists and corrects section 3, section
> 3.6 is how to try it on the phone, section 3.7 has the first run (the
> front camera gives good RAW frames at 30 fps), and section 3.8 the fixes
> after a review. Section 6.1 is the Android side: the camera HAL. The rear
> main camera (#347) is in the last section, "C4".

# Mainline camera and video (M12): what it would take (#221)

Research, 2026-12-13. Read-only: nothing flashed, no repo touched. Labels:
**observed** (seen on the device or in our own captures), **source** (read
in a file), **guess** (inference). Effort scale as in ANDROID-USERSPACE.md
section 9: S <= 2 days, M ~ 1 week, L several weeks, XL months.

Trees read: downstream `~/android/doha-kernel` (4.14 lts), mainline
`~/android/doha-mainline-kernel` (7.4-rc5, 2026-12-13), LineageOS
`~/android/doha-24.0` (`out/target/product/amogus_doha/vendor/...`).

## 1. Summary

| Layer | State on mainline | Effort |
|---|---|---|
| CAMSS for SM6125 | No binding/node. But SM6125's camera IP generation is identical to SDM660/630, which mainline already supports (`qcom,sdm660-camss`). | M (resources + DT), L to first good frame |
| Sensor drivers (4) | None of the four exists upstream. Actuator: DW9767 is close to the upstream dw9768 driver (guess). | L per sensor (S5K2X5 first, groundwork exists) |
| Image processing | libcamera software ISP exists and works on Qualcomm (slow-ish). Android: libcamera has a HAL3 adapter; others run it on Qualcomm phones too (section 6), ours is in section 6.1. | L (integration) + XL if quality matters |
| Venus (video) | No SM6125 data. sm6115/qcm2290 is the closest; clock controller (videocc) is missing. | M |
| Total | | XL (months), almost all of it in sensors + HAL |

Recommendation: section 8. Short form: do Venus first (cheap, visible),
then CAMSS + front camera RAW as the first camera milestone; leave the
Android HAL and the other three sensors until that works.

## 2. Cameras and sensors (doha, checked on XT2019-1 only)

Variant note: only XT2019-1 units (our test unit `<test-unit>`, and the
Himax unit read-only) were available. Per `camera-stack.md`
("Sensors per variant"), the ROM ships ONE config for every board
revision: `camera_config_doha.xml`, selected by build prop
`persist.vendor.camera.customer.config` (source, camera-stack.md). The
config has no second-source entries for doha, so no other module is probed.
Whether an XT2019-2 or another SKU uses other sensors cannot be derived
from files (guess: same). Sibling Motorola devices (sofia, sofiar, sofiap,
rav) use other sensors (ov16e10, ov16a1q, ov02a, s5k4h7, ov8856); not doha.

Source of the table: `out/target/product/amogus_doha/vendor/etc/camera/camera_config_doha.xml`
(sensor/actuator/EEPROM/flash names, lens info), vendor libs under
`vendor/motorola/amogus/proprietary/vendor/lib/` (`libmmcamera_mot_*`,
`libactuator_mot_dw9767.so`), DT
`~/android/doha-kernel/arch/arm64/boot/dts/qcom/trinket-doha-camera-overlay.dtsi`
(lines 261-620). The four sensor subdevs are observed on a running unit
(camera-stack.md): `mot_s5kgm1sp_doha`, `mot_s5k2x5sp`, `mot_s5k5e9`,
`mot_ov16885`.

| Slot | Role | Sensor (lib name) | CSIPHY/CSID, CCI master, mount | Actuator | Flash | Mainline sensor driver |
|---|---|---|---|---|---|---|
| 0 | rear main | Samsung S5KGM1 (`mot_s5kgm1sp_doha`), 48 MP class, f/1.7 4.71 mm | 0/0, master 0, 90 deg, lanes 4 (mask 0x1f) | DW9767 (`mot_dw9767`) | PMI632 | none. Nearest: `s5kjn1.c`, `s5k3m5.c` (different sensors) |
| 1 | front | Samsung S5K2X5 (`mot_s5k2x5sp`), 25 MP class, f/2.0 3.81 mm | 2/2, master 1, 270 deg | none | none | none |
| 2 | rear depth (BACK_AUX) | Samsung S5K5E9 (`mot_s5k5e9`), 5 MP, f/2.2 1.98 mm | 1/1, master 1, 90 deg | none | none | none (`s5k5baf.c` is another part) |
| 3 | rear ultra-wide / video (BACK_AUX) | OmniVision OV16885 (`mot_ov16885`), 16 MP, f/2.2 2.24 mm | 2/2, master 0, 0 deg | none | PMI632 | none |
| - | laser AF | ST VL53L0 per DT (`stmvl53l0@29`), VL53L1 per blobs, AP I2C `0x29` on `qupv3_se3_i2c`, not CCI | | | | `drivers/iio/proximity/vl53l0x-i2c.c`, `vl53l1x-i2c.c` exist; see SENSORS.md |

Notes.
- source: The downstream DT names no sensor and no I2C address; the sensor
  libraries carry them (camera-stack.md "Kernel DT"). Front sensor: slave
  address 0x20 (8-bit), CCI custom I2C mode (camera-raw.md:212-215, observed
  via ioctl trace). Other sensors' addresses are not yet recorded; they
  have to come from the same ioctl-trace method (#127) or from `strings`
  on the sensor libs (no disassembly needed).
- source: Front and ultra-wide both use CSIPHY/CSID 2 (shared PHY; the
  front sensor sits behind a mux, GPIO `CAM_MIPI_SEL`, tlmm 27 in the DT
  `qcom,gpio-custom1`; lines 335-340 of the overlay). A mainline DT must
  model that mux (gpio-controlled), otherwise slot 1 and 3 cannot work.
- source: Per-sensor supplies are GPIO-switched LDO enables (AVDD, DVDD,
  AF) plus `cam_vio` = L12A 1.8 V; MCLK0..3 from GCC (24 MHz). On mainline
  these become `gpio-regulator`/fixed-regulator nodes. Exact GPIO numbers:
  rear 34/48/47/49/45, front 35/42/49/45/27, depth 36/46/132/84, video
  44/41/132/84/27 (overlay lines 273-600). Note tlmm 49, 45, 27 and 132/84
  are shared between slots (shared AVDD/DVDD rails): guess, needs a schematic.
- source: There is one DW9767 actuator (CCI master 0) and one flash (PMI632
  flash/torch/switch). There is no OIS node (camera-stack.md).
- observed: Per-module EEPROMs (4) hold calibration (lens shading, AF
  limits, dual-camera). The software ISP does not need them; they are
  optional quality data.
- Mainline drivers: `drivers/media/i2c` has dw9714, dw9719, dw9768
  (compatibles `dongwoon,dw9768`, `giantec,gt9769`: dw9768.c:531-532), ak7375.
  guess: the DW9767 differs only slightly from the DW9768 (same vendor
  family, VCM driver) and may work with the dw9768 driver plus a
  compatible/quirk; needs its datasheet or a register trace.
  Flash: `drivers/leds/flash/leds-qcom-flash.c` exists; PMI632 support in
  our tree is a separate item (PMI632-CHARGER.md:421 mentions the
  flash interlock).
- Marketing names (48 MP main, 16 MP ultra-wide, 5 MP depth, 25 MP front)
  come from outside the tree (camera-stack.md says so too).

## 3. CAMSS for SM6125

### 3.1 What exists upstream (source, `drivers/media/platform/qcom/camss/camss.c`)

Compatibles at camss.c:5813-5825: qcm2290, sa8775p, sc7280, sc8280xp,
**sdm660**, sdm670, sdm845, sm6150, sm6350, sm8250, sm8550, sm8650 (and more).
No sm6125, no sm6115 compatible of its own (sm6115 would use qcm2290).
`camss.c:5666-5675` is `sdm660_resources`: `CAMSS_660`, `csid_ops_4_7`
(CSID `csid-v5.0`/gen 4.7), ISPIF resource `ispif_res_660`, VFE
(`vfe_res_660`, VFE 4.8), CSIPHY 3-phase 1.0 (`camss-csiphy-3ph-1-0.c`).
Files: `camss-csid-4-7.c`, `camss-ispif.c`, `camss-vfe-4-8.c`,
`camss-csiphy-3ph-1-0.c`. The sdm630 DT node exists:
`arch/arm64/boot/dts/qcom/sdm630.dtsi:2026` (`qcom,sdm660-camss`) with
the CCI at `sdm630.dtsi:2175` (`qcom,msm8996-cci`).
Binding: `Documentation/devicetree/bindings/media/qcom,sdm660-camss.yaml`
(42 clocks).

### 3.2 Which upstream SoC is closest (source)

Downstream trinket (SM6125) camera DT `trinket-camera.dtsi`:
- CSIPHY `qcom,csiphy-v3.5` (lines 27, 58, 89), 3 PHYs at 0x1628000,
  0x1629000, 0x162a000.
- CSID `qcom,csid-v5.0` (lines 120-222), 4 CSIDs at 0x5c30000 + n*0x400.
- ISPIF `qcom,ispif-v3.0` (line 368), 0x5c31000.
- VFE `qcom,vfe48` x2 (lines 448, 526), 0x5c10000 and 0x5c14000.
- CCI `qcom,cci` 0x5c0c000, CPP, JPEG, JPEG DMA at 0x5c1c000/0x5ca0000.
Downstream SDM660 `sdm660-camera.dtsi` uses the same strings (csiphy-v3.5,
csid-v5.0, ispif-v3.0, vfe48). The SDM660 mainline cover letter (lore,
Angelo Del Regno 2020) names the hardware "3x CSI PHY 3-Phase v1.0, 4x CSID
v5.0, 2x ISPIF v3.0, 2x VFE 4.8"
(https://lore.kernel.org/lkml/20201018125237.16717-1-kholk11@gmail.com/).
So SM6125 is an **SDM660-generation CAMSS** (4 CSID, ISPIF, VFE 4.8),
not the QCM2290/SM6115 one.
Not SM6115/QCM2290: those use CSID 340/VFE 340 (Spectra 520 era, ticket
series by Loic Poulain, `camss-csid-340.c`, `camss-vfe-340.c`; and SM6115 has
no ISPIF). (https://lwn.net/Articles/1018052/ and lore series
"Add CAMSS support for qcm2290".) The task brief guessed SM6115/QCM2290;
that guess does not hold, SDM660 is the model.

### 3.3 What differs / what must be written (guess unless noted)

1. `sm6125_resources` in camss.c: copy of `sdm660_resources` with SM6125
   clock names and rates (rates from downstream `trinket-camera.dtsi`).
   Binding `qcom,sm6125-camss.yaml`. Effort S-M.
2. Base addresses differ (source): SDM660 camss at 0xca00020/0xca30000,
   CCI 0xca0c000; SM6125 at 0x5c00000 region (`msm-cam` reg `0x5c00000`,
   trinket-camera.dtsi:17), CSIPHY at 0x1628000-0x162a000 (SM6125 has the
   PHYs outside the camss block; check against sdm660's
   `0x0ca34000`..). The CSIPHY clock-mux and ISPIF reg-names have to be
   mapped to what camss.c expects.
3. Clocks: source: `drivers/clk/qcom/gcc-sm6125.c` already has the CAMSS
   clocks (81 `CAMSS` references, `GCC_CAMSS_CCI_*`, `CSI0..3`, `CPHY_CSID*`,
   `MCLK0` ..., `VFE0/1`, `TOP_AHB`) and GDSCs `camss_top/vfe0/vfe1`
   (gcc-sm6125.c:3784-3858). No camera clock controller is needed. That is a
   large saving over e.g. SM6350/SDM845 which need camcc.
4. IOMMU: SM6125 camera has SMMU context banks (`vfe`, `jpeg`, `cpp`...,
   trinket-camera.dtsi:255-280, `msm-arm-smmu-trinket.dtsi`). Stream IDs
   must go into `iommus` (SDM660 CAMSS node has none, since its VFE
   goes through its own mmss SMMU; SM6125's goes through apps_smmu). guess;
   this is the likeliest source of first-frame trouble (an SMMU fault
   instead of image data).
5. Interconnect: `INTERCONNECT.md:74,206` says VFE is "bypass" and there are
   no camera consumers yet. Mainline camss for sdm660 has no ICC; fine.
6. CSIPHY settle count / lane mapping: front sensor uses
   `settle_cnt` 14, lane assign 0x4320, mask 0x1f, 4 lanes (camera-raw.md:
   386-392, observed). The sdm660 csiphy driver computes settle from pixel
   rate; compare against these values.
7. DT: CCI node (`qcom,msm8996-cci`, two masters, pin states from the
   overlay's CAM_* pinctrl), camss node, 4 sensors, actuator, flash.
   MCLK pinctrl (tlmm 34/35/36/44).
8. CPP (post-processor) and JPEG HW: no mainline drivers at all for
   SDM660-gen CPP or JPEG. Not needed for RAW + softISP; the JPEG
   encode is then software. Skip (guess: acceptable).

CAMSS verdict: M for the resource table + binding + DT, plus L of bring-up
risk (SMMU, regulators, PHY). Upstreaming a new SoC is a plus: AngeloGioacchino
did SDM660, Fairphone folks did SM6350 (https://lwn.net/Articles/1043258/).

### 3.4 Variant note
CAMSS is silicon, identical across variants. Sensor fit is what can vary.

### 3.5 What was built, and what section 3 had wrong (#239, 2026-12-17)

Kernel patches 0151-0169 (0168 and 0169 are for libcamera: pixel array and
crop rectangles, frame sync events). It works on the phone (sections 3.7 and 3.8). Labels:
**source** (compared line by line with the vendor kernel), **guess**.

The claim of 3.2 holds (source): the CSIPHY lane settings, the CSID, ISPIF
and VFE register offsets, the lane numbering and the VBIF settings of
SM6125 are those of SDM660. The claim that "mainline already supports" it
does not: in 7.4-rc5 the SDM660 code path can't stream, because
`camss_probe()` doesn't allocate the ISPIF for `CAMSS_660` and the CSIPHY
clock mux isn't mapped. Patch 0151 fixes both.

What differs from SDM660 (source):

| | SDM660 | SM6125 |
|---|---|---|
| Registers | 0xca00000, CSIPHY 0xc824000 | 0x5c00000, CSIPHY 0x1628000 |
| Interrupts | CSID 296-299, CSIPHY 78-80, ISPIF 309, VFE 314/315 | 208-211, 72-74, 212, 214/215 |
| CCI | SPI 295 | SPI 207, GPIO 37-40 |
| Clocks | MMCC, 42 | GCC, 41; the CSIPHYs have a clock of their own besides the timer |
| Power domains | the VFE GDSCs are children of the top one | no parent in `gcc-sm6125`: the driver must switch the top one on first (0152) and it must be listed |
| VDD_CX | no vote | needed: nominal for 320 MHz CSIPHY and 480 MHz VFE (`required-opps`, domain `cx`) |
| VFE QoS / danger-safe | 0xaaa5aaa5... / 0xcccc1111 | 0xfff8fff8 / 0xcccc0011 |
| IOMMU | MMSS SMMU, four streams | apps SMMU, 0x420 and 0x421 mask 0x2 |
| Bus votes | none | VFE to DDR, CPU to camera registers |
| CSI supply | | L18A, shared with the DSI PHY |

So 3.3 item 2 was wrong about the PHYs (SDM660 has them outside the block
too), item 4 about SDM660 having no `iommus`, and item 5 about the
interconnect not mattering. Item 6: downstream's lanes 0, 2, 3, 4 are
mainline's `data-lanes = <0 1 2 3>`; slot 1 is the clock lane.

The pieces:

- `qcom,sm6125-camss` and `qcom,sm6125-cci`, with bindings.
- `s5k2x5.c`: chip ID check (0x2185), the power sequence of #127, one mode
  (2880x2160 RAW10 GRBG, 30 fps), exposure, analogue gain, vertical blanking,
  test pattern. Its tables are in `s5k2x5-regs.h`, patch 0158, which is
  **private like `camera-raw.md` and not in this repository**, so the driver
  doesn't build from this copy. The one write to the sensor's OTP control range is
  left out.
- The front camera in doha's device tree, nodes disabled.
- `motorola-doha-camera.ko`, which enables them. An enabled node without a
  driver would hold back the interconnect's `sync_state` for good
  (`INTERCONNECT.md`), and an enabled one with a bad driver could hang
  every boot. No image ships the modules.

Guesses from before the first run (section 3.7 has the answers):

1. **Link frequency 750 MHz**, from the PLL settings. The PLL formula of the
   related S5KJN1 gives twice that, which a D-PHY can't do; the stock
   software names a pixel clock that fits neither. It only sets the settle
   time here: the clock rates listed are fixed to what the vendor kernel
   uses. With 750 MHz the settle count is 17, downstream used 14. If
   frames don't come or have CRC errors, try other values in the device tree
   and driver together.
2. The stream IDs reach the right context (SMMU faults otherwise).
3. Nothing else needs a clock or a vote that we don't know about.
4. The test pattern register 0x0600 (it works on the S5KJN1).
5. Gain code 0x20 is 1x.

### 3.6 Trying it on the phone

Boot an Android test image built from the same kernel output folder as the
modules. `push` compares the running kernel's build ID with the one
`mainline/build.sh` stored next to the modules and refuses others
(`FORCE=1` overrides). After a change in a module, run
`ANDROID=1 KOUT=... mainline/build.sh camera`: it leaves the kernel alone, so
the modules keep matching the image. Then, from `mainline/camera/`:

```
./camera-host.sh push
./camera-host.sh load       # nothing touches the hardware yet
./camera-host.sh state      # clocks and domains before
./camera-host.sh cci        # enables the CCI, reads the chip ID
./camera-host.sh camss      # probes CAMSS, no register access yet
./camera-host.sh setup      # media graph
./camera-host.sh capture 5  # powers CAMSS and streams
./camera-host.sh pull /tmp/cam
./camera-host.sh tpg 0      # CSID0's test generator, needs no sensor
```

Each step ends with `ok:` or `FAILED:` and writes its name to the kernel
log first, so pstore shows how far a hang got. Load order:
`mainline/camera/modules.txt`.

Where a hang is most likely, worst first:

1. `cci`: the CCI's version register is the first access to the camera
   block (0x5c0c000). It hangs if the top GDSC or an AHB clock is off.
2. `capture`: starting the stream (not opening the node) powers the CSIPHY,
   CSID, ISPIF and VFE in turn and resets each. A missing reset interrupt gives a timeout
   message, not a hang.
3. Starting the stream: an SMMU fault is logged, the frames stay empty.
4. `rmmod` of `i2c-qcom-cci` before patch 0166: it wrote a register with the
   clocks and power domain off. With it the unload works (section 3.8).
   Unloading the sensor driver or CAMSS wasn't tried, so reboot instead.
   `motorola-doha-camera` can't be unloaded.

`media-ctl` and `v4l2-ctl` are static arm64 builds of v4l-utils 1.30.1, in
`~/doha/mainline/camera-tools/` (`build.sh` there rebuilds them). `raw10.py`
prints a histogram and writes a debayered PNG for each frame; it was checked
against the lit-room frame of #127.

### 3.7 First run: it works (#239, 2026-12-17)

Image `p1221l-enforcing-adbkey`, test unit (XT2019-1), two boots, no hang.
Logs and frames: `~/doha/mainline/logs/p1221l/` (not
published). All of this is **observed**.

| Step | Result |
|---|---|
| `cci` | chip ID 0x2185 at the first try |
| `camss`, `setup` | `/dev/media0` with the sensor |
| `capture`, first try | `Failed to power up pipeline: -22`, no frames: see below |
| `capture 5`, with patch 0162 | 5 frames, 38880000 bytes, 29.98 fps, no SMMU fault |
| Dim room, default settings | median 70, black level 64, noise between frames 1.7 (standard deviation) |
| Blanking 8610, exposure 10760, gain 512 | a clear, sharp picture, partly overexposed (17% saturated), 12.5 fps as calculated (8610 + 2160 lines) |
| 60 frames | 29.98 fps; the last one has sequence number 59, so none was dropped |
| 10 times start and stop, 10 frames each | all complete, about 30 fps, no kernel message; CAMSS is suspended and its GDSCs are off afterwards |
| Sound and Wi-Fi afterwards | work: the amplifier's voltage sense shows a quiet 1 kHz tone (also while the camera streams) and nothing when a silent one is played; Wi-Fi off, on and scan |

**The fix** (patch 0162): `csid_set_power()` first powers the VFE with the
CSID's own number. There are four CSIDs and two VFEs, and for CSID2 that
returned -EINVAL. The same goes for SDM660 upstream. The trace events `clk`
and `rpm` showed it: the CSIPHY came up, and then nothing of the CSID.

The guesses of section 3.5:

1. **Link frequency 750 MHz: good enough.** A PN9 test pattern frame has
   no wrong bit in 6.2 million pixels (each must follow from the one
   before it), so the settle count of 17 is fine. The real frequency is not
   measured.
2. Stream IDs: right, no SMMU fault.
3. No clock or vote is missing for this path. Not tried: the PIX line, the
   other PHYs, CSID3, and suspend with a stream running (VFE1, CSID0 and
   CSID1: section 3.8).
4. Test pattern register 0x0600: works. 2 gives colour bars, 3 fading
   bars, 4 PN9. 1 (solid colour) gives black, as the colours aren't set.
   The bars' colours confirm the GRBG order.
5. Gain code 0x20 is 1x, the gain is code / 32: from 32 to 64 to 128 the
   signal above black goes 17.5, 34.8, 69.4. Exposure is linear as well.

The first frame of a stream can be brighter than the rest, seen with the
long exposure; software should skip it.

Not tested: other units, other doha variants.

Next: the ultra-wide camera's half of the shared PHY switch (it needs a real
mux instead of a pin state), libcamera's software ISP (step C3 in section 8),
and loading the modules at boot once the camera is used by something.

### 3.8 Fixes after the review (#239, 2026-12-17)

Image `p1221l-enforcing-adbkey` again, with new modules, one boot of 12
minutes, no hang, no oops, no SMMU fault. Logs:
`~/doha/mainline/logs/p1221l-fix/`.

| Patch | What was wrong (source) | Test (observed) |
|---|---|---|
| 0164 | `ispif_reset()` switches both VFE domains on and off, but `camss-vfe.c` kept one link pointer without a count: with a VFE already on, its last user passed NULL to `device_link_del()`. Always with CSID0/1, with CSID2 when another line of the VFE streams | see below; the old modules were not run in this state |
| 0165 | 0162 also let a CSID without a VFE succeed on SoCs where it is part of one | builds; CSID2 still works. Other SoCs not tested |
| 0166 | `cci_remove()` halted the CCI without resuming it | `rmmod i2c_qcom_cci` with the CCI suspended and the top GDSC off: returns 0, no timeout, clocks and GDSC off afterwards |
| 0167 | comment only: what system sleep does to a stream | not tested |

**Second user of a VFE** (0164). A second, unlinked line (`msm_vfe0_video1`
or `msm_vfe1_video0`) streams without getting a frame while the front
camera starts and stops. Opening the node isn't enough: CAMSS powers up at
STREAMON. Five rounds for each of the two nodes, each in three orders: the
second stream starts first and stops last, starts later and stops last,
starts first and stops first. All 30 captures were complete. As long as
the second stream ran, the domain of its VFE stayed on, and after each
round both VFE domains were off. Each stop of the
second stream logs `VFE sof timeout` and `VFE reg update timeout`, as no
frame ever comes. One of the 30 captures had a gap of about a second (22.6
instead of 30 fps), in an order where the other line of the same VFE was
stopped meanwhile. The length fits those two timeouts; the cause wasn't
looked into.

**CSID test generator.** CSIDs of this generation have one that needs no
sensor or PHY. `camera-host.sh tpg CSID [VFE]` takes five 1920x1080 RAW10
frames of it. CSID0 to VFE0, CSID1 to VFE0 and CSID1 to VFE1 each gave five
identical frames in which every byte of a line is one more than the one
before it, as pattern 1 should. So for the rear and the depth camera
everything behind the PHY works; CSIPHY0, CSIPHY1 and the sensors are
untested.

**Front camera.** 5 and 60 frames and 10 starts and stops of 10 frames, all
complete. Streams to `/dev/null` ran at 29.96-29.99 fps. Some written to
`/data` missed a frame: in the 5 frame run the gap (67 ms) came when the four
buffers were used up, probably because `v4l2-ctl` was still writing. The
sequence number doesn't show that: CAMSS only counts frames it delivers. So
judge the frame rate with `--stream-to=/dev/null`.

**Suspend while streaming.** Not tested: the test image stays awake on USB.
From the code: the sensor is powered off in suspend and is in standby
afterwards, so a stream gives no more frames until userspace stops and starts
it. imx355 and ov08x40 do the same, and the driver keeps it that way
(0167).

## 4. Existing groundwork (observed)
#127: RAW10 from the S5K2X5 on 4.14 without Qualcomm libs
(`docs/clean-room/camera-raw.md`, which is private and not in this
repository; `camraw` in qcom-open-daemons#8):
output 2880 wide, `V4L2_PIX_FMT_SGBRG10` capture format reported by the
driver (camera-raw.md:344, GRBG per the ticket), CCI addr 0x20, MCLK 24 MHz,
register init lists (camera-raw.md:297-321, 650-705). Sensor knowledge
carries over to a V4L2 sensor driver; the camera_v2 plumbing does not.

## 5. Sensor drivers: what each needs (guess unless noted)

Each driver: register init lists per mode, power sequence, exposure/gain
controls, test pattern, lane config. None of the four has an upstream
driver (checked `drivers/media/i2c`, `grep` of the tree for s5k2x5,
s5kgm1, ov16885, s5k5e9 found nothing).
- S5K2X5 (front): register lists already captured (camera-raw.md). Bayer
  order, mode 2880 wide. Effort M-L. Best first target.
- S5K5E9 (depth, 5 MP): simple, widely documented in other drivers (Samsung
  5E-class). M. Little user value (depth only).
- OV16885 (16 MP ultra-wide): OmniVision, no public datasheet; init list
  only from the vendor library (reverse engineering needed). L.
- S5KGM1 (48 MP main, quad-Bayer): the key camera; large init tables, PDAF
  (not needed for a first version), remosaic modes. L-XL. Binning to 12 MP
  is the usable first mode.
- Reverse engineering method: strace-like ioctl capture of the stock HAL's
  sensor init (as done in #127) or `strings`/table extraction from
  `libmmcamera_mot_*.so`. Clean-room constraint (layer-2 interface
  description) applies, same as the existing camera-raw.md workflow.
- Actuator DW9767: try dw9768.c (S); EEPROM: nvmem `at24`-like generic
  (S) if needed.

Effort total sensors: L-XL (several weeks per sensor, parallelisable only
with more hardware access).

## 6. Image processing: libcamera softISP and the Android HAL

Sources (web, secondary): FOSDEM 2026 libcamera softISP slides
(https://fosdem.org/2026/events/attachments/TKSK3G-libcamera-softisp/slides/263009/libcamera_r0fvfbu.pdf,
search snippet; I could not fetch the PDF) say the CPU softISP is upstream
with AWB, AGC and gamma, and "works on all tested Qualcomm platforms",
too heavy for low-end ARM (TI AM64x, i.MX8M); a GPU softISP is in
development (OnePlus 6 / SDM845 listed as tested with the GPU path).
Ideas on Board / Linaro, "Qualcomm's very first open ISP driver"
(https://ideasonboard.com/news/qualcomm-first-open-isp-driver): softISP
described as the stop-gap, with raw capture + software processing;
Qualcomm's own OPE (offline engine) series exists for newer SoCs
(not SDM660-gen).
postmarketOS: Fairphone 6 main camera works with mainline qcom-camss +
libcamera softISP (https://byteiota.com/fairphone-6-postmarketos-camera-works-no-blobs-needed/,
secondary blog). OnePlus 6: libcamera 0.3 softISP running by default; "image
quality and performance not quite where we want them" (Mobian
qcom-support issue 7,
https://salsa.debian.org/Mobian-team/devices/qcom-support/-/issues/7).
Early (Dec 2023) number: ~0.45 fps on an early build; roughly +50% from
later debayer optimisations (https://lists.libcamera.org/pipermail/libcamera-devel/2023-December/039745.html).
I found no current fps/CPU numbers for a mid-range phone; assume preview
at reduced resolution (e.g. 1080p binned) is possible and full-res stills
are slow (guess). SM6125 CPU is an 8-core Kryo 260 class (A73/A53-derived,
guess), weaker than SDM845.

Android HAL: libcamera ships an Android camera HAL3 adaptation layer.
**Corrected 2026-12-17**: this section said nobody was known to run it on a
Qualcomm phone. It does run: raspberry-vanilla has it behind the AIDL
camera provider on Android 17 (Raspberry Pi), and the mainline work for the
Pixel 4a (sunfish, SM7150) uses the same code with CAMSS and the software
ISP (source: both repositories; sections 6.1 and 6.2).
Alternative without the HAL: none for Android apps (they need the camera2
HAL). A linux-only validation path (`cam`, `qcam` in the base system) is
enough for the first milestones.

Quality/CPU verdict: usable (slow) for stills and a low-res preview;
no 3A beyond basic AWB/AGC, no autofocus logic for the VCM (libcamera AF
algorithm is not in softISP, guess), no lens shading from the EEPROMs unless
added. Do not promise 4K video or HDR.

### 6.1 The front camera in Android (#239)

Built 2026-12-17 (image `p1221n`; `p1221m` before the review had no camera,
its provider could not register); first run on the phone and fixes in 6.1.1. Labels as above; what was
measured on the PC says so.

```
camera app -> camera service (permission, privacy indicator)
  -> provider service, AIDL V1 ("libcamera/0"), user cameraserver
    -> camera.libcamera.so: camera3 HAL: YUV scaling, JPEG
      -> libcamera.so: simple pipeline, software ISP on 2 CPU threads
         + ipa_softisp.so: exposure, gain, white balance
        -> CAMSS /dev/video2.., /dev/media0, /dev/v4l-subdev*
```

Where the code comes from: `raspberry-vanilla/android_external_libcamera`
(pinned in `userspace/pins.txt`; libcamera 0.8.0, LGPL-2.1-or-later, with
the AIDL provider from AOSP, Apache-2.0) and the patches in
`mainline/android/camera/patches/`. 0001 updates the parts we build to the
upstream version that was measured on the phone, 0002-0008 are from the
Pixel 4a work (their authors are in the patches), and 0009-0026 are ours
(0014-0018: fixes after the review, 0019-0022: after the first phone test,
see 6.1.1, 0023-0025: after the review of those, see 6.1.2, 0026: the
photo/video switch fault of 6.1.3). `build.sh
sync` puts it all into `device/motorola/amogus_doha_mainline-camera`. The
generated files (0013) come from libcamera's meson build.

**Turning it off.** `adb root; adb shell setprop persist.vendor.doha.camera 0`
and a reboot: no camera module is loaded any more, and Android has no
camera. `1` turns it on again, at once. On by default. The property is in
`/data`, so a wipe turns the camera on again. `androidboot.doha.camera=0` on
the kernel command line always keeps it off: build the image with it in
`CMDLINE_EXTRA`, or put it in the header of `boot.img` (a command line of at
most 511 bytes; `container-build.sh` checks that).

**Start.** `doha-camera` (rootdir/camera) runs when Android has booted:
it checks the build ID of the kernel against the modules' one, loads them,
switches on the CCI, waits for the sensor, switches on CAMSS, and then init
starts the provider. Each step is in the kernel log (`doha-camera:`).

Before the first module, `doha-camera` writes the marker
`/data/vendor/doha_camera/loading`, checks that it is on the disk (else it
stops), and removes it when the provider has run for 60 s without a restart.
So after a hang or a step that failed, the next boots leave the camera alone
(`vendor.doha.camera.state` is `blocked`); `rm` the marker as root and reboot
to try again. A provider that stops or doesn't start in that minute is not
started again in that boot, but it is no hang: the phone still runs
`doha-camera`, which counts it in `/data/vendor/doha_camera/hal_failures`
and removes the marker, so the next boot tries again. Only at the third such
boot in a row does the marker stay; a provider that runs its minute resets
the count. Switching the phone off during it is no failure.
Not caught: a hang after that minute, e.g. in a later recording, and a wipe of
`/data` (also by `doha_return.sh`) removes the marker. The kernel command line
is for those.

**What the pictures show.** The software ISP makes one picture per frame,
and the HAL makes all streams of an app from it:

| App asks for | Source | View |
|---|---|---|
| no photo or video above 1440x1080 (previews up to 1920x1440 count as small) | the whole frame binned 2x2 to 1440x1080 (previews scaled up from it) | the whole view |
| a photo above 1440x1080 | full 2872x2160 for the requests with that photo, binned for the others | the whole view |
| a video (or other non-preview stream) above 1440x1080, no large photo | 1:1 from the middle, the size of the largest stream, e.g. 1920x1200 | 2/3 of the width, about half of the height |

A stream with another shape than 4:3 is cropped, not squashed. So a 1080p
video is sharper but shows less: the view can jump when an app goes from
photo to a 1080p video. The sensor itself only runs its 2880x2160 mode, so
photos are 6 MP. AE keeps frames at 33.3 ms at most (30 fps) if the app's
range reaches 30 fps, and raises the gain instead (0022); a range entirely
under 30 fps, e.g. [10, 24], is kept as the app set it (0024). The results'
crop region is the part of the sensor's view the picture shows (0025).

Speed: with libcamera's software ISP on two little cores, a 1:1 1080p crop
and a 1440x1080 one ran at 30 fps on the phone; recorded full size frames
took 68 ms each (observed 2026-12-17, with libcamera's test programs). On a PC
the binned picture takes 5.0 ms of CPU time, the 1080p crop 5.5 ms and the
full one 16.5 ms, so the preview should also reach 30 fps, less what the HAL's
scaling costs, and a photo holds it up for a few frames (guess). The NEON
code gives the same bytes as the plain C++ (checked with qemu, 60 recorded
frames), and the HAL's cropping and scaling was checked with the phone's
libyuv under qemu.

**Access.** The nodes are `camera_device`, which the platform policy gives to
camera HALs only; Venus keeps `video0` and `video1`. Only `doha-camera` may
load the modules, and the provider can't.

The SELinux rules, checked in the built policy but not on the phone:

| Who | Needs | From |
|---|---|---|
| provider | add and find its service: the label of `ICameraProvider/libcamera/0` is `hal_camera_service` | ours, `service_contexts`; the rule is the platform's |
| provider | binder calls to and from the camera service, fds of it and of apps | platform `hal_camera.te` |
| provider | `camera_device`, `video_device` read and write, `dmabuf_system_heap_device` read | platform `hal_camera.te` |
| provider | fds of the graphics allocator | platform `hal_camera.te` |
| provider | find the mapper and the allocator and call it (`hal_client_domain`), or libui aborts at the first picture | ours, `hal_camera_default.te` |
| provider | read sysfs directories and `sysfs_camera`, `sys_nice` | ours, `hal_camera_default.te` |
| provider | `use` the composer's fds: the acquire fence of a preview buffer is the composer's release fence (a `sync_file`) | ours, `hal_camera_default.te`; the platform gives cameraserver, codec2 and apps the same |
| `doha-camera` | `sys_module`, `module_load` from `vendor_camera_module_file`, `kernel:key search` | ours, `doha_camera.te` |
| `doha-camera` | read `/sys/kernel/notes`, write the module's `camss` switch, stat the nodes, write the kernel log | ours, `doha_camera.te` |
| `doha-camera` | its marker in `doha_camera_data_file`, its properties; read the switches | ours, `doha_camera.te` |
| `vendor_init` | set `vendor.doha.camera.hal_restarted` (`onrestart` of the provider) | ours, `doha_camera.te` |

**What an app can send.** The camera service checks the types in a request,
not the values. The HAL takes only the stream and thumbnail sizes it offers,
and leaves out a GPS position, time or method that EXIF can't hold. A buffer
that doesn't fit its stream comes back as failed instead of being overrun.

**Tests on the PC** (`mainline/android/camera/test/`): `run.sh` builds the
HAL's checks, JPEG encoder and EXIF code with the sanitizers, `loader-test.sh`
runs `doha-camera.sh` against a made-up phone. Neither runs the HAL itself.

**To check on the phone**, in this order: `dumpsys media.camera` lists
`libcamera/0` and a front camera, no `avc: denied` for `hal_camera_default` or
`doha_camera`; the marker is gone about a minute after `ready` in the kernel log;
preview; a photo of the full and of a smaller size, both opening with a
thumbnail; a video; the provider's count of open files
(`ls /proc/<pid>/fd | wc -l`) doesn't grow over a minute of preview.

**Not there:**
- the GPU software ISP (a property to choose it was planned): libcamera's GPU
  code only writes RGB, so every frame would still need a conversion to NV12 on
  the CPU, and Mesa would have to load in the provider;
  research, a GPU NV12 output and a plan in `GPU-ISP.md` (#317);
- zoom: the software ISP has no crop control, so apps only get 1x;
- flash, autofocus (the hardware has none), the three rear cameras;
- a colour matrix and lens shading: colours are plain and corners darker;
- a hardware video encoder: recording uses the software H.264 encoder, 1080p
  may drop frames (guess);
- sensor variants: only XT2019-1 units were looked at. If another sensor
  answers, or none, `doha-camera` stops before CAMSS, there is no camera, and
  the next boots don't try again.

### 6.1.1 First phone test and its fixes (#239, 2026-12-17)

Image `p1221n` on the phone (logs `~/doha/mainline/logs/p1221n/`): Aperture
showed a preview, took photos and recorded, but (observed):

| Fault | Cause (source) | Fix (image `p1221o`, not run on the phone yet) |
|---|---|---|
| provider crashed 3 times on close (`close: ... 1 inflight buffers`, SEGV in libyuv `UVScale`) | `stop()` freed the request descriptors, and so unmapped the destination buffers, while a post-processing job still wrote into one; nothing ever flushed the post-processors (upstream and the Pixel 4a fork have the same code) | 0019: flush, close and configureStreams stop the camera, fail the queued jobs, wait up to 1 s for the running one and for all results; the provider ends (`Fatal`) rather than unmap under a job that runs after two waits |
| deadlock going from photo to video | a post-processing thread sent a result holding the descriptors' lock; the camera service waited in `setErrorState` for its lock, held by its flush, which waited in `repeatingRequestEnd` for the provider's only binder thread, which waited in `processCaptureRequest` for the descriptors' lock | 0019: no callback with a HAL lock held, one sender at a time; ERROR_BUFFER sent just before its result; the provider starts its binder thread pool |
| `sensor timestamp (0) ... doesn't match shutter timestamp`, which put the camera service into its error state | 0005 gave the shutter the current time but the metadata kept 0; with the software ISP a cancelled capture completed its outputs as if written | 0019: metadata has the shutter's timestamp, `partial_result` 1 with any metadata; 0020: the outputs of a failed capture are cancelled, so the request fails with ERROR_REQUEST |
| `avc: denied { read }` of `default_prop`, 44 times | each session read `ro.camera.req/res.fmq.size`, which vendor code can't | 0021: only the `ro.vendor.camera.` names |
| `avc: denied { use }` of `hal_graphics_composer_default` fds | acquire fences of preview buffers | rule above |
| orientation 90, stock had 270 | the DT had `rotation = <270>`; the binding's rotation is the counter-clockwise correction, and a frame is upright after a quarter turn counter-clockwise (`docs/clean-room/camera-raw.md`) | kernel patch 0173: `rotation = <90>`; Android gets 270, the buffers stay unmirrored and apps mirror the preview |
| preview about 16 fps, provider 130-180 % CPU | a 1600x1200 preview with a video stream made a 1:1 crop source (no binning, middle of the view only); AE lengthened frames to the 66.7 ms end of the [15, 30] fps range | 0022: binned source unless a photo or video is above 1440x1080; AE frame duration capped at 33.3 ms |

Host checks: `test/run.sh` passes; the changed files compile without
warnings with the tree's clang and `-Wthread-safety`. The flush and close
paths were not run on the PC.

**Phone checks for `p1221o`**, beyond the list above: 20 close/reopen cycles
and 10 photo/video switches with no tombstone, no `inflight buffers` and no
`sensor timestamp` line in logcat; no `avc: denied` for `hal_camera_default`;
`dumpsys media.camera` says orientation 270 and a portrait selfie preview is
upright and mirrored, the saved photo upright and not mirrored; preview at
about 30 fps in a dim room (the frame counter of `dumpsys media.camera`) with
the provider's CPU below the 130-180 % of `p1221n`; the log line `N streams
from 2872x2160` for photo and for video with a 720p or smaller video.

Orientation, checked by the owner in daylight on 2026-12-18: the front camera's
video is upright and not mirrored, and the scene is recognisable. With patch
0173 (`rotation = <90>`, Android orientation 270) no further rotation or mirror
fix is needed.

### 6.1.2 Fixes after the review of the phone test fixes (#239, 2026-12-18)

The review of PR #311 left five small points, fixed on branch `camera-239b`
(image `p1221p`, run on the phone 2026-12-18, see below):

| Point | Fix |
|---|---|
| a provider that stopped in its first minute left the camera off for good, as a hang does | `doha-camera.sh`: such a stop removes the marker and is counted; the camera stays off only after three boots in a row (6.1, Start). A hang or a failed module step still keeps the marker. `test/loader-test.sh` covers it |
| `stop()` went on when results were still unsent after its wait, and freed descriptors and streams that a sending thread could still use | 0023: unsent results count as a failed drain, so `stop()` waits a second time and then ends the provider, as for a post-processing job that hangs |
| the 33.3 ms cap fixed the rate of a range under 30 fps at its high end ([10, 15] became 15 fps) | 0024: the cap only for ranges that reach 30 fps; others go to libcamera as [1/max, 1/min] |
| `ANDROID_SCALER_CROP_REGION` said the whole view also for the 1:1 middle crop | 0025: the simple pipeline reports the software ISP's output window, mapped onto the sensor's analog crop, as `ScalerCrop` |
| the docs said 1436x1080 | it is 1440x1080: `halfSize()` is the 2872x2160 maximum aligned up to 2880 and halved, the same as the debayer's binning of the 2880x2160 frame |

Host checks: the series applies to the pinned libcamera as `build.sh` does
it; `test/loader-test.sh` passes. The HAL changes were not compiled.

**Phone checks for the next image**, besides those of 6.1.1: the HAL
compiles and starts; `dumpsys media.camera` or a logcat of the results shows
a crop region of about 2/3 of the active width for a 1080p video and about
the whole active array for preview and photo; an app range such as [10, 24]
fps (Open Camera's FPS setting, if it offers one) gives frames between 41.7
and 100 ms in the dark; 20 close/reopen cycles with no `Fatal` from `stop()`;
and once, `kill` of the provider in its first minute leaves
`hal_failures` at 1 and no marker, and the camera works after a reboot.

**Result on the phone (`p1221p`, 2026-12-18, logs
`~/doha/mainline/logs/p1221p/`):** the HAL compiles and starts (the image is
`p1221o` plus 0023-0025 and the new `doha-camera.sh`). Crop region in the
latest result (`dumpsys media.camera`): preview and photo `[16 8 5744 4320]`
(whole active array `8 8 5760 4320`), video `[968 968 3840 2400]` (2/3 of the
width; the 1920x1200 video stream, also while recording). A throwaway Camera2
app (`fpstool/`, local only) asked for AE range [10, 24] (the HAL advertises
[15, 30] and [30, 30] only): frames came every 100.0-100.7 ms in a dim room,
so the cap holds; the 41.7 ms end was not seen (the scene was never bright
enough to reach it). 20 close/reopen cycles and 10 photo/video switches: same
provider pid throughout, 0 tombstones, 0 ANR, no `Fatal`, no `inflight
buffers`, no `sensor timestamp` line, no `avc:` in logcat or dmesg. `kill -9`
of the provider 3 s into its first minute: `hal_failures` 1, marker gone,
state `failed` ("the HAL stopped (1 of 3 boots in a row)"); after
`test-boot.sh restart` the provider ran and Aperture worked. Not re-measured
here: fps and CPU of the 6.1.1 checks, and the orientation check by eye.

### 6.1.3 Photo/video switch refused, and 1080p video (#239, 2026-12-18)

**Fault** (phone measurement `p1221q`, image `p1221p`, logs
`~/doha/mainline/logs/p1221q-stall/logcat-cycles.txt`; once also in
`p1221p/logcat.txt` at 08:15:06.966). In the photo/video switch phase a
reconfigure was refused, and Aperture showed no frames until it was
force-stopped (CameraX gives up with `ERROR_GRAPH_CONFIG`):

```
08:16:24.505 E LibcameraDeviceSession: preProcessConfigurationLocked: stream 6 configuration changed!
08:16:24.505 E AidlCamera3-Device: configureStreams: Transaction error:
08:16:24.505 E Camera3-Device: Camera 0: configureStreamsLocked: Unable to configure streams with HAL: Function not implemented (-38)
```

**Cause** (measured: the log; inferred: which stream 6 was). The AIDL
session in libcamera's provider (`src/android/hal/device/LibcameraDeviceSession.cpp`,
`preProcessConfigurationLocked`, copied from AOSP's HIDL 3.2 wrapper) keeps
each stream in `mStreamMap` and refuses an id that comes back with another
type, size, format or data space. The camera service keeps an id across a
session change only for an output it didn't change: stream 6 had served 65
buffers before (`Stream 6 dequeueBuffer latency histogram (65) samples`
right after), and only the JPEG reader got a new surface, so it was the
kept preview. But the entry in `mStreamMap` is the `camera3_stream_t`
given to the HAL, and 0012 sets `data_space` of every
IMPLEMENTATION_DEFINED stream to JFIF in `configure_streams`. The stored
data space was therefore JFIF, the new request still said what the app
asked, and every kept IMPLEMENTATION_DEFINED stream (preview, video)
looked changed. A switch only failed when CameraX kept the preview surface,
which is why most switches passed. LineageOS's own common AIDL wrapper
(`hardware/lineage/interfaces/camera/aidl/device/CameraDeviceSession.cpp`,
~line 988) compares only type, size and physical camera, and takes format
and data space from each new request, because HALs may override them.

**Fix: 0026.** The session compares type and size only and resets format
and data space from the request at each configure, as it already did for
usage and rotation, so the HAL decides on them again. It also reports the
requested data space back when the HAL kept it: the HAL is device version
3.3, so the session hands it the legacy form (`mapToLegacyDataspace`) and
returned that as an override, which the camera service logged as
`configureStreams: Stream 1: DataSpace override not allowed for format 0x21`
at each JPEG configure (it ignores such overrides, so that was only log
noise).

Host check: the series applies to the pinned libcamera as `build.sh` does
it. 0026 was not compiled (the AIDL session is not in `test/hal-test.cpp`).

**Phone checks for the next image:** the provider compiles and starts; 30
or more photo/video switches in Aperture, also with a photo or a recording
between them, with no `configuration changed`, no `-38` and no
`DataSpace override` line; preview and video still look right after each
switch (the HAL sets JFIF again at each configure).

**Phone result of 0026 (image `p1221r`, 2026-12-18, logs
`~/doha/mainline/logs/p1221r/`):** the provider compiles and starts
(started lazily by Aperture; it has no `init.svc_debug_pid` property, so
the pid came from `pidof`: 2441 throughout, no restart). 36 photo/video
switches in Aperture (9 with a 4 s recording, 12 with a photo in between)
and 20 close/reopen cycles: `configuration changed` 0, `(-38)` 0,
`DataSpace override` 0, `avc: denied` 0, `Fatal` 0, tombstones 0, and
every switch showed frames (`Frames produced` never 0; `switch.txt`).
Mean RGB of a photo before and after the switches: 39.3/42.2/40.9 and
43.5/46.4/45.1 (same hue, about 4 levels brighter, same dim scene, so
not a colour shift; no strict same-exposure comparison). The provider fd
count needs root (`adb root` only at the end), so it was not measured.

**1080p recording is limited by the software H.264 encoder, not the HAL**
(measured, `p1221q`, issue #239 comment of 2026-12-18): a perfetto trace
of two 10 s recordings shows the camera service's request thread waiting a
median 35 ms per frame for the video buffer from the encoder's surface,
while an `avc.encoder` thread runs at about 100 %; the HAL's
`processBatchCaptureRequests` takes 0.8 ms on average. The mp4s average
26 fps with about 35 single-frame skips. A control without the encoder
(1920x1080 and 1600x1200 into ImageReaders, 20 s) held 30.0 fps, longest
gap 34 ms. The cure is the hardware encoder (#238), or offering at most
720p video until then (the owner's choice).

**With the hardware encoder** (`p1221u-long`, 2026-12-18, #238 results in
VIDEO.md): the preview freeze after a stop (`Can't dequeue next output
buffer: Connection timed out`, seen on every stop with the software
encoder) did not happen in ten 5 s recordings, and a 179 s recording held
29.3 fps; three ~1 s timestamp jumps, explained in 6.1.4.

### 6.1.4 The ~1 s jumps in recordings: CAMSS drops a whole drop period (#239, 2026-12-18)

**Fault** (measured): 1080p recordings have gaps of 1.000 or 1.034 s (30
or 31 frame periods) in the video track now and then, besides single
67 ms gaps: three in 179 s on `p1221u-long`, the same on `p1221o`/`p1221p`
with the software encoder.

**Where they come from** (measured, image `p1221u`, logs
`~/doha/mainline/logs/p1221u-ts/`; `p1221u-long/t1-logcat.txt` too):

- Not the muxer or A/V sync: the AAC track is continuous (8395 packets,
  no gap over 25 ms). Not timestamp arithmetic: the encoder's
  `onInputBufferReleased` lines in `p1221u-long` pause for 1.026, 1.035
  and 1.025 s of wall clock at exactly the frames after the jumps, with
  continuous frame indices, so no frames reached the encoder for 1 s.
- Not the HAL or libcamera: a perfetto trace with the v4l2 tracepoints
  during a 180 s Aperture recording (`rec1.pftrace`, `rec1-v4l2.csv`,
  `media/rec1.mp4`, one 1.0006 s jump at 17.25 s) shows libcamera queuing
  raw buffers on the CAMSS node (`/dev/video2`) all through the gap (four
  buffers in the driver), yet the next buffer comes back 1.000 s after
  the one before with the next sequence number (680, 681). The VFE wrote
  no frame for 30 frame periods.
- Trigger: every gap, the 1 s one and all 46 single 67 ms ones, follows
  a frame at whose done interrupt the driver's pending list was empty
  (libcamera queued the buffer back 1-3 ms after the interrupt; with the
  encoder busy the software ISP returns raw buffers just in time). The
  ImageReader control without encoder (`ctl/`, 3 min, `ctl-ts.txt`,
  `ctl-trace.txt`) never had an empty list and had no gap at all: 5335
  frames, sequence continuous, 29.975 fps.
- Mechanism (inferred from the source,
  `drivers/media/platform/qcom/camss/camss-vfe-gen1.c`): with no next
  buffer the done interrupt sets drop pattern 1, the buffer that comes
  a moment later sets pattern 3, and each `vfe_output_frame_drop()`
  toggles the drop period between 30 and 31 so the hardware takes the
  new pattern. Two calls in one frame give the hardware back its old
  period, and a write master that keeps counting its 31/32 frame period
  skips the rest of it: 29 or 30 frames, which is the 1.000/1.034 s seen.

**Fix candidates** (not run on the phone):
1. Kernel patch 0174: toggle the period only once until the register
   update interrupt, so the period the hardware gets always differs from
   its current one. Needs a test image: the check is a 3 min Aperture
   1080p recording with no gap over 67 ms (`rec.sh` and `slack2.awk` in
   the log folder count gaps and empty-list frames).
2. More raw buffers in libcamera's simple pipeline
   (`kNumInternalBuffers`, was 4; 6 cost ~16 MB more) so the list
   rarely runs empty; that also removes most single 67 ms drops. Done in
   patch 0034 (result below).

**Phone result (image `p1221x`, 2026-12-18, logs `~/doha/mainline/logs/p1221x/phone/`):**
two 3 min Aperture 1080p recordings on the CPU path (colour matrix switched off):
no ~1 s gap (p1221u had 3 per 3 min), 29.94 fps average, V4L2 sequence numbers
continuous. Single 67 ms drops fell from 36-46 per 3 min to 2 and 7 (plus two
double drops of 100 ms); each still follows a frame with an empty pending list,
which is now rare. 10 photo/video switches and 5 close/reopen cycles clean.
Remaining drops: candidate 2 (6 internal buffers in the simple pipeline; done, see below).

**Phone result of 6 internal buffers (image `p1221z`, patch 0034, 2026-12-18,
logs `~/doha/mainline/logs/p1221z/phone/`):** two 3 min Aperture 1080p
recordings on the CPU path (no colour matrix), same method as `p1221x`
(`recp.sh`, perfetto v4l2 trace, `mp4stts.py`): 29.97 and 29.96 fps average
(5377 and 5378 frames in 179.4 s), **no ~1 s gap**, and only 1 and 2
single 67 ms drops (`p1221x`: 29.94 fps, 2 and 7). Longest delta 66.7 ms in
both. libcamera provider CPU about 215 % of one core (`top`, 6 samples
at 5 s; `rec*-top.txt`) with the Aperture app at ~67 % and the
`media.c2` service ~20 %. On these two recordings 6 buffers removed most of the remaining
drops (a small sample: 3 drops against 9). The photo/video switch and reopen checks were not repeated.

### 6.2 Sources of the HAL

- https://github.com/raspberry-vanilla/android_external_libcamera, branch
  `android-17.0`, 5ca8580d5622dd3aa5eec31bf0d202e465f8f1cc
- Pixel 4a mainline libcamera (sunfish),
  f6c028c881b3a046a300bdc07a9c87f2bfb56f04, and mateusseiboth's
  a5f381093055e0f733ce5805a7c2233a46b8223c
- https://git.libcamera.org/libcamera/libcamera.git,
  8b48f906ecdd66c3e00b24394856163a17320510

## 7. Venus (video encode/decode)

Source: mainline `drivers/media/platform/qcom/venus/core.c`: compatibles
msm8916/39/96/98, qcm2290 (`qcm2290_res`, core.c:1182-1232), sc7180, sdm660,
sdm845, sc7280, sm8250. SM6115 uses `qcom,sm6115-venus` +
fallback `qcom,qcm2290-venus` (binding
`qcom,qcm2290-venus.yaml`; DT `sm6115.dtsi:1856-1905`). `qcm2290_res`:
AR50_LITE, HFI 4xx, firmware `qcom/venus-6.0/venus.mbn`, 1 vcodec, clocks
core/iface/bus/throttle + vcodec0, max_load 352800 (= 1080p30 + 720p30).

Downstream trinket (source, `trinket.dtsi:831`, `trinket-vidc.dtsi`):
- Venus at 0x5a00000, 0x200000 long (same base as SM6115, which has
  0x5a00000 size 0xf0000).
- `qcom,trinket-vidc`, bus "vidc-ar50-ddr"; allowed clock rates start
  133330000 / 240000000 / 300000000, the same OPP set as the SM6115 venus
  node (sm6115.dtsi `opp-133333333`, 240000000, 300000000). So the
  codec core is the same generation (guess: AR50_LITE, HFI 4xx).
- Firmware via PIL `qcom,venus@5ae0000` (`trinket.dtsi:2390`, firmware name
  `venus`); on the phone in the `modem` partition (`venus.mdt`,
  BLOB-INVENTORY.md:107). Mainline expects `venus.mbn` (single file);
  our `mdt+b0x` need packaging (qcom-mdt-loader handles split files, check
  `venus.mdt` naming; same pattern as other PIL images in the tree).
  `venus_mem` is already reserved at 0x52e00000, 5 MiB (sm6125.dtsi:330).
- Clock/power: SM6125 has a **videocc** at 0x5b00000
  (`qcom,videocc-trinket`, `trinket.dtsi:831`), providing
  `VIDEO_CC_VENUS_CTL_CORE_CLK`, `_AHB_CLK`, `_CTL_AXI_CLK`, vcodec0
  core/axi, and the `venus_gdsc`/`vcodec0_gdsc`. Mainline has no
  `videocc-sm6125.c` (`drivers/clk/qcom/videocc-*.c` list: sc7180, sc7280,
  sdm845, sm6350, sm7150, sm8150, ...; no sm6125). SM6115 instead takes the
  video clocks from GCC, so its Venus DT cannot be copied one-to-one.
  Needs: new videocc driver (derive from `videocc-sm7150.c`/`-sm6350.c`
  using downstream `videocc-trinket.c`, S-M) and the `clocks`/
  `power-domains` of a venus node (the existing `qcm2290_res` has 4 +
  2 clock names, mapped from videocc).
- Needed: `venus_res` for sm6125 (new entry, probably copy of qcm2290_res
  with different `max_load`, `cp_*`, firmware name), binding `qcom,sm6125-venus`,
  DT node with SMMU stream IDs (from `trinket-vidc.dtsi` context banks:
  `venus_ns`, secure ones skipped) and interconnect (none consumers yet,
  INTERCONNECT.md:206). guess: the firmware version on the device may
  be older than `min_fw` 6.0.55 and fail the check, or the HFI may differ.
- Android side: Codec2 V4L2 HAL (`android.hardware.media.c2` + a
  V4L2-based Codec2 component, as in Chrome OS / AOSP `v4l2_codec2`).
  AOSP has `external/v4l2_codec2` (stateful V4L2 decoder/encoder); Venus
  is a stateful V4L2 device, good fit (guess; not tested on our tree).
  Effort M for the Android side, M for the kernel, so M-L total.
- The big win: hardware decode of H.264/HEVC/VP9 for video playback.

## 8. Effort and recommendation

| Step | What | Effort | Risk |
|---|---|---|---|
| V1 | `videocc-sm6125` + Venus resource/DT, firmware, `v4l2-ctl` decode test | M | medium (firmware, SMMU) |
| V2 | Codec2 V4L2 HAL in the Android tree | M | medium |
| C1 | CAMSS SM6125 resources, binding, DT (CCI, camss, regulators, MCLK, mux GPIO) | M | high (SMMU, PHY) |
| C2 | S5K2X5 driver + rear/front DT, `cam`/`libcamera` capture RAW10 (first camera milestone) | M-L | medium (groundwork exists) |
| C3 | libcamera on the board: softISP preview, stills | M | medium |
| C4 | S5KGM1 main (binned mode), DW9767 AF, flash | L | high |
| C5 | OV16885 ultra-wide, S5K5E9 depth, shared PHY mux | L each | medium |
| C6 | libcamera Android HAL (AIDL) integration, dmabuf zero-copy | L-XL | high (corrected 2026-12-17: it does run on the Pixel 4a, section 6) |
| Total | | **XL**, ~3-6 months of part-time work | |

Proposed first camera milestone: **front S5K2X5 streaming RAW10 through
mainline CAMSS into `cam`/`libcamera` (C1 + C2)**, because the sensor
knowledge exists and CAMSS reuse of SDM660 is cheap. Success: `yavta` or
`cam -c1 --capture` gets frames with a plausible raw histogram, then the
softISP shows a preview.

Order: Venus (V1) can start any time and is independent (needs no sensor,
payoff on the UI quickly); camera is better started after the display,
GPU, audio and modem work (M3, M5, M7-M9) matter more for a usable phone
(ANDROID-USERSPACE.md section 9 ordering notes: "a phone without
M8/M9 is not a phone"). So keep M12 behind M6-M9 in priority, but V1 is
cheap enough to do earlier, and C1+C2 is a bounded experiment. Decide on
C4-C6 only after C3 shows acceptable preview speed. Open risks:
(1) no datasheets for the sensors, (2) no known Android libcamera HAL on
Qualcomm, (3) CPU softISP speed on 8x A53/A73-class cores, (4) PMI632
flash and the shared PHY mux are small items that are easy to forget.

## 9. Open questions / not checked
- XT2019-2 / other SKU sensors (no unit).
- Exact I2C addresses and chip IDs for slots 0, 2, 3 (need blob strings or
  an ioctl trace on the real device; not done, phone untouched).
- Whether the DW9767 works with dw9768.c.
- SM6125 CPU class and softISP fps (no measurement; guess only).
- Venus firmware version on the device vs mainline `min_fw`.
- Web evidence is secondary (blogs, search snippets); the FOSDEM PDF could
  not be fetched.

## Flash LED (#253), first phone test 2026-12-20

Kernel branch `flash-253b` (off `bt-331`; patches 0190-0192, from the older
`flash-253`). Test image `p253b-adbkey` (p1222f's boot.img with this kernel,
`LEDS_CLASS_FLASH=y`, `LEDS_QCOM_FLASH=y`), logs `~/doha/mainline/logs/p253b/`.

- The PMI632 flash module reports subtype **0x5**, which `leds-qcom-flash`
  refused ("not yet supported"). Patch 0191 maps it to the PMI8998 register
  layout with two channels (what the downstream PMI632 driver does). With
  it the probe succeeds and `/sys/class/leds/white:flash` appears.
- Torch at `brightness=1` (the lowest level): module enable 0x80 and channel
  enable 0x03 are set, but ITARGET (0xd343) stays 0, i.e. no current. Mean
  luma of the rear camera preview (Aperture screencap) off/on/off: 95.52 /
  95.56 / 95.53, no change. The test is **inconclusive**: level 1 of 255 of
  500 mA is below one current step. Next: a few levels higher (needs the
  owner's OK, the test plan said lowest only), watching ITARGET.
- A test image with another kernel needs the camera modules of that build:
  `doha-camera` refuses modules with another build ID. For a `fastboot boot`
  test, push `$KOUT/doha-camera-modules` to `/data/local/tmp`, `chcon -R
  u:object_r:vendor_camera_module_file:s0`, bind-mount it over
  `/vendor/lib/modules/doha-camera`, and `start vendor.doha_camera`.
- Capture without the owner: Aperture (`am start -a
  android.media.action.STILL_IMAGE_CAMERA`), `screencap`, mean luma of the
  preview area (ImageMagick, `-alpha off`).

Second phone test 2026-12-20 (`~/doha/mainline/logs/p253c/`, torch levels
13/26/64 of 255): ITARGET (0xd343/0xd344) = 0x01/0x04/0x0b, module enable
0xd346 = 0x80, channel enable 0xd34c = 0x03; so level 1 was below one
current step. Preview luma off/on/off only moves +0.1/+0.23/+0.55 (scene
mean ~68.6), no clear light yet at 25% of max. Read the registers from
`/sys/kernel/debug/regmap/0-03/registers` (mount debugfs first). Comment
#253 issuecomment-11913.

Third phone test 2026-12-20 (`~/doha/mainline/logs/p253d/`, run p253d,
#253 comment 11949): the owner watched the torch light **white** at
brightness 26 and 64 (of 255), 3 s each, `flash_fault` 0. The
camera-luma test above was too insensitive to see it. **Torch is
verified by eye.**

Not verified:
- **Strobe/flash mode is untested.** Don't rely on it until checked.
- The thermal thresholds (0x56-0x58), TORCH_CLAMP (0xea), IRESOLUTION and
  the OTST derating currents come from the PMI8998 register map that
  patch 0191 reuses. They are not verified on the PMI632: only
  0x43/0x44/0x46/0x4c (ITARGET, module enable, channel enable) are
  confirmed by register dumps.
- The DT limits (torch 500 mA, flash 1000 mA, 1.28 s) in 0192 are
  conservative choices, not read from a source file we can cite.

## C4: rear main camera S5KGM1, driver and device tree (#347, 2026-12-21)

Step 3 of #347: the driver, written from the layer-2 description
(`docs/clean-room/camera-raw-rear.md`) and its tables, on the model of the
front camera's. Built; first phone test below ("First phone test"). Kernel branch
`rear-cam-347` (off `qg-302`), patches 0195-0199:

| Patch | What |
|---|---|
| 0195 | binding `samsung,s5kgm1` (the S5K2X5's, renamed) |
| 0196 | `s5kgm1-regs.h`: init (639 writes) and 4000x3000 mode (342) tables, **PRIVATE** like 0158 (`docs/PUBLIC-SYNC.md`); the OTP write 0x0a02 is left out, the 3000 us wait after the soft reset (0x6010) kept |
| 0197 | `s5kgm1.c` (`CONFIG_VIDEO_S5KGM1=m`): chip ID 0x08d1, one mode 4000x3000 RAW10 4 lanes, exposure, analogue gain, vblank, hblank, pixel rate, link frequency, test pattern, pixel array and crop rectangles |
| 0198 | `motorola-doha-camera.ko rear=1`: enables the rear sensor node and its CAMSS endpoint |
| 0199 | DT: sensor on `cci_i2c0` at 0x10, MCLK0 (gpio 34), reset gpio 48, CSIPHY 0; the shared supplies renamed |

Build: `ANDROID=1 KOUT=~/android/doha-mainline-kernel-out-347
mainline/build.sh config` then `kernel` (out dir copied from
`out-qg`, config made on the branch); no warnings with `W=1` in the new or
changed files, `checkpatch` clean apart from the MAINTAINERS note,
`dt_binding_check` of the binding clean, `dtbs_check` of the doha DTB
shows nothing about the camera nodes (only the known audio, APR and
dtbo-sink complaints). The `doha-dtschema:2026.9` image was gone and was
rebuilt as INTERCONNECT.md describes. `s5kgm1.ko` is in
`mainline/camera/modules.txt`, so the next Android image carries it too;
nothing loads it.

Decisions, and what they rest on:

- **Lanes**: `lane_assign` 0x4320 and lane mask 0x1f, the same as the
  front camera's: data on PHY lanes 0, 2, 3, 4, clock on lane 1. Mainline
  counts the data lanes without the clock lane, so the endpoint is the
  front one's: `data-lanes = <0 1 2 3>`, `clock-lanes = <7>` on CAMSS
  `port@0`, `<1 2 3 4>` on the sensor.
- **Rear camera off by default.** CAMSS waits for the sensors of all its
  enabled endpoints. With the rear node always on, a rear sensor that
  doesn't probe (or a missing `s5kgm1.ko`) would stop the working front
  camera. So the sensor and its CAMSS endpoint are `disabled`, and
  `motorola-doha-camera.ko rear=1` (load time only) enables both before
  the CCI and CAMSS. Without the parameter nothing changes for the front
  camera and the Android image.
- **Shared supplies**: the vendor DT gives the front and the rear sensor
  the same AVDD (gpio 49) and DVDD (gpio 45) switches, so
  `vreg_cam_front_avdd/dvdd` became `vreg_cam_avdd/dvdd` (regulator names
  `cam_avdd`, `cam_dvdd`) and both sensors use them; refcounting keeps
  them on while either sensor is powered.
- **Power sequence** as observed: reset asserted, AVDD, DVDD, VIO (L12A),
  reset released, MCLK0 24 MHz; off in reverse. Waits are the front
  driver's (longer than the stock ones). The stock sequence also switches
  the actuator supply (gpio 47) on first; the driver doesn't (see below).
- **Link frequency 600 MHz** (guess): the output PLL (24 MHz / 3 * 150 =
  1200 MHz) taken as the lane rate, the same reading as the front's 750 MHz.
  A 4000-pixel RAW10 line in 5024 pixel clocks at 482 MHz needs at least
  960 Mbit/s per lane, so 600 Mbit/s (applying 0x0312 as a divider) is too
  slow; 1200 Mbit/s is the only fit. CAMSS's settle count follows from it.
- **Pixel rate 482 MHz** (guess): 24 MHz / 6 * 241 / 8 * 4, giving
  30.0 fps with the mode's 5024 x 3196.
- **Bayer order GRBG** (guess, as the front sensor): the capture doesn't
  say. Test pattern 2 (colour bars) shows it.
- Exposure 8 .. VTS - 8 (default 1000 lines, our choice), analogue gain
  0x20 (1x, assumed) .. 0x200, VTS up to 0xffff, test pattern register
  0x0600 (CCS, as the front sensor). The stock per-frame block also writes
  four digital gains (0x020e..0x0215, 1x) under group hold; the driver
  doesn't.
- Pixel array 8032x6032 with the window 8000x6000 at (16, 16) (the mode's
  window in binned units, doubled; the far margins are assumed).
- `rotation = <270>`, `orientation = <1>`: stock mount angle 90, and
  libcamera's Android HAL reports 360 - rotation (patch 0173's reasoning).
- **DW9767 actuator left out**: its init and region tables were not
  captured (camera-raw-rear.md, Actuator). It sits on the same bus (7-bit
  0x0c); its supply is gpio 47. Fixed focus until then.

To check on the phone (in this order of risk):

1. Chip ID read: `cci` step. If it fails, try AVDD/DVDD with the AF supply
   (gpio 47) on as well, as the stock sequence does.
2. The front camera still works without `rear=1` (renamed regulators).
3. Frames arrive at all (link frequency/settle count, lanes); then the
   frame rate (pixel rate), stride of a 4000-pixel line (5000 bytes; the
   script takes the VFE's size image), Bayer order with test pattern 2,
   PN9 (4) for bit errors, gain 0x20 = 1x and linearity as in section 3.7.
4. Orientation on a lit picture.

Test commands (section 3.6, test unit, Android test image built from
`out-347` so that the modules' build ID matches; the image build itself is
the next step):

```
cd mainline/camera
KOUT=~/android/doha-mainline-kernel-out-347 ./camera-host.sh push
CAM=rear ./camera-host.sh load
CAM=rear ./camera-host.sh cci        # chip ID 0x08d1; enables the rear camera only
CAM=rear ./camera-host.sh camss
CAM=rear ./camera-host.sh setup      # csiphy0 -> csid0 -> ispif0 -> vfe0_rdi0, 4000x3000
CAM=rear ./camera-host.sh ctrl test_pattern=2
CAM=rear ./camera-host.sh capture 5
./camera-host.sh pull /tmp/rear --width 4000 --height 3000 --stride <bytesperline> --rotate 270
```

The Android image's `doha-camera` service loads the front camera's modules
at boot and holds CAMSS: set `persist.vendor.doha.camera 0` and reboot
before these steps. There is no `cam` binary in the image; through
libcamera (`cam -l`, `cam -c<id> --capture=5 --file=...`) the rear
camera needs `rear=1` in `doha-camera.sh`, a libcamera sensor helper and
a softISP tuning file for `s5kgm1`, like patch 0009 and `s5k2x5.yaml` of
the front camera: step 4 of #347.

### C4 first phone test (#347, 2026-12-21)

Image `p347a-t2400-enforcing-adbkey` (p302r's boot.img repacked with the
`out-347` `Image.gz` and DTB, timer 2400 s), test unit <test-unit>, one
boot plus one restart (`persist.vendor.doha.camera 0`). Logs, raw frames
and a 1/4-size preview: `~/doha/mainline/logs/p347a/` (a lit or dark room
scene: keep local). All **observed**, one unit.

| Step | Result |
|---|---|
| `cci` (`rear=1`) | chip ID **0x08d1** at the first try, without the AF supply (gpio 47) |
| `camss` | first try `no CAMSS media device`: see below; then OK |
| `setup`, `capture` | csiphy0 -> csid0 -> ispif0 -> vfe0_rdi0, 4000x3000, 5 frames of 15000000 bytes (5000 bytes per line), 29.95 fps, no SMMU fault, no kernel message |
| Test pattern 2 | 8 bars, white, yellow, cyan, green, magenta, red, blue, black, 500 pixels each, exact 0/1023 values: **GRBG confirmed** (blue at odd row/even column, red at even row/odd column) |
| Normal frame, defaults (exposure 1000, gain 0x20) | dark scene: black level 64, mean G 76.4, R 73.8, B 69.0, max 105 |
| Exposure 3100, gain 256 | mean G 377, R 312, B 189, median 287, 99% 726, none saturated: G > R > B, a plausible raw spectrum before white balance |
| Front camera after the regulator rename | no `rear=1`, fresh boot: chip ID 0x2185, `/dev/media0`, 5 frames of 7776000 bytes, 30.03 fps, mean G 72.9 R 70.7 B 67.7 (dark) |

**`camss` waited for the front sensor.** The front camera's CAMSS endpoint
is enabled whenever CAMSS is, so with only `s5kgm1` loaded CAMSS stayed
deferred (`devices_deferred`: "supplier 3-0010 not ready"; 3-0010 is the
front sensor, which `rear=1` enables too). Loading `s5k2x5.ko` made CAMSS
probe and both sensors answer. Kernel unchanged; `camera-phone.sh` now
loads `s5k2x5` in the rear run too. (An alternative for later: disable the
front sensor and endpoint on `rear=1`, so that a rear run needs no front driver.)

Open: the vblank minimum is 196 and the exposure maximum 3188, so the
sensor's own limits are as set; with the default exposure of 1000 one
5-frame run measured 24 fps for its last interval (the test pattern run
30), not understood, one sample. Orientation on a lit scene with
a known layout, PN9 bit errors, the real link frequency (600 MHz is
what the control reports; the pixel rate gave 29.95 fps), gain
linearity, and the actuator (fixed focus) are not tested. The
`ctrl` run with test pattern 4 was not done.

### C4 libcamera support for the rear camera (#347, step 4, 2026-12-21)

**Built, not tested on the phone.**

- libcamera patch `mainline/android/camera/patches/0037` (after 0036):
  sensor helper `s5kgm1` (black level 4096 = 64 at 10 bit, from the
  captures; gain `AnalogueGainLinear{1, 0, 0, 32}`: the driver's register
  0x0204 runs 0x20 = 1x to 0x200 = 16x, the 1/32 step is the front sensor's,
  not measured on this one; exposure margin 8, the driver's), sensor
  properties (unit cell 0.8 um, test patterns 0/2/3/4 as the front,
  delays 2 frames as the front, unmeasured), lens f/1.7 4.71 mm (vendor
  camera data), `s5kgm1.yaml` softISP tuning (as `s5k2x5.yaml`, with the same
  borrowed IMX708 colour matrix, so the colours are only plain) and
  `s5kgm1-nocolour.yaml`. The nocolour copy is needed: the HAL's
  `ipa-nocolour` directory replaces libcamera's whole search path, which is
  what the CPU ISP uses by default.
- `doha-camera.sh`: new property `persist.vendor.doha.camera.rear`
  (labelled like the other camera switches; default unset = front only,
  unchanged). With `1` (then reboot) it also loads `s5kgm1.ko`, passes
  `rear=1` to `motorola-doha-camera.ko` and waits for the rear sensor and
  its subdev. `s5k2x5.ko` is loaded in both cases, which CAMSS needs.
  Not the default: a rear sensor that fails to probe would hold CAMSS, and so
  the working front camera, back. Make it the default once the rear camera
  has worked through libcamera. `loader-test.sh` covers it on the PC.
- Image: `s5kgm1.ko` and the two tuning files are in the packages and in
  `container-build.sh`'s list.
- **Link frequency / pixel rate: no change.** The 482 MHz pixel rate at 10
  bit over 4 lanes is 1205 Mbit/s per lane, the control's 600 MHz is 1200:
  0.4 % apart, both derived (PLL 1200 MHz; the VFE input clocks of the
  capture, 266.88 + 265.44 MHz, are no pixel rate). Nothing checks the pair:
  CAMSS's `camss_get_link_freq` takes the LINK_FREQ control when there
  is one (the pixel rate is only the fallback, and would give 602.5 MHz), and
  libcamera's simple pipeline reads neither. So the kernel driver is
  unchanged, and the 30 fps (29.95 measured) stays tied to the 482 MHz.
- To test: `setprop persist.vendor.doha.camera.rear 1`, reboot; `cam -l`
  should list two cameras, then a capture of each; check the exposure and
  gain the AGC picks (gain 32 steps), the colour, the orientation, and that
  the front camera still works with the rear one loaded. Without it the
  front is as before. There is still no actuator (fixed focus).
- Build: kernel `~/android/doha-mainline-kernel-out-347a` (Android config, a
  reflink copy of `out-qg`; `config` + `kernel` took 30 s), image
  `~/doha/mainline/android/p347b-t2400-enforcing-adbkey` (timer 2400 s,
  `ADB_KEY`, enforcing). Checked in the product tree: both tuning files,
  `s5kgm1.ko`, and `libcamera.so` knows `s5kgm1`.

### C4 libcamera phone test (#347, p347b, 2026-12-21)

Image `p347b-t2400-enforcing-adbkey` on test unit <test-unit> (`test-boot.sh
run`, then `persist.vendor.doha.camera.rear 1` and `test-boot.sh restart`;
returned with `doha_return.sh`). Logs and a 1/4-size preview:
`~/doha/mainline/logs/p347b/` (room scene: keep local). **Observed**, one unit.

- **Front only (default)**: `cam -l` lists the front camera; 5+ frames, 2872x2160 ABGR.
- **`rear=1`**: `cam -l` lists two cameras (the order of the list changes
  between runs: select by name, `-c '/base/soc@0/cci@5c0c000/i2c-bus@0/camera@10'`
  is the rear). `s5kgm1 2-0010: chip ID 0x08d1` and `s5k2x5 3-0010: chip ID
  0x2185` at boot, CAMSS enabled, no CAMSS deferral, no SMMU fault from the
  camera (the only `arm-smmu` fault in dmesg is the display's `c600000.iommu`
  at 1.95 s). `dumpsys media.camera`: 2 devices (Back, Front).
- **Rear through `cam`**: 4000x3000 ABGR (48384000 bytes, stride 16128), 12
  frames. 30 fps for the first frames (30.40, 29.61, 30.13), then 5-10 fps: the
  CPU softISP at 12 MP cannot keep up (the front's 5.5 MP did 15-30 fps).
  The AGC ran: exposure 10423-11705 us, gain 32 (1x), the room lit by one lamp.
  Mean of a saved frame R 38.5, G 38.8, B 38.6 of 255: grey, as the tuning has
  no colour curve. Orientation not checked by me: the preview PNG is for the owner.
- **Front with the rear loaded**: 12 frames, 15 fps at 66.6 ms exposure and
  gain 16 (a dim room), 30 fps in the first frames. Still works.
- **`cam` caveat**: the image has no `cam`; the test used the old
  `camera-tools/libcamera/out` build (v0.8.0+79, before patch 0037). It has no
  `s5kgm1` helper (warnings "No static properties", "Failed to create camera
  sensor helper"), so the rear numbers above (gain, exposure) are from a
  fallback. It also has no signed IPA, so it used a stale hard-coded path (its
  `/data/local/tmp/libcamera` IPA was empty: no softISP for the first `cam -l`,
  then the `out/` one). The image's own libcamera could not be used with this `cam`
  (symbol mismatch).
- **Android path (the image's libcamera, with patch 0037)**: starting the
  camera intent opened Aperture on camera 0 = rear
  (`org.lineageos.aperture`, "Device 0 is open"). The HAL picked
  `/vendor/etc/libcamera/ipa-nocolour/softisp/s5kgm1.yaml`, configured 2
  streams from 3992x3000 (NV12), input `4000x3000-GRBG-10-CSI2P stride 5000`,
  `Debayer processed 30 frames in 1295288us, 43176 us/frame` (23 fps, CPU).
  No "sensor helper" warning for the HAL. Logged errors: `Camera ... not
  described in the HAL configuration file` for both cameras (as the front
  before) and the AWB `colourGains` warning.
- Not tested: orientation, colour, gain linearity, long exposure, the real
  gain step (1/32 is the front's), photo capture and video on the rear.

#### C4 rear photo and video (p347c, 2026-12-21)

Image `p253k-t2400-enforcing-adbkey`, test unit <test-unit>, `rear=1`, setup
wizard skipped (`device_provisioned 1`, `user_setup_complete 1`, and
`pm disable-user org.lineageos.setupwizard`). Logs and 1/4-size copies:
`~/doha/mainline/logs/p347c/` (room scene: keep local). **Observed**, one unit.
Aperture driven by `am start -a android.media.action.STILL_IMAGE_CAMERA` and taps.

- **Photo works on the rear**: the intent opens camera id 1 first (HAL log
  `Input 4000x3000-GRBG-10-CSI2P`, 44 ms/frame debayer). Shutter tap to JPEG
  in /sdcard/DCIM/Camera: ~0.5 s. JPEG 2000x1500 (Aperture's choice from the
  offered 3992x3000 ... 320x240), 1.3 MB, EXIF `manufacturer=libcamera`.
  The flip button gave id 0: 2872x2160 (the front sensor, 24 ms/frame), 2.0 MB.
- **Video works**: 1920x1080 H.264 through the hardware `c2.v4l2.avc.encoder`
  (Codec2) plus the AAC encoder, ~5.5 s, 7.3 MB, 106 frames = **19.4 fps**
  (CPU softISP bound at 12 MP; the 30 fps request is not met). Start tap to
  stop tap 6.1 s. No camera, Codec2 or OMX error in logcat.
- **Facing labels are right; only the camera ids change between boots**
  (checked from the logs after the run). p347c `dumpsys-cam.txt`:
  libcamera/0 = `Facing: Front`, no flash, pixel array 5776x4336 (S5K2X5);
  libcamera/1 = `Facing: Back`, flash, 8032x6032 (S5KGM1). In p253k the order
  was the other way round. The labels come from the DT `orientation`
  (front 0 in patch 0161, back 1 in patch 0199). The HAL's `cameraAdded()`
  hands out the next free id in the order libcamera adds the cameras, which
  is not fixed. The torch follows the facing (patch 0038 gates on
  `CAMERA_FACING_BACK`), so it is always on the S5KGM1. Apps see the facing,
  so they're fine; only tests or scripts that hard-code "id 0 = rear" break.
  A possible fix: give stable ids in the HAL (back first, or sort by sensor
  path). Low priority.
- dmesg: no SMMU or CAMSS error (only a SELinux "could not stat genpd devlink"
  line); no avc denial in logcat or dmesg.
- Returned with `doha_return.sh p347c-done`: LineageOS 24.0 up, no SIM, data
  off, no MOBILE network, only a link-local rmnet address.

## Torch through the camera HAL (#253), 2026-12-20

Approach: libcamera patch 0038 (the stock Android path, no new HAL): the rear
camera reports `FLASH_INFO_AVAILABLE` when `/sys/class/leds/white:flash` is
writable, and the module's `set_torch_mode` writes brightness 26 (of 255, the
level seen lit) or 0 there. The provider also writes 0 at start, so a crash
doesn't leave it on. Strobe/flash mode is never used. Rights: kernel built-in
`LEDS_QCOM_FLASH` (config-doha.fragment), ueventd gives the node to
`cameraserver` (the provider's uid), SELinux labels the LED's device
directory `sysfs_leds` and lets `hal_camera_default` write it.

**The QS tile still can't work**: the HAL exposes only the front camera
(S5K2X5, `Facing: Front`), and SystemUI's flashlight picks a camera with a
flash unit that faces back. So the patch gates on `CAMERA_FACING_BACK`; the
tile works once a rear camera is exposed: since #347 that is
`persist.vendor.doha.camera.rear 1` (default still 0; making it the default
is an open decision, so the tile needs rear=1 for now). Not pretending the front
camera has the LED.

Tested (run p253g, a test-only image that dropped the facing gate, logs
`~/doha/mainline/logs/p253g/`): `CameraManager.setTorchMode("0", ...)` from an
app_process program: LED node 26 for ~2.4 s, then 0; camera service logged
torch on/off; no avc denials. Without the ueventd rule the provider's
`access(W_OK)` failed (node was root 0644): p253f showed no flash unit.

Rebased on master after #347 (2026-12-21): the torch patch is now 0038, after
the S5KGM1 patch 0037 (both touch `camera_capabilities.cpp`; the series
applies to the pinned libcamera). Image `p253h-t2400-enforcing-adbkey` in
`~/doha/mainline/android/` (timer 2400 s, `ADB_KEY`, enforcing). Kernel:
branch `rear-cam-347` as is (it already holds the flash patches 0190-0192 as
0e41ed475/448342cf1/e03043ae2 and the rear camera 0195-0199; `flash-253b` is
off `bt-331` and is not needed), out dir
`~/android/doha-mainline-kernel-out-253h` (copy of 347a, reconfigured:
`LEDS_QCOM_FLASH=y`, `LEDS_CLASS_FLASH=y`, `VIDEO_S5KGM1=m`). The tile needs
`setprop persist.vendor.doha.camera.rear 1` and `test-boot.sh restart`;
making rear=1 the default is an open decision. Not yet tested on the phone.

### Torch p253h phone test (2026-12-21)

Image `p253h-t2400-enforcing-adbkey`, rear=1, logs `~/doha/mainline/logs/p253h/`.
**Observed**, one unit. The HAL side works, the QS tile does not appear:

- `dumpsys media.camera`: device 1 `Has a flash unit: true`, `Facing: Back`;
  `/sys/class/leds/white:flash/brightness` is `-rw-rw---- cameraserver
  cameraserver`. S5KGM1 probed (chip ID 0x08d1). No avc denial from the camera,
  the LED or SystemUI (only mediaprovider's `/data/local/tmp`).
- **No flashlight tile**: SystemUI's `FlashlightControllerImpl` sets
  `mHasFlashlight` from `PackageManager.FEATURE_CAMERA_FLASH` and never looks
  at the camera without it. `doha-camera-features.xml` declares only
  `camera.any`/`camera.front` (`pm list features`), so `dumpsys` shows
  `mCameraId=null`, and `cmd statusbar set-tiles ...flashlight...` drops the
  tile (`sysui_qs_tiles` reverts). So the tile needs `android.hardware.camera.flash`
  (and the back camera, `android.hardware.camera`) declared when rear=1. Not
  done in the image: the file is static and declaring a back camera with rear=0
  breaks CameraX (#239). Needs a rear-dependent feature file or rear=1 as default.
- The tile/torch was **not** toggled: I tried a bind-mounted features file
  plus `stop; start` of the framework, and the phone went to LineageOS
  recovery (cause not collected), so the run ended there. LineageOS needed
  `fastboot erase userdata` (mainline-formatted /data, zygote restart loop);
  doha_return.sh was not used. Mobile data check after boot: no SIM, no MOBILE
  network, no rmnet address.

### Torch: rear-dependent features file (p253i, 2026-12-21)

The tile needs `android.hardware.camera` and `android.hardware.camera.flash`
(p253h), but a declared back camera breaks CameraX with rear=0 (#239). So the
image ships two features files and `doha-camera.rc` picks one at boot:
`/vendor/etc/doha-camera/features-0.xml` (front only, same as the file in
`permissions/`) and `features-1.xml` (`doha-camera-features-rear.xml`: camera.any,
front, camera, flash; no autofocus, the sensor has no AF driver). An
`on post-fs-data` command does `mount none
/vendor/etc/doha-camera/features-${persist.vendor.doha.camera.rear:-0}.xml
/vendor/etc/permissions/doha-camera-features.xml bind`; init expands the
property when the command runs. SELinux: `allow init vendor_file:file mounton`
(vendor `init.te`; the stock policy only allows mounton on vendor_file dirs).

Why the order holds (system/core/rootdir/init.rc of the tree): `late-init`
triggers `post-fs-data` and later `zygote-start` as separate events, so zygote
starts only after the whole post-fs-data action list ran. Inside that list the
stock `load_persist_props` (line ~766, followed by a wait for
`ro.persistent_properties.ready`) comes before our command, because
`/vendor/etc/init/*.rc` is parsed after init.rc and same-trigger commands keep
parse order. Don't use `on load_persist_props_action`: it is a nested
`trigger`, queued behind `zygote-start`. A `on property:...rear=1` trigger would
also be queued behind it, a race with system_server's read of
`/vendor/etc/permissions` (SystemConfig reads it once at start).
Not yet tested on the phone: check `pm list features` shows camera.flash and
`dumpsys statusbar`/`cmd statusbar set-tiles` keeps the flashlight tile.

A framework restart (`stop; start`) falls into recovery through RescueParty
(p253h) unless `setprop persist.sys.disable_rescue true` is set first. A reboot
is the plain way to apply a features change, since the mount is done in init.

#### p253i phone test (2026-12-21): features mount denied by SELinux

Image `p253i-t2400-enforcing-adbkey`, logs `~/doha/mainline/logs/p253i/`.
**Observed**, one unit, rear=0 only: the bind mount never happened.
`pm list features` shows camera.any and camera.front (same as the static file,
so rear=0 is fine), but `doha-camera.rc`'s mount failed at boot:
`Command 'mount none /vendor/etc/doha-camera/features-0.xml ...
doha-camera-features.xml bind' ... failed: mount() failed: Permission denied`,
`avc: denied { mounton } for comm="init" path="/vendor/etc/permissions/doha-camera-features.xml"
scontext=u:r:init:s0 tcontext=u:object_r:vendor_configs_file:s0 tclass=file`.
The file's type is `vendor_configs_file`, not `vendor_file`, so the rule in
`sepolicy/vendor/init.te` (`allow init vendor_file:file mounton`) is the wrong
type. Fix: `allow init vendor_configs_file:file mounton;`. rear=1, the tile
and the LED toggle were not run (the mount can't work without the fix).
Phone returned to LineageOS with `doha_return.sh`; no SIM, no MOBILE network,
no rmnet address.

#### p253j phone test (2026-12-21): mount works, tile still does not toggle the LED off

Image `p253j-t2400-enforcing-adbkey` (init.te: `allow init vendor_configs_file:file
mounton`; no neverallow), logs `~/doha/mainline/logs/p253j/`. **Observed**, one unit:

- rear=0: bind mount present (`mount` lists `doha-camera-features.xml`, erofs),
  `pm list features` camera.any + camera.front only, no init mounton failure, no avc.
- rear=1 (`setprop persist.vendor.doha.camera.rear 1`, `test-boot.sh restart`): mount
  OK, `pm list features` has camera.any, camera.front, **camera.flash** but not
  `android.hardware.camera` (cause not checked; the tile needs only camera.flash).
  `dumpsys media.camera`: device 1 `Facing: Back`, `Has a flash unit: true`. No avc.
- The flashlight tile **appears** in quick settings (with the setup wizard disabled as in
  ANDROID-USERSPACE.md section on the GPU frame times). Tapping it lights the LED
  (`white:flash/brightness` 26, camera service logs `Torch for camera id 1 turned on for
  client PID 1145`), but every further tap logs "turned on" again and the LED stays at 26:
  the tile never switches it off. `dumpsys activity service SystemUIService` shows
  `mCameraId=null mFlashlightEnabled=false mTorchAvailable=false` even though SystemUI
  set the torch, so SystemUI gets no `onTorchModeChanged` (or its camera-id lookup
  fails) and believes the torch is off. Not understood yet; I wrote 0 to the LED node
  by hand (it never stayed on more than ~1 min, the 3 s limit was missed). Open: why the
  torch callback does not reach SystemUI (check CameraService torch status
  notification, `FlashlightControllerImpl.getCameraId` with the S5KGM1 logical-camera
  rule).
- Phone returned to LineageOS 24.0 with `doha_return.sh p253j-done`; no SIM, no MOBILE
  network, no rmnet address.

#### Torch: causes of p253j and the fix (p253k, 2026-12-21)

Found in the source, not yet tested on the phone:

- **The tile only ever turns the torch on**: the HAL never reported the torch
  status. `hal_set_torch_mode` (patch 0038) wrote the LED but did not call
  `torch_mode_status_change`, which `camera_common.h` requires ("the framework
  calling set_torch_mode() successfully must trigger TORCH_MODE_STATUS_AVAILABLE_OFF
  or TORCH_MODE_STATUS_AVAILABLE_ON callback"). The camera service keeps
  `mTorchStatusMap` only from that callback (`CameraService::onTorchStatusChangedLocked`;
  it starts at `AVAILABLE_OFF` when the device is added), so SystemUI only ever got
  `onTorchModeChanged(1, false)`. The tile on LineageOS 24 does not use
  `FlashlightControllerImpl` (whence its idle `mCameraId=null` in the dump) but
  `flashlight/data/repository/FlashlightRepository.kt`: `setEnabled` calls
  `setTorchMode` only if `enabled != currentState.enabled`, and its state stays
  "off", so every tap asks for "on". Fix: patch 0038 keeps the provider's callbacks
  from `set_callbacks` and reports `AVAILABLE_ON`/`AVAILABLE_OFF` after each
  successful LED write (the provider's `sTorchModeStatusChange` passes it on to
  `ICameraProviderCallback::torchModeStatusChange`).
- **No `android.hardware.camera` with rear=1**: the logcat of p253j says
  `SystemConfig: Skipping feature addition for compile-time disabled feature:
  android.hardware.camera`. Soong (`build/soong/systemfeatures/system_features.go`,
  `uniquePossibleFeatureXmlPaths`) compiles the `<unavailable-feature>` entries of
  every PRODUCT_COPY_FILES xml in `*/etc/permissions` into `RoSystemFeatures`
  (`FEATURE_CAMERA: return false`), so the static front-only file disabled the
  feature at build time and no bind mount can bring it back. Fix:
  `doha-camera-features.xml` in `permissions/` is now a `prebuilt_etc` module
  (`rootdir/camera/Android.bp`), which that scan does not read; same content, and
  `features-0.xml` still removes the feature at run time with rear=0.

Image `p253k-t2400-enforcing-adbkey` (same kernel and env as p253j). Phone test:
rear=1: `pm list features` has `android.hardware.camera` and `camera.flash`;
tile tap on then off (`dumpsys media.camera` torch events "on" then "off", LED
26 then 0, tile state follows); with rear=0 `android.hardware.camera` stays
absent and CameraX (#239) still starts.

#### p253k phone test (2026-12-21): the tile switches the torch on and off

Image `p253k-t2400-enforcing-adbkey`, test unit <test-unit>, logs
`~/doha/mainline/logs/p253k/`. **Observed**, one unit (FPC/Tianma variant;
other units not tested). Setup wizard skipped as in p253j; the tile was added
with `cmd statusbar set-tiles flashlight,wifi,...` (writing `sysui_qs_tiles`
alone did not show it) and tapped with `input tap` on its position.

- **rear=0**: `pm list features` has camera.any and camera.front only (no
  `android.hardware.camera`). Aperture starts, `Device 0 is open` (Front), no CameraX
  error or exception in the logcat.
- **rear=1** (`test-boot.sh restart`): `pm list features` now has
  `android.hardware.camera`, `.any`, `.flash`, `.front`: the `prebuilt_etc` move works.
  `dumpsys media.camera` (once the provider is up, ~35 s after boot: before that it
  lists 0 devices): device 0 `Facing: Back`, `Has a flash unit: true`; device 1 Front.
- **Tile, 2 rounds**: tap on -> `white:flash/brightness` 26, tile `checked=true`;
  tap off (1 s later) -> 0, tile `checked=false`. Camera service: `Torch for camera
  id 0 turned on/off/on/off for client PID 1122`. The off tap was needed only once per
  round; no manual write to the LED. No avc (logcat and dmesg), no ANR/hang/provider
  death. The p253j bug (never off) is fixed by the status callback.
- Not seen: `FlashlightControllerImpl`'s dump still says `mCameraId=null` (the tile
  uses the FlashlightRepository, as noted above).
- Returned with `doha_return.sh p253k-done`; LineageOS 24.0 up, no SIM, no MOBILE
  network, no rmnet address except a link-local fe80.
