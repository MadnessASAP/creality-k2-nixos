# Experimental F021 Kalico MCU port

See [the stock MCU interconnect and evidence](interconnect.md). This is a
separate F021 bring-up path; it does not change the NixOS service or seed.

| Component | What is implemented |
| --- | --- |
| [GD32 firmware patches](patches) | GD32F303RET6 main and GD32F303CBT6 nozzle targets, 120 MHz clock, 230400-baud host USART on PA2/PA3, separate flash/RAM sizes, applications linked at the stock 0x08003000. They reuse the STM32F1 peripheral implementation and keep SWD available. |
| [App packer](firmware/pack.py) | Verified stock-format in-place header writing: main is CRC-16/XMODEM (0x1021), nozzle is non-reflected 0x8005 (init 0), both use a 32-bit length. Verified against the two stock binaries in the F021 OTA. |
| [Servo add-on](host/k2_servo.py) | Explicit wake/addressing, protection queries, optional explicit fault clear, and native G28 wrapped with read-back stall mode and protected-mode restoration. The main servo bus is ttyS5. E uses the bounded PB10/PB11 nozzle-side UART patch. |
| [Diagnostics](diagnostics.cfg) | Native two-MCU CS1237 raw acquisition, LIS2DW and thermistor inputs; no host-configured motion or heat outputs. |
| [CFS candidate](printer-cfs.cfg) | Optional, one stock box with slots A–D on the same serialized ttyS5 connection as X/Y. Sensor, cutter, chute, load/rewind, purge and tool changes; actuation disabled until locally commissioned. |
| [Printer candidate](printer.cfg) | Native CoreXY, Z TMC2208, CS1237 load-cell probe, heater/fans, filament sensor and mesh. Only the closed-loop servo path needs the board-specific host add-on for this candidate. |

**Validated offline:** both GD32 targets build and link with the expected
vectors, stack sizes and host UART reservations; only the nozzle's
dictionary exposes its servo bridge. The native dictionaries are accepted
by the Kalico host, and the packer matches both factory CRCs. This does
not establish GD32 startup, ADC accuracy, transceiver turnaround, actual
stall polarity, nozzle trigger latency, heater safety, or a full print.

## Build and check

Use a checkout that contains upstream Kalico
`d13618c659f49b1a9235c80a5b16fc4cc6967952`. With an ARM GNU toolchain,
newlib, host C compiler, and Kalico Python dependencies:

```sh
bash build-native.sh /path/to/kalico /absolute/path/to/venv/bin/python ./k2-build
bash smoke-native.sh ./k2-build /absolute/path/to/venv/bin/python
```

The build script creates a new directory with an isolated patched host
and `main/out`, `nozzle/out` artifacts. It does not mutate the input
checkout or write a serial device. The smoke test uses debugoutput and
checks missing commissioning data, verifies that a calibration-only include
still blocks G28 X before servo initialization, and rejects the wrong MCU
dictionary. `dictionary-test.config` and `smoke.sh` are for the unpatched
diagnostics compatibility check, not the commissioned printer profile.

`firmware/pack.py verify main|nozzle IMAGE` inspects a stock or candidate
app. The `pack` subcommand requires an explicit three-digit metadata
version and rejects cross-target images, missing linker placeholders
and existing output files. It does not pick an install version or
operate an updater. The exact K2 version-selection and bootloader
handoff still need physical verification; do not infer either from
the previously tested Linux OTA rollback.

## What to prove on the bench

1. With actuator supplies isolated and a per-board recovery path, prove both
   UARTs cold-boot reliably and check heater/enable reset levels. Run
   `diagnostics.cfg` to verify settled thermistor readings, CS1237 samples,
   and accelerometer identity. Confirm the assumed 8 MHz reference and
   actual app/bootloader flow on each board.
2. Verify the toolboard's PB10/PB11 servo bus and transceiver turnaround.
   The bridge deliberately mirrors the vendor use of a UART with no
   explicit DE pin in software. It contains no CFS protocol, bootloader
   commands, motor flash writes, or persistent tuning changes.
3. Start from [commissioned-local.cfg.example](commissioned-local.cfg.example)
   and use real load-cell calibration only. The tracked profile owns
   `[k2_servo]`; remove that section from an older local include. With the
   axes disabled and clearance verified, `K_SERVO_INIT` explicitly wakes
   X/Y/E and verifies addresses and protection mode. `K_SERVO_STATUS` reads their faults.
   `K_SERVO_CLEAR_FAULTS` is explicit, only with drives disabled; it does
   not suppress latched faults automatically. G28 refuses motion without
   verified servo initialization, checks the relevant stall input before
   each axis, and restores mode 2 after each XY home, including failures.
   Confirm the real direction of both axes and the stall transitions under
   supervision. No automatic startup wake is installed.
4. Verify the nozzle-to-main native load-cell stop path before approaching
   the bed. After measuring force scale and orientation, use
   `LOAD_CELL_TEST_TAP TAPS=3 TIMEOUT=30` to check tap detection without
   commanding motion. It does not verify physical Z stopping distance.
   Set Z offset and validate heater inputs/outputs, fan polarity and PID
   separately. The included limits and provisional thermistor curves are
   not validated tuning. The host commissioning include does not replace
   hardware interlocks.
5. Use the plain `printer.cfg` for first motion, then commission the optional
   CFS profile below. Neither profile includes a custom bottom-Z alignment
   routine.

## Optional F021 CFS profile

The CFS does not need a different MCU build. Stage the GPLv3 host driver
from the pinned [K2 OpenKlipper checkout](https://github.com/grant0013/K2-OpenKlipper/tree/3ad2793c488885a20d40530ecd79365ebc21b066)
after running `build-native.sh`. The overlay installer extracts `k2_cfs.py`
from that checkout, applies the adapter in a staging directory, and copies
the two extras into the built Kalico host. Do not apply the CFS patch
directly to mainline Kalico:

```sh
bash install-cfs-overlay.sh /path/to/K2-OpenKlipper ./k2-build
bash smoke-cfs.sh ./k2-build /absolute/path/to/venv/bin/python
```

Use [printer-cfs.cfg](printer-cfs.cfg) as the top-level config. Keep real
probe calibration in `commissioned-local.cfg`; copy
[cfs-local.cfg.example](cfs-local.cfg.example) to `cfs-local.cfg` and set
the virtual-SD directory. The single serial owner in `k2_servo` arbitrates
both X/Y and CFS on `/dev/ttyS5` at 230400. Do not run the stock CFS
service or another serial client on that bus. The nozzle's E servo
continues to use its separate MCU UART bridge.

1. Leave CFS actuation disabled. After the normal servo checks, run
   `CFS_CONNECT` then `CFS_STATUS` and `CFS_CUTTER_SENSOR`. The CFS connect
   command checks address 1 and can explicitly discover/assign a cold
   unaddressed box after servo initialization. It will not boot a CFS from
   its loader. Verify slot, buffer, nozzle switch and cutter sensor states
   before any move.
2. Verify the F021's negative-X cutter travel, rear chute Y and brush
   clearance physically. Keep the standard bed area in the slicer.
   Set the measured service limits and cutter position in
   `cfs-local.cfg` before enabling actuation. The profile rejects cutter,
   purge and brush coordinates outside configured travel; this does not
   verify clearances. After homing and heating, verify the cutter with
   `CFS_CUTTER_CALIBRATE METHOD=SENSOR CONFIRM=1`, then run a supervised
   `CFS_CHANGE_SLOT SLOT=A CONFIRM=1` and A→B swap before trying a print.
   These operations require safe Z clearance (normally at least 5 mm).
3. For a virtual-SD print, home, heat and move to safe Z before
   `CFS_PRINT_START SLOT=A CONFIRM=1` (use the first tool's slot). This
   must run from print-start G-code before model extrusion. T0–T3 select
   A–D and invoke the CFS transaction while printing. Alternatively use
   `CFS_TOOLCHANGE SLOT=B` in the slicer's change hook, not both. Stock
   Creality start/end commands and the OpenKlipper touchscreen/slot macros
   are not installed. In particular, [OrcaSlicer 2.5.3's stock K2 0.4 mm preset](https://github.com/OrcaSlicer/OrcaSlicer/blob/v2.5.3/resources/profiles/Creality/machine/Creality%20K2%200.4%20nozzle.json)
   calls those stock macros, emits an initial T before its explicit M109,
   and adds its own tool-change travel. Don't use its scripts unmodified.
   Inspect a two-tool export with B first and C second: expect one
   `CFS_PRINT_START SLOT=B CONFIRM=1` after home/heat/safe Z and before
   the first T or model extrusion, then one change to C (`T2` or
   `CFS_TOOLCHANGE SLOT=C`). Use the full purge between different
   materials until transitions are proven.
4. Stop the print on a failed commissioning test. Once normal operation is
   proven, the profile's RESUME runs the pending CFS retry before native
   Kalico resumes. No background preloading, grab, or multi-box support is
   enabled. **Supervised prints only:** the inherited nozzle sensor does
   not pause on runout and CFS bus polling is disabled by default. Neither
   an empty spool nor a clog is guaranteed to stop the print. To commission
   runout handling separately, verify that an unexpected filament loss
   pauses, a deliberate cut/unload does not, and the sensor is re-enabled
   after a failed cut/unload. Do not qualify auto-refill or unattended
   resume on the strength of those checks. The offline smoke test also
   does not prove physical cutting, rewind, or purge.

The CFS protocol and high-level transaction are from the pinned
[K2 OpenKlipper CFS driver](https://github.com/grant0013/K2-OpenKlipper/blob/3ad2793c488885a20d40530ecd79365ebc21b066/klippy/extras/k2_cfs.py)
and its [protocol notes](https://github.com/grant0013/K2-OpenKlipper/blob/3ad2793c488885a20d40530ecd79365ebc21b066/docs/CFS-PROTOCOL.md).
Their attribution remains in the upstream source; the adapter and bus
are GPLv3, with license at [patches/COPYING.GPLv3](patches/COPYING.GPLv3).

The GPIO wake, frame format and stall policy were informed by
[K2 OpenKlipper's motor protocol notes](https://github.com/grant0013/K2-OpenKlipper/blob/3477388ee346a84d1a6d498bc494001eff6d3f67/docs/MOTOR-CONTROLLER.md).
The GD32/Kconfig/linker approach was adapted from
[NebulaOS-KE's GD32F303RET6 patch](https://github.com/NebulaOS-KE/NebulaOS-klipper-mcu/blob/4bf643861161eb2280434a698c787ea0d33cb59c/patches/0001-stm32-add-native-gd32f303-ke-support.patch)
for this Kalico revision, adding a distinct xB target and reserving the
full K2 metadata field. [Creality's host CRC tool](https://github.com/CrealityOfficial/K2_Series_Klipper/blob/bc0a52078ace1e4d82995e396b38457b9f441024/tool/host_crc16.c)
and the shipped main/nozzle pair establish the packing difference.
Kalico patches and the servo add-on are GPLv3; see
[the GPL copy](patches/COPYING.GPLv3). Original provenance for the
stock pin map remains in [the schematic](interconnect.md).
