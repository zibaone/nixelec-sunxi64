# Verified status

This document separates what is **built/evaluated** from what is **measured on
the board**. An unchecked box is not a promise.

## In this repository

| Check | Command | Status |
|---|---|---|
| Toplevel evaluation | `nix eval .#nixosConfigurations.orangepizero3.config.system.build.toplevel.drvPath` | verified on 2026-10-25 |
| WiFi cache evaluation | `nix eval .#nixosConfigurations.orangepizero3-cache.config.system.build.toplevel.drvPath` | verified on 2026-10-29 |
| Eval + format | `nix flake check --system x86_64-linux` | verified on 2026-10-25 |
| CEC/add-on unit wiring | `nix build .#checks.x86_64-linux.kodi-cec-addons` | verified on 2026-10-25 |
| SD image build | `nix build .#packages.aarch64-linux.orangepizero3-sd-image` | built locally on 2026-10-24; U-Boot at offset 8 KiB verified |
| SD image boot | spare SD, cold boot on 2026-10-25 | nixelec layout (`FIRMWARE` + `NIXOS_SD`), U-Boot at 8 KiB, CEC `/dev/cec0`, WiFi, NTP, Kodi and 8080 validated |
| UWE5622 firmware | `nix build .#uwe5622-firmware` | verified on 2026-10-24 |
| Kernel/U-Boot/Kodi parity | `drvPath` comparison against the reference pins | verified on 2026-10-24 |
| PPU modes `module` / `builtin` | `nix build .#checks.x86_64-linux.prcm-ppu-loading` | verified on 2026-10-24 |
| Kodi restart policy | `nix build .#checks.x86_64-linux.kodi-restart-policy` + generated unit | verified on 2026-10-25 (`X-RestartIfChanged=false`) |
| Builtin kernel `CONFIG_SUN50I_H6_PRCM_PPU=y` | `nix build .#checks.aarch64-linux.prcm-ppu-builtin-config` | to run on an ARM runner |
| Driver `uwe5622` + `kernel.dev` in cache | `cache` job | pushed explicitly, same `drvPath` as the reference closure |

Parity was re-measured after pinning nixbian `038d3092` and nixpkgs `cd4ea8d5`.
That pin is one CI commit before `v0.4.0` and carries both sunxi audio patches
(DT `#sound-dai-cells` and AHUB PLL retune). The shared kernel is
`dsrz3rnrb4n6qz5bqp7qm09q1xqa5rc0-linux-7.0.14.drv`. The `v4l2request` pin is
`885d9a0b`.

## On the board (Orange Pi Zero 3)

| Check | Command / observation | Status |
|---|---|---|
| U-Boot boot | `U-Boot` banner on `ttyS0` | cold boot on the reference board uses the nixbian U-Boot from the SD. Warm reset validated on 2026-10-25 through the mainline SPI fallback; not replayed with this image alone |
| SPI fallback U-Boot | `flashcp` at offset 0 + readback `cmp` | written on the reference board on 2026-10-25 (nixbian v2025.04, sha256 `e40d4657…`); 8/8 warm resets and a cold boot returned with Kodi/WiFi up |
| CMD0 shutdown hook | warm reset + UART | tested on the reference board on 2026-10-25: negative, the BootROM still fell back to SPI (`Trying to boot from sunxi SPI`); hook disabled in the reference consumer |
| GPU | `/dev/dri/renderD128` present | present on the reference board (panfrost); not replayed with this image |
| HDMI audio | `cat /proc/asound/card*/pcm0p/info` -> `i2s-hifi` | validated on the reference board on 2026-10-24 with kernel `dsrz3rnrb` and this DTB; not replayed with this image. The wireplumber `ccu_helper_wait_for_lock` warning was analyzed as a benign second-open race on the single-stream HDMI codec |
| AHUB clock | 48 kHz playback not slowed down | validated on the reference board on 2026-10-24 (`audio-hub` 49.125 MHz, 0.055 % error); not replayed with this image |
| HDMI audio level | `wpctl get-volume @DEFAULT_AUDIO_SINK@` as the kiosk user | measured on the reference board on 2026-10-26: WirePlumber 0.5 creates sinks at `device.routes.default-sink-volume` = 0.064 linear (0.40 cubic, ≈ −24 dB) and Kodi does not raise the sink — its 100 % is the stream volume — so the kiosk played 24 dB low; `51-default-sink-volume` sets 1.0. Validated with a deployed generation the same day: `default-routes` removed, the HDMI sink comes back at 1.00 from this default and the state file is not recreated |
| WiFi | `wlan0` associated, stable RTT | validated with `nixelec.wifi` on 2026-10-25 (5 GHz, power save off, cold boot); not replayed with this image |
| WiFi regulatory DB | `/run/current-system/firmware/regulatory.db` uncompressed | validated on cold boot 2026-10-25: no `failed to load regulatory.db`; fix in `c0580bf` |
| mDNS stack | `resolvectl` shows `-mDNS`; only Avahi listens on 5353 | validated on cold boot 2026-10-25: no duplicate-stack warning; fix in `c0580bf` |
| CPU governor | `cat /sys/devices/system/cpu/cpufreq/policy0/scaling_governor` | validated on the reference board on 2026-10-27: `schedutil` (it read `ondemand` before) from the kiosk profile (module now in `nixelec-kiosk`); `cpu-governor` active, exit 0 |
| Hardware watchdog | `systemctl show -p RuntimeWatchdogUSec -p RebootWatchdogUSec` + `/sys/class/watchdog/watchdog0` | validated on the reference board on 2026-10-27: `15s`/`15s`, `state=active`, `timeleft=15`, 0 failed units, no reboot needed to arm it |
| VPU decode | `v4l2-ctl --list-devices` + 1080p playback | Kodi opened `CDVDVideoCodecDRMPRIME` on a 1080p sample; CPU measurement pending; not replayed with this image |
| Kodi web server | `0.0.0.0:8080`, HTTP Basic; 401 without auth, 200 with | validated on the reference board on 2026-10-24; not replayed with this image |
| Kodi UI sounds | `audiooutput.guisoundmode=0`, empty `lookandfeel.soundskin` | validated on the reference board on 2026-10-24; not replayed with this image |
| Estuary home menu | `addon_data/skin.estuary/settings.xml` + Kodi log | validated on the reference board on 2026-10-25: `music`, `weather`, `musicvideos`, `radio`, `pictures` and `games` hidden; feature in `3f69e84` |
| CEC cold boot / TV standby | `cec-ctl -S`, Kodi CEC settings | validated on the reference board on 2026-10-25 (`hdmi-cec-reprobe`, `standby_pc_on_tv_standby=36028`). The same workaround now lives in `nixelec-kiosk` (`nixelec.kiosk.cec`); hotplug recovery is opt-in and not replayed with this image |

## On the board (Transpeed 8K618-T)

Measured on the bench on 2026-11-06/07, kernel `7.0.14` with patches 0001-0004.

| Check | Command / observation | Status |
|---|---|---|
| Toplevel evaluation | `nix eval .#nixosConfigurations.transpeed-8k618-t.config.system.build.toplevel.drvPath` | verified 2026-11-06 |
| `sunxi-gmac` package | CI job `cache` (aarch64): built and pushed as `b18dppjjy…-sunxi-gmac-7.0.14` | verified 2026-11-06 |
| DTB (0002 + 0004) | `dtc -I dtb -O dts` on the built DTB | verified: `allwinner,sunxi-gmac`, `mdio@5030048`, `allwinner,syscfg-value`, `allwinner,no-crc-check` |
| Internal Ethernet, link | `cat /sys/class/net/eth0/speed`, `duplex` | **measured 2026-11-19: 100 Mbps full duplex** on the Transpeed *and* the H96. The earlier `10 Mbps only` / `LPA 0x4461` reading (2026-11-06) predates the AC300 PWM-clock patches (`sunxi-7.0-*`) |
| Internal Ethernet, traffic | `ping -s 1400` both ways, SSH, full-closure `deploy` | measured 2026-11-19: 4/4, 0 % loss with 1400-byte payloads on both boards, plus complete closures copied over SSH. The earlier `+N corrupted` RX payload predates the checksum fixes |
| Internal Ethernet, driver sanity | MAC internal loopback (`BASIC_CTL0 |= BIT(1)`) + `ping` on its own address | **3/3 received, checksums validated**: MAC, DMA, descriptors, ring and the driver RX path are sound. The defect is the AC300 PHY of this unit |
| USB dongle (SR9700) | `enu1`, DHCP, `ssh` | validated 2026-11-07: `192.168.1.23/24` via DHCP, default route, ping 3/3 from the PC, TCP/22 open, 10 MB in 13.09 s (≈ 6.4 Mbps) |
| WiFi (BCM4334) | `iw dev wlan0 scan` | **measured 2026-11-16** after `045ad20`: 2.4/5 GHz scan. The earlier panic ~1.5 s after the radio started (write to read-only memory, RCU stalls, `sunxi-wdt` reset) was measured **before `4219ece`** (firmware, NVRAM, `wireless-regdb`, stable `wlan0`, `brcmfmac-wcc`, `firmwareCompression = "none"`). |
| Toplevel after shared-layer evolutions | `nix eval --raw .#nixosConfigurations.transpeed-8k618-t.config.system.build.toplevel.drvPath` | verified 2026-11-08: evaluates in 3 s against the current nixelec family layer and nixbian metadata |
| HDMI / Kodi GBM | `/sys/class/drm/card0-HDMI-A-1/status`, EDID, `dmesg` HPD, Kodi UI on screen | **measured 2026-11-19**: `connected`, 256-byte EDID, `read_hpd result: 1`, `sun8i-dw-hdmi … v2.12a`, Kodi UI displayed on the TV (the first cable was faulty — the connector stayed `disconnected` with a 0-byte EDID, which is the signature of a dead link, not of a driver problem) |
| HDMI audio | `/proc/asound/cards`, `/proc/asound/card1/pcm0p/info`, `speaker-test -D hw:1,0` | **measured 2026-11-19** once the three AHUB nodes are enabled in the board DTS (`patches/kernel/sunxi-7.0-board-audio`): a second card `HDMI` appears, `pcm0p/info` reports `ahub_plat-i2s-hifi i2s-hifi-0`, `speaker-test -D hw:1,0` plays 5 s with no error and the TV emits the tone. The earlier "not available" reading predates that patch: the vendor machine driver (`ahub1_mach`) ships `disabled` in the Armbian series and only the OrangePi Zero dtsi turned it on |
| GPU (panfrost) | `/dev/dri/renderD128`, `dmesg \| grep -c panfrost` | **measured 2026-11-19** on the Transpeed: `renderD128` present, 9 `panfrost` lines. On the H96 our own board DTS left `gpu@1800000` `disabled`, so Kodi rendered with `llvmpipe` (4 threads at 75–88 %, load 4.7 on an idle box, CPU pinned at 1.008 GHz because DVFS is blacklisted); fixed with `&gpu { mali-supply = <&reg_dcdc1>; status = "okay"; }` (`d709f6b`) |
| IR receiver | `/sys/class/rc/rc0`, `ir-keytable -s rc0 -r` | **measured 2026-11-19**: 172 scancodes loaded at boot, protocol `nec`, remote keys reach Kodi on the Transpeed. The H96 needs `&ir { status = "okay"; }` in its board DTS (`3294883`) because `ir@7040000` is `disabled` in the SoC dtsi |
| Analog codec (H616) | `speaker-test -D hw:0,0` after a cold boot | **measured 2026-11-19**: every PCM write failed with `-EIO` — DAPM never powers the DAC because the mixer route switches are 0 at reset and `dapm_set_mixer_path_status()` reads them at bind. `amixer -c0 cset numid=5 on,on` restores playback immediately; `patches/kernel/0006-asoc-sun4i-codec-h616-analog-out-defaults.patch` programs the BSP defaults at probe, and a cold boot now reports `DAC Playback Switch = on,on` with the jack audible. Root cause and eliminated hypotheses: [`diagnostic-h616-codec-eio.md`](diagnostic-h616-codec-eio.md) |

## On the board (H96 Max H618)

The board (`.50`) is **reachable on 2026-11-16** (`eth0` DHCP
`192.168.1.50/24`, 100 Mb/s, SSH root). The hardware rows that are still not
measured are marked as such.

| Check | Command / observation | Status |
|---|---|---|
| Ethernet (`sunxi-gmac`) | `ip -br addr`; `ping`/SSH from the PC | measured 2026-11-16: `eth0 UP`, DHCP `192.168.1.50/24`, 100 Mb/s, ping 0 % loss, SSH root OK |
| Toplevel evaluation (eMMC) | `nix eval --raw .#nixosConfigurations.h96-max-h618-emmc.config.system.build.toplevel.drvPath` | verified 2026-11-16 |
| HavenOS kiosk evaluation | `nix eval --raw .#nixosConfigurations.h96-max-h618-edge-kodi.config.system.build.toplevel.drvPath` | verified 2026-11-16; eMMC root label `nixelec-h96` |
| AIC8800 kbuild hook | `nix derivation show` on the kernel | mesuré 2026-11-16 sur le noyau de famille : `3401-net-wireless-backport-aic8800-sdio` et `0001-…kbuild` présents ; le vieux `0006` n'y est plus. `.ko` non matérialisé |
| Noyau de famille (modèle B) | `nix eval --raw` + `nix derivation show` | un seul drv `vjqadd3w…-linux-7.0.14.drv` partagé par les trois kiosques H96/Transpeed/Zero3 ; **491 patches** = 476 Armbian + 9 locaux + 6 vendor ; `nixelec.kernelPackage` == `boot.kernelPackages.kernel` |
| eMMC cold boot | boot with HDMI | **not measured** |
| IR (`sunxi-ir`, overlay `ir@7040000`) | `ir-keytable -t` | **not measured**; the overlay path is only evaluated |
| Front panel (FD655, PH2/PH3, text `H96`) | screen read | measured 2026-11-15; **confirmed again 2026-11-19** with `pushPull = true` (the open-drain + internal pull-up no longer lights the panel with the family kernel, although `fd6xx` still exits 0 and the lines *are* requested). The boot service now writes `--push-pull` and the screen shows `H96` after an unattended boot. |
| WiFi AIC8800D80 | `iw dev wlan0 link` | **measured 2026-11-19**: `wlan0` associated on 5 GHz (SSID `Livebox-4FE0`, 5540 MHz, −27 dBm), `192.168.1.54/24`, `wpa-psk` + `havenos-secrets` active after `havenos provision` |
| HDMI / Kodi GBM | `/sys/class/drm/`, `dmesg`, `kodi-gbm` | **measured 2026-11-19**: the board DTS never enabled the display pipeline, so there was no DRM node at all and `kodi-gbm` restarted 102 times. With `&de`/`&hdmi` enabled and the connector declared (`d23e113`), a test DTB gives `card0`, `card0-HDMI-A-1`, `sun8i-dw-hdmi … v2.12a`, `kodi-gbm NRestarts=0`. Connector still `disconnected` — no screen plugged on this board yet. |

### H618 trust / secure-boot observations (H96 Max H618, 2026-12-05)

Read-only observations on the H96 Max H618 kiosk (LAN address omitted, NixOS
`26.05.20261020.cd4ea8d`, kernel `7.0.14`). This is **not** the Zero3 reference
board: SoC-level facts transfer, board-specific boot-chain facts do not.

| Check | Observation | Status |
|---|---|---|
| SoC / board | `allwinner,sun50i-h618`; model `H96 Max H618` | measured 2026-12-05 |
| U-Boot | `/proc/device-tree/chosen/u-boot,version` = `2025.04` | measured 2026-12-05 |
| PSCI | `PSCIv1.1`, SMC Calling Convention `v1.5`, DT method `smc` | measured; BL31/TF-A provider **not identified** |
| TEE | `CONFIG_TEE=y`, `CONFIG_OPTEE=m`; no `/dev/tee0`, empty `/sys/class/tee`, no `optee` module in the closure | OP-TEE **not active** |
| TPM | no `/dev/tpm*`, no `/sys/class/tpm` | absent |
| EFI | no `/sys/firmware/efi` | absent |
| Lockdown LSM | `CONFIG_SECURITY_LOCKDOWN_LSM` not set | absent |
| dm-verity | `CONFIG_DM_VERITY` not set; `/` is ext4 `rw` on `mmcblk1p2` | absent |
| IMA | `CONFIG_IMA` not set | absent |
| SID / ROTPK | `sunxi-sid0` exposes only `cpu-speed-grade`, `thermal-sensor-calibration`, `ephy-calibration`; no ROTPK cell | secure eFuse not readable from Linux |
| TOC0 / ROTPK / eFuse | not measured | **Unknown** — requires FEL/UART on a spare board |

**Consequence**: on this image, B1 is **not** backed by dm-verity or IMA, and
`CONFIG_OPTEE=m` is only a config symbol: no TEE device exists and the module is
not shipped in the closure. Secure boot (TOC0, `ROTPK_HASH`, eFuse) remains
**Unknown** for H618. Do not promote H618 from these observations; they are
negative/read-only facts, not a secure-boot validation.

**Zero3 status (2026-12-05)**: not reachable. The former Zero3 LAN address now
answers as `aspire-a114` (x86_64), and the `orangepizero3-edge-kodi` roost alias
times out. No Zero3-specific measurement was made in this batch.

## Sources

- `nix-v4l2-request/docs/fenetrage-kodi-gbm.md`
- `nix-v4l2-request/docs/domaine-alimentation-gpu.md`
- `docs/affichage-facade.md` (front-panel wiring and screen measurements)
- raw reference-board logs kept outside this repository

These documents describe measurements made on the reference board. They are not
automatically valid for this extraction until they have been replayed with the
image produced here.
