# Experimental F021 mainline-Kalico MCU bring-up

**Not a drop-in replacement or a flash package.** Nothing in this directory
changes the NixOS seed, service, CI, or factory firmware. See the [reconstructed
schematic and evidence](interconnect.md) for the stock interconnect.

| Entry point | What it does | What remains |
| --- | --- | --- |
| `diagnostics.cfg` | Standalone two-MCU Kalico host configuration: native CS1237 raw acquisition, LIS2DW, three NTC inputs. No motors, heater outputs or probe motion. | Requires compatible and already booting Kalico MCU apps; firmware reset-time GPIO still has to be validated with actuator power isolated. |
| `printer.cfg` | Candidate native CoreXY, TMC2208 Z, CS1237 `[load_cell_probe]`, heater/fan control, filament switch, safe-Z-home and mesh. | Intentionally won't load unless `commissioned-local.cfg` exists. Native probe also refuses motion until actual force calibration. This file does not wake the servos or configure their stall mode. Not a print profile. |
| `dictionary-test.config` | Builds unmodified Kalico's STM32F103 compatibility target and real protocol dictionary with USART2 PA2/PA3 at 230400. | Deliberately a flash-base **test** build. Its clocks and flash map are not the stock K2's. Do not install that binary on either board. |

## Hardware gaps that actually need nonstandard support

- **MCU target and packaging.** Stock reports GD32F303xe / xb at 120 MHz; the
  tested Kalico revision has an STM32F103 target but no native GD32F303 board
  selection. The STM32 compatibility build is a useful compiler/protocol
  check, not proof of GD32 startup, ADC timing, UART or flash geometry.
  The stock F021 OTA selects apps built at **0x08003000**. That 12 KiB
  layout is not a menu option on this Kalico target. Don't use the default
  offset, assume generic Creality flash tooling, or assume reverting the
  Linux partition also reverts the MCUs. Establish a per-board recovery
  path and reset/output behaviour before any physical test. A minimal
  GD32 port or proven STM32 compatibility build with the right linker
  and boot integration is separate from this config.
- **X/Y closed-loop driver management.** Native step/dir is sufficient for
  pulses, not for board wake, address selection, protection telemetry, or
  entering/leaving stall mode. This needs a board-specific host module on
  ttyS5. [OpenKlipper's motor bus](https://github.com/grant0013/K2-OpenKlipper/blob/main/docs/MOTOR-CONTROLLER.md)
  is a reference; its GPIO wake sequencing/homing policy must be ported
  and checked on this stack. Treat PB11/PB12 as servo signals and verify
  mode and direction before XY home. This candidate follows the captured
  F021 mapping (X PB11, Y PB12); Jacob's inverse naming is not by itself
  evidence of a wiring fault.
- **Extruder servo management.** Native step/dir/enable is mapped, but the
  separate motor-management UART is behind the stock nozzle MCU. Stock
  `transparent_send` is absent from the mainline dictionary, so a Python-only
  transplant of the OEM adapter won't work. Use a small board-specific
  UART transport on the nozzle MCU, or a verified independent host
  adapter, plus the host driver. Probe and accelerometer do not require
  that bridge. Do not put the nozzle UART on the host ttyS5 bus.
- **CFS is out of scope for first motion.** It shares ttyS5 with X/Y;
  a future CFS module needs a single arbiter for that serial port, not a
  competing second reader. No CFS, proprietary PRTouch/accelerometer
  module, reset override, bottom-Z sweep, or stock init macro is loaded.

## Commissioning order, at the bench only

1. Prove logic-power-only transport and reset behaviour with independent
   heater/motor power isolated and a verified recovery method. Boot only
   a firmware image independently established for each physical board.
   Start with `diagnostics.cfg`; verify flat ambient readings, raw CS1237
   response and polarity, and accelerometer identity. A successful offline
   test, or even an Identify response, doesn't test the real peripherals.
2. Before enabling the candidate config, establish X/Y/E wake/protection
   paths and independent means to stop motion/heat. Measure
   `counts_per_gram`, unloaded `reference_tare_counts`, and
   `sensor_orientation` on the assembled toolhead. See
   [Kalico Load Cells](https://docs.kalico.gg/Load_Cell.html). Put real
   calibration and the verified motor configuration in a local-only
   `commissioned-local.cfg` beside `printer.cfg`. Never copy the test
   fixture. The include is a deliberate barrier against accidental use,
   not a hardware safety interlock.
3. With physical clearance and heat still isolated, verify both stall
   states and the native nozzle-to-main trigger-stop path before approaching
   the bed. Z is driven entirely by the main board; the nozzle board
   publishes the native contact trigger via Kalico's multi-MCU
   synchronization, not through the OEM PA15–PC7 wire. At first contact,
   use measured low-force limits and watch for latency/overshoot before
   enabling pullback analysis or increasing speeds. Calibrate real Z
   offset before printing.
4. Separately validate thermistor curves, heater and fan polarity,
   power/SSR control, fault handling and PID for your hardware. Candidate
   limits and power caps are not safety certification. Scope completed
   here is software startup only; no heater, motion, print, CFS or
   recovery result is claimed.

## Offline reproduction

Tested against Kalico `d13618c659f49b1a9235c80a5b16fc4cc6967952`. From an
environment with the Kalico Python dependencies, ARM cross-toolchain and
host C compiler installed:

```sh
sh smoke.sh /path/to/kalico /path/to/kalico-venv/bin/python
```

The script builds a dictionary and runs both host configurations with
Kalico's debugoutput backend; it checks that the uncommissioned printer
config fails closed. It uses temporary directories and sends no serial
commands. The dictionary validates command signatures and pin availability,
not actual pin modes, clock accuracy, heating or moves.
