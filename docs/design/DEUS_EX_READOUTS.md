# Deus Ex 계기판과 화면 대비 검사 (Heavy Industrial v2.0)

기본 패널은 360 × 690pt다. 320·360·380pt에서 한국어와 영어를 검사한다. 창 전체를 채우는 바탕은 두지 않는다. 표시부의 개방형 주철 골격(`HistoryFoundry.girder`), 리벳 명판, 눈금, 글자와 그래프 테두리는 각 부품에 붙어 움직인다.

## 중공업·열역학(Heavy Industrial) 시각 언어

- **4축 대비 팔레트** (`HistoryFoundry`):
  - 구조(Foundry): 그을음 차콜(`#1F1B17`), 주철(`#3A2F28`), 짙은 월넛(`#5C3A21`)
  - 표면·문자(Archive): 에이징 양피지(`#E8D5B5`), 상아색 계기판(`#EFE6D5`)
  - 금속 강조(Machinery): 황동(`#B08D57` / `#D4AF37`), 적동(`#B87333`), 산화동/녹청(`#3B7A57` / `#4A7C59`)
  - 상태·발광(Energy & Alert): 가스등 앰버(`#FFBF00`), 과열/위험 녹슨 적색(`#A8321C`), 증기 청색(`#3B82A1`)
- **기계적 필연성**: [기계장치 도감](MECHANISM_CATALOG.html)의 200개 항목 중 실제 센서와 연동되는 계기(`80, 108, 118, 119, 120, 121`)만 [HistoryMachinery](../../Sources/CydeckMenu/HistoryMachinery.swift)에서 동작한다. 비센서 장착점은 절제된 주철 파이프 칼라와 볼트 베어링으로 대체해 무의미한 장식 기어를 제거했다.
- **실물 계측기 재배치**:
  - 실시간 보드 계기(`CPU`, `GPU`, `BAT/PWR`): **부르동 압력계**(관성 오버슈트·감쇠 정착·고부하 떨림 GPU 바늘) + 각인 고정폭 수치.
  - 메모리(`MEM`)·P/E 클러스터·SSD: 수직/수평 **유리관 수은·냉각수 레벨 미터**, `SSD`는 독립 **단위 셔터**(`GB`/`TB`)로 기준선을 고정.
  - 네트워크(`NET`): 증기 청색(수신 `↓`)·앰버(송신 `↑`) 이중 유량 바와 독립 단위 표기.
  - 조작부·설정: 정적 버튼과 탭은 리벳 주철/황동 명판(디스플레이 세리프), 설정 토글은 **나이프 스위치**로 구성한다.

## 숫자와 단위

기존 숫자 변경·패널 전환·업데이트 시각 사양에 다음 변경을 적용했다.

- [HistoryNumberLine](../../Sources/CydeckMenu/HistoryNumberLine.swift)은 숫자열마다 일의 자리를 기준으로 축을 정한다. `fixedIntegerSlots`가 지정된 계수기(`record` 대표 수치 등)는 앞자리에 빈 철제 블랭크 리프(`.blank`)를 예약해 자릿수가 변해도 가로 위치와 기준선이 이동하지 않는다. 물리 단위(`%`, `pp`, `°C`, `°F`, `B`, `KB/s`, `MB/s`, `GB`, `TB`, `RPM`, `W` 등)는 별도 **단위 셔터(`.unit`)** 안에 배치한다.
- 0부터 9까지의 인쇄 순서를 지킨다. 8에서 2로 갈 때는 9, 0, 1, 2 순서로 넘긴다. 단일 리프의 낙하 시간과 하단 스토퍼 반동(`1.8°`)은 중력과 리프 질량에 의해 일정하며, 변화량(`|Δ|`)은 모터의 걸쇠 해제 간격(`releaseStride`)만 조절한다. 단위·소수 자릿수 경계(`KB/s → MB/s`, `99.9 → 100`) 통과 시 변화량을 `.medium(2)`으로 정규화하고, 사라진 앞자리 캐시는 `pruneDisappearedFlaps`로 즉시 정리한다.
- 차분 레지스터와 업데이트 바이트 레지스터는 **수평 X축 오도미터 드럼**([HistoryRegister](../../Sources/CydeckMenu/HistoryRegister.swift))으로 통합했다. 각 행(`t−1 / Δ / t` 또는 `수신 / 남음 / 전체`)은 독립 수평축과 행별 측면 디텐트 폴을 가지며, 3자리부터 19자리(`Int64.max`)까지 기구 교체 없이 동일한 오도미터 드럼으로 표시한다. 정확한 바이트 수가 없을 때 진행률로 추정하지 않는다.
- 패널을 접으면 계기판과 부품이 함께 움직인다. 경첩식 표시 행은 약 30°에서 잠시 멈추고 서랍이 접근하면 약 85°까지 닫힌다. 기어 중심 간격은 유지한다. HUD 업데이트 때는 CPU와 GPU를 양쪽으로 7.5pt씩 밀어 소형 기어를 넣고, 버전은 하단에 표시한다.

## 재현

아래 명령은 Mac에서 저장소 루트를 기준으로 실행한다. 사진은 [Bryan MacKinnon의 가부키초 야경](https://commons.wikimedia.org/wiki/File:Kabukicho-at-night.jpg)이다. 사진과 테스트 패턴은 캡처할 때만 합성한다.

```sh
B=/Volumes/InternalFast/build/cydeck/unit
mkdir -p "$B/clutter"
curl -fL https://upload.wikimedia.org/wikipedia/commons/c/c1/Kabukicho-at-night.jpg -o "$B/clutter/tokyo.jpg"
CYDECK_DEM_SEED=200 CYDECK_CLUTTER="$B/clutter/tokyo.jpg" eyebuild lock unit -- swift test \
  --build-path "$B" --filter 'CydeckMenuTests\.HistoryContrastTests'
python3 scripts/history-contrast-report.py "$B/clutter"
open "$B/clutter/report.html"
```

각 화면당 사진 위치 세 곳, 두 크기의 격자와 그 반전, 색 잡음과 반전, 일곱 밝기의 무채색으로 총 16개 배경을 쓴다. 2배율에서 한 번 만든 장면을 유지한 채 문자, 플랩, 드럼, 그래프의 주요 선, 이벤트 표시를 각각 분리한다. 검정과 흰색으로 다시 그릴 때 녹색 채널 차이가 230 이상인 핵심 픽셀을 골라 표시가 있을 때와 지웠을 때의 상대 휘도를 비교한다.

[문자 대비 4.5 대 1](https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum.html)과 [비문자 대비 3 대 1](https://www.w3.org/WAI/WCAG22/Understanding/non-text-contrast.html)을 참고한다. 핵심 픽셀이 8개 이상인 20 × 20pt 구역마다 충족률을 구한다. 보고서는 구역별 동일 가중 평균과 최저 구역의 수치 및 위치를 따로 보여 준다. 완전히 가려진 글자, 가장자리, 측정하지 않은 전환 시점은 이 점수로 판정할 수 없다. 좁은 화면과 겹침은 HistoryEngravingTests와 HistoryBoardReadoutTests에서 별도로 검사한다.
