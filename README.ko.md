# Dell Chromebook 3110용 RenkuOS 터치패드·스피커·밝기 키 패치

For English, see [`README.md`](README.md).

Dell Chromebook 3110(보드명 `cret`, Intel Jasper Lake)의 터치패드와 스피커는
[RenkuOS](https://github.com/RenkuOS/Source)에서 동작하지 않습니다. 이 패치를 적용하면
동작합니다. `build-iso.sh`는 패치가 들어간 설치용 USB 이미지를 만듭니다.

## USB 만들기

macOS나 Linux에서 Docker를 켜고, 디스크 여유 공간을 10GB 정도 확보한 뒤 실행합니다.

```sh
./build-iso.sh --usb /dev/diskN
```

이미지를 빌드한 다음 USB에 씁니다. **USB의 내용은 모두 지워집니다.** 스크립트는 외장 디스크
전체만 받아들이고, 쓰기 전에 디스크 정보를 보여준 뒤 이름을 직접 입력해야 진행합니다.
디스크 이름은 `diskutil list external`(macOS)이나 `lsblk`(Linux)로 확인하세요.

첫 빌드는 RenkuOS 툴체인과 소스, 패키지를 내려받습니다. Apple Silicon Mac에서 40분
걸렸습니다. 다음 빌드부터는 받아 둔 것을 다시 씁니다.

| 명령 | 하는 일 |
|---|---|
| `./build-iso.sh` | `RenkuOS-x86_64-chromebook-3110.iso`만 빌드 |
| `./build-iso.sh --iso 파일 --usb /dev/diskN` | 이미 만든 이미지를 USB에 쓰기만 함 |
| `RENKU_REF=main ./build-iso.sh` | 시험한 커밋 대신 최신 RenkuOS 소스로 빌드 |

`docker volume rm renkuos-chromebook-3110`을 실행하면 빌드가 쓴 공간을 비웁니다.

## 설치

Chromebook이 USB로 다른 운영체제를 부팅할 수 있어야 합니다. 즉
[MrChromebox](https://docs.mrchromebox.tech/) 같은 전체 UEFI 펌웨어가 필요합니다.
USB로 부팅해 설치를 고르고 내장 디스크를 선택하세요. Chrome OS는 지워집니다.

나중에 시스템을 업데이트하면 패치된 드라이버가 업데이트의 드라이버로 바뀝니다. 패치가
RenkuOS에 포함되기 전이라면 그때 터치패드와 스피커가 다시 동작하지 않습니다.

## 패치 내용

| 패치 | 문제 |
|---|---|
| `0001` pch_i2c | Jasper Lake I2C 컨트롤러의 리셋을 풀지 않았음 |
| `0002` i2c_hid | HID over I2C를 쓰는 터치패드까지 Goodix 장치를 모두 건너뛰었음 |
| `0003` i2c_elan | 무한 대기 시간이 오버플로해 Elan 터치패드를 한 번도 읽지 않았음 |
| `0004` i2c_elan | 데이터가 준비됐을 때가 아니라 8ms마다 읽어 커서가 튀었음 |
| `0005` sof | 스피커가 오디오 DSP 뒤에 있는데 DSP 드라이버가 없었음("could not find the mixer") |
| `0006` ps2, intel_extreme | 밝기 키 입력을 버렸고, GPU가 데스크톱용으로 분류돼 백라이트 조절을 제공하지 않았음 |
| `0007` i2c_elan | 패드의 물리적 가로 길이를 알려주지 않아 movement_maker가 Synaptics 스케일로 떨어졌고, 축 비율이 틀어지며 커서가 뚝뚝 끊겨 움직였음 |
| `0008` sof | 믹서 재연결 침묵 문제의 첫 시도 (실제로 잡은 것은 0010). PCM_FREE 는 보냈지만 DAI(SSP1) 를 풀지 않아 다음 `STREAM_TRIG_START` 가 -16(EBUSY) 후 영구적으로 -22(EINVAL) 로 거부됨. 이 패치는 `sof_pcm_close()` 에서 PCM_FREE 뒤에 DAI_CONFIG(HW_FREE) 를 함께 보냄 — full-teardown 경로에는 필요하지만, `media_server` 의 믹서 전환은 `sof_pcm_close()` 를 거치지 않아 0008 단독으로는 사용자에게 보이는 침묵이 사라지지 않음 |
| `0010` sof | 0008의 HW_FREE 는 `sof_pcm_close()` 경로에서만 발화했는데, `media_server` 는 믹서 전환 때 다른 경로를 탐 — `B_MULTI_BUFFER_FORCE_STOP` 은 `sof_pcm_stop()`(TRIGGER_STOP 만) 까지만 도달해서 SSP1 이 묶인 채로 남음. stop 을 새로운 `sof_pcm_hw_free()` 로 돌려 PCM_FREE 전에 DAI_CONFIG(HW_FREE) 를 보내고(펌웨어는 ACTIVE 가 아니라 PREPARED 상태의 SSP1 해제를 원함) DMA area 는 그대로 둬서 `media_addon_server` 가 깨지지 않게 함. 다음 시작 때 `sof_pcm_open()` 에서 DAI 를 다시 바인딩. HW_FREE 메시지에 빈 바디 대신 SSP 바디 전체를 실어 보냄(비어 있으면 -22 로 거절). stop 이 `pcm_params_sent` 를 끄는 지금 구조에서 `buffer_exchange` 가 그 플래그로 조기 리턴하지 않도록 수정 |

3110에는 Elan 또는 Goodix 터치패드가 들어 있습니다. Elan(`ELAN0000`)은 실제 기기에서
확인했습니다. Goodix(`GDIX0000`, 패치 `0002`)는 확인하지 못했습니다.

스피커는 DSP 펌웨어로 소리를 내며, 펌웨어는 빌드할 때 내려받습니다.
[sof-bin 2026.09.2](https://github.com/thesofproject/sof-bin/releases/tag/v2026.09.2)의
`community/sof-jsl.ri`를 `build-iso.sh`에 적힌 SHA-256으로 확인한 뒤, 수정 없이 라이선스
파일 `LICENCE.Intel`과 함께 넣습니다. 이어폰 단자와 마이크는 아직 동작하지 않습니다.

## AI 사용 고지

이 패치의 일부는 AI 코딩 도구(Anthropic의 Claude)의 도움을 받아 개발했습니다.

## 라이선스

MIT. [`LICENSE`](LICENSE)를 참고하세요.
