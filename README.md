# RenkuOS touchpad, speaker and brightness key patches for the Dell Chromebook 3110

한국어 버전은 [`README.ko.md`](README.ko.md) 참고 / For Korean, see [`README.ko.md`](README.ko.md).

The touchpad and the speaker of the Dell Chromebook 3110 (board `cret`, Intel
Jasper Lake) do not work in [RenkuOS](https://github.com/RenkuOS/Source). These
patches make them work, and `build-iso.sh` builds a USB image that has them, for installing
RenkuOS on the Chromebook.

## Make a USB stick

On macOS or Linux, with Docker running and about 10 GB of free disk space:

```sh
./build-iso.sh --usb /dev/diskN
```

This builds the image and then writes it to the stick. **Everything on the stick
is erased**; the script only accepts a whole external disk, shows it, and asks
you to type its name before it writes. Find the name with `diskutil list
external` (macOS) or `lsblk` (Linux).

The first build downloads the RenkuOS toolchain, source and packages. It took 40
minutes on an Apple silicon Mac. Later builds reuse what is there.

| Command | What it does |
|---|---|
| `./build-iso.sh` | only builds `RenkuOS-x86_64-chromebook-3110.iso` |
| `./build-iso.sh --iso FILE --usb /dev/diskN` | only writes an image that is already built |
| `RENKU_REF=main ./build-iso.sh` | builds the newest RenkuOS source instead of the tested commit |

`docker volume rm renkuos-chromebook-3110` frees the space the build used.

## Install

The Chromebook must be able to boot other systems from USB, which means a full
UEFI firmware, such as the one from [MrChromebox](https://docs.mrchromebox.tech/).
Boot from the stick, choose to install, and pick the internal disk. This erases
Chrome OS.

A later system update replaces the patched drivers with those of the update.
Until the patches are part of RenkuOS, the touchpad and the speaker stop
working then.

## The patches

| Patch | What was wrong |
|---|---|
| `0001` pch_i2c | The Jasper Lake I2C controllers were never released from reset. |
| `0002` i2c_hid | All Goodix devices were skipped, also the touchpads that speak HID over I2C. |
| `0003` i2c_elan | An infinite timeout overflowed, so the Elan touchpad was never read. |
| `0004` i2c_elan | The touchpad was read every 8 ms instead of when it had a report, and the pointer jumped. |
| `0005` sof | The speaker is behind the audio DSP, which had no driver ("could not find the mixer"). |
| `0006` ps2, intel_extreme | The brightness keys were dropped, and the GPU, listed as a desktop part, offered no backlight control. |
| `0007` i2c_elan | The physical pad width was never set, so movement_maker used a Synaptics scale that distorted the axes and jumped the pointer in steps. |
| `0008` sof | On a mixer switch (e.g. `renku-usbdac` routes audio to a USB DAC and back), the speaker stayed silent: TRIGGER_STOP left SSP1 bound to the just-stopped stream and the next `STREAM_TRIG_START` was rejected with -16 (EBUSY) then -22 (EINVAL) forever. Pair PCM_FREE with DAI_CONFIG(HW_FREE) on every `B_MULTI_BUFFER_FORCE_STOP` (the path `media_server` actually takes), send the full SSP body so the firmware accepts it, send HW_FREE before PCM_FREE (the firmware wants SSP1 released from PREPARED, not ACTIVE), keep the DMA buffer area mapped so `media_addon_server` does not fault, re-bind the DAI from `sof_pcm_open()` on the next start, and let `buffer_exchange` recover when stop has cleared `pcm_params_sent`. |

The 3110 comes with an Elan or a Goodix touchpad. The Elan one (`ELAN0000`) was
tested on a real machine. The Goodix one (`GDIX0000`, patch `0002`) was not.

The speaker plays through the DSP's firmware, which the build downloads:
`community/sof-jsl.ri` of
[sof-bin 2026.09.2](https://github.com/thesofproject/sof-bin/releases/tag/v2026.09.2),
checked against a SHA-256 in `build-iso.sh` and shipped unmodified with its
licence, `LICENCE.Intel`. The headphone jack and the microphones do not work
yet.

## AI disclosure

Parts of these patches were developed with the assistance of AI coding tools
(Anthropic's Claude).

## License

MIT, see [`LICENSE`](LICENSE).
