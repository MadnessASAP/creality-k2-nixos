# Experimental F021 Kalico MCU port

See [the stock MCU interconnect and evidence](interconnect.md). This is a
separate F021 bring-up path; it does not change the NixOS service or seed.

| Component | What is implemented |
| --- | --- |
| [GD32 firmware patches](patches) | GD32F303RET6 main and GD32F303CBT6 nozzle targets, 120 MHz clock, 230400-baud host USART on PA2/PA3, separate flash/RAM sizes, applications linked at the stock 0x08003000. They reuse the STM32F1 peripheral implementation and keep SWD available. |
| [App packer](firmware/pack.py) | Verified stock-format in-place header writing: main is CRC-16/XMODEM (0x1021), nozzle is non-reflected 0x8005 (init 0), both use a 32-bit length. Verified against the two stock binaries in the F021 OTA. |
| [Servo add-on](host/k2_servo.py) | Explicit wake/addressing, protection queries, optional explicit fault clear, and native G28 wrapped with read-back stall mode and protected-mode restoration. The main servo bus is ttyS5. E uses the bounded PB10/PB11 nozzle-side UART patch. |
| [Diagnostics](diagnostics.cfg) | Native two-MCU CS1237 raw acquisition, LIS2DW and thermistor inputs; no host-configured motion or heat outputs. |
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
5. **CFS is still out of scope for this pass.** Disconnect it for first
   motion. It shares ttyS5 with X/Y and will need a CFS protocol layer
   that uses the same serial owner. There is also no custom bottom-Z
   alignment routine in this config.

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
