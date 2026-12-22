# 알트 전신 모델과 원화 대조

기본 Cyberpunk 테마의 메인 패널은 알트가 큐브를 놓아준 직후를 보여 준다. 허리에서 목으로 이어지는 축은 관객 쪽으로 39° 기울어진다. 고개는 오른쪽으로 6° 기울고 얼굴은 수평 아래 12°를 향한다. 화면 왼팔은 오른팔보다 조금 높다. 손가락은 엄지와 검지 사이가 열리고 약지와 소지로 갈수록 아래로 이완된다. 큐브의 뒷모서리까지 손보다 관객에게 가깝다. 얇은 HUD에는 같은 자세에서 양손과 큐브만 남긴다. 전신은 `Sources/CydeckMenu/Resources/Alt.glb`에서 살펴볼 수 있다.

화면 왼쪽 관자놀이로 넘어가는 굵은 머릿결을 정수리부터 연결하고 오른쪽 다발은 귀와 목 뒤로 넘겼다. 원화 대조용 기본 모델에서는 콧등을 중심으로 얼굴을 오른쪽으로 약 6도 돌렸다. 오른쪽 어깨가 살짝 올라가고 왼쪽 어깨가 뒤로 물러난다. 어깨 회전이 팔꿈치 전에 끝난다. 업데이트 화면에서는 `UpdateOffering`이 척추, 양팔과 손목의 자세를 정한 뒤 원근을 적용한다. [판단 규칙](REVIEW.md)에 기본 모델과 별도로 검사하는 항목을 정리했다. 이 형태를 GLB에 저장하기 전에 삼각형의 법선과 입자 위치를 새로 계산한다.

아르누보의 S자 곡선을 양쪽 머리카락에 서로 다른 높이로 넣었다. 상의 앞판은 장식 없이 매끈하게 이어진다. 타이즈의 가는 선은 허리 양쪽에서 시작해 다리를 따라 내려간다. 선의 굵기가 바뀌는 부분과 끝에서 되감기는 머리카락까지 메시로 만들었다. 손가락은 마디마다 굽힘과 벌림을 달리했다. 눈두덩과 콧등은 얼굴 표면의 높낮이로만 표현했다.

[손 형상 검증](HAND_VALIDATION.md)에서 선택한 E를 전신 생성기의 기본 비례로 사용한다. 양손은 아래팔과 연결된 메시다. 관절별 이완은 생성 단계에서 정하고, 앱은 손목을 회전해 자세를 잡는다. 48pt HUD도 같은 메시에서 손과 아래팔을 표시한다.

## 흉곽과 상의

흉곽의 깊이와 몸통의 기울기를 먼저 잡고, 쇄골에서 겨드랑이로 이어지는 긴 윗면과 흉곽으로 짧게 돌아오는 둥근 아랫면을 모델링했다. [Love Life Drawing의 흉곽 구성법](https://www.lovelifedrawing.com/ribcage/)과 [Proko의 흉부 형태와 움직임](https://www.proko.com/course-lesson/how-to-draw-breasts-form-and-motion/)을 참고했다. 위아래 곡면의 비율과 빛의 세기는 이 자세와 의상에 맞춘 조형값이다.

`scripts/build-alt-model.py`의 `refine_cloth`는 상의 앞판의 긴 변을 공유하는 양쪽 삼각형을 함께 나눈다. `fit_bodice`는 같은 표면에 볼륨을 더하고 흉골과 갈비뼈의 굴곡에 맞춰 경계를 부드럽게 잇는다. `UpdateOffering`은 팔을 내밀어도 앞판이 소매에 끌려가지 않도록 겨드랑이 주변에서 두 부위의 움직임을 섞는다. `UpdateRelief`는 볼록하게 꺾이는 면을 따라 붉은빛을 더하고 흉골 앞의 빈 공간은 열어 둔다.

형태를 바꾸면 `UpdateModelTests.suitPreservesPairedVolumesOverTheRibCage`에서 양쪽 높이와 폭을, `AltAbsorptionTests.onlyExposedPlanesCanBridgeTheGlyphs`에서 양옆의 발광면과 중앙의 투명도를 확인한다. 후자는 380pt 화면을 2배율로 그려 입자 사이에만 생기는 빛을 측정한다. 자세나 카메라를 바꿀 때는 검사 영역도 다시 확인한다.

## 어깨에서 위팔까지

[어깨의 표면 해부](https://pmc.ncbi.nlm.nih.gov/articles/PMC3553044/)와 [삼각근의 부착 구조](https://pmc.ncbi.nlm.nih.gov/articles/PMC2666142/)를 참고했다. 쇄골 바깥쪽, 견봉, 견갑극에서 시작한 삼각근이 위팔뼈 바깥쪽으로 좁아지는 흐름을 상의에 반영했다. 가슴과 어깨 사이에는 얕은 홈을 남겼다. [겨드랑이의 앞뒤 주름](https://anatomy.ttuhscep.edu/schemes/axilla_ans.html) 사이에서 겹치던 정점은 이웃한 면과 함께 정리했다.

생성기가 쇄골을 기울이며 소매에 준 변형을 `UpdateOffering`에서 위팔 쪽에 한해 보정한다. 양팔을 내밀 때는 어깨 바깥쪽의 두께를 보존하고, 겨드랑이의 공유 정점은 몸통과 소매에 함께 반응한다. 목과 손, 상완골의 길이와 팔꿈치의 목표 위치는 유지한다.

`OfferingTests.raisedArmsKeepTheDeltoidsOverTheHumeri`는 기본 자세와 앱 자세에서 어깨 주변 삼각형의 방향을 표면 법선과 비교한다. 양쪽 어깨 중심에서 팔꿈치 방향으로 6, 12, 18cm 떨어진 구간의 정점을 사용해 앞면이 뼈 중심선 뒤로 꺼지는지, 바깥쪽 폭이 완만하게 줄어드는지도 검사한다. 거리와 비율은 이 모델의 회귀 검사 기준이다. 근육의 개별 움직임이나 관절의 전체 가동 범위를 검증하지는 않는다.

## 조명과 입자

모델 비교 화면은 이전 조형과 비교할 수 있도록 오른쪽 뒤의 붉은 광원을 유지한다. 업데이트 화면은 왼쪽 위를 향한 표면과 비스듬히 보이는 면에 붉은 낱자를 모은다. 뒤쪽 창이 비치는 그늘과 드문드문 흩어지는 허리 아래의 점으로 깊이를 표현한다.

화면 조각이 도착하면 대부분의 낱자가 제자리에 머문다. Swiftal의 `ReliefInk.GlyphMotion.tremor`가 일부 낱자만 자기 칸 안에서 작게 흔든다. 위로 뻗은 머리카락의 일부에는 상승 흐름이 남는다. [입자 응축과 섬광](PARTICLE_DIRECTION.md)은 큐브를 누르기 전 대기 구간에만 발생한다.

얼굴과 턱은 붉은색을 유지한다. 큐브와 손, 목과 모발 하단의 [상호 반사광](CUBE_LIGHT.md)은 모델의 면 방향을 사용한다. 몸과 팔에 비친 빛무늬는 기존 입자 위에만 나타난다. 동작 줄이기를 켜면 움직이는 빛과 섬광도 멈춘다.

## 비교 실행

설치된 앱에 들어 있는 모델과 셰이더를 확인하려면 아래 명령을 실행한다. 앱이 실제 업데이트를 요청하거나 설치하지 않고 검증 후 24초 시점의 화면을 렌더한다. `update_*.png`에는 기본 테마와 HIS의 320pt·380pt 패널, 두 HUD가 담긴다. 기본 테마에서만 알트와 큐브가 보이며 HIS에는 설치·재실행 버튼이 표시된다. 결과는 투명 PNG로 저장하므로 비교할 때는 배경을 `#020307`로 설정한다.

```sh
/Applications/Cydeck.app/Contents/MacOS/CydeckMenu --render-unified dist/alt-installed
```

Metal을 사용할 수 있는 Mac에서 저장소 루트를 기준으로 실행한다. 로컬 Swiftal의 `ReliefInk.glyphSurfaceOpacity`와 이에 맞춰 컴파일된 셰이더를 사용한다. 앱을 설치하거나 업데이트를 시작할 필요는 없다. `eyebuild`가 Cydeck의 단위 테스트 빌드 경로를 잠근다.

```sh
scripts/lint-alt.sh --strict
open dist/alt-lint/index.html
```

보고서에 여섯 원화의 해당 부분과 Swiftal 렌더가 들어 있다. 좌우 화살표로 시점을 바꾸고 숫자 1~4로 나란히 보기, 겹치기, 밀어서 비교, 윤곽 차이를 선택한다. 확대 후 드래그하면 두 그림이 함께 움직인다. 더블클릭으로 초기화한다. 두상은 얼굴만 분리할 수 있고 다리 측정 화면에서는 머리카락을 숨길 수 있다.

| 시점 | 확인할 부분 |
| --- | --- |
| 01~04 | 정면과 옆면에서 골반, 허벅지, 무릎의 연결을 본다. 뒷면에서는 머리카락이 가리는 허벅지를 제외한다. |
| 05~08 | 고개를 바로 세운 정면과 옆면에서 눈두덩, 콧등과 턱을 본다. 사선에서는 가르마와 목의 연결을 확인한다. |
| 09~13 | 머리카락을 가리고 타이즈의 등판, 발목, 발뒤꿈치와 발가락을 확인한다. |
| 14~18 | 손끝과 가슴 사이 거리, 손바닥의 기울기, 손가락 사이 여백을 확인한다. |
| 19 | 앱의 `UpdateArtwork`를 정지 상태로 그린다. 입자와 조명은 윤곽 판정에서 제외한다. |

원화마다 자세와 렌즈가 다르다. 특히 전신 원화에서는 팔을 내렸고 모델은 큐브를 받친다. 사선 카메라 각도는 추정값이다. 겹침 수치는 표시된 구역에만 적용한다. 얼굴 전체의 인상, 손동작이나 머리카락의 자연스러움은 직접 대조해야 한다.

## 판정 방법

`scripts/alt-lint/references.sha256`으로 원화와 카메라 설정의 변경을 감지한다. 테스트는 앱 번들에 복사된 모델과 저장소 모델의 SHA-256이 같아야 진행한다. 시점은 `scripts/alt-lint/views.json`에 고정했다. 모델에 맞춰 사진을 자동으로 늘리거나 구역을 이동하지 않는다.

* 밝은 배경의 원화에서는 녹색 채널이 120 미만인 픽셀을, 모델에서는 알파가 127을 넘는 픽셀을 실루엣으로 본다.
* 다리 여섯 구역에서 각각 실루엣의 교집합을 합집합으로 나눈 값이 85% 이상이어야 한다. 원화 대비 평균 폭 차이는 ±8% 이내, 모델에서 이웃한 두 행의 폭 차이는 최대 4px로 정했다.
* 옆얼굴은 미간, 코끝, 턱의 세 높이에서 모델과 원화의 앞쪽 윤곽을 비교한다. 각 측정선 위아래 두 행을 포함한 차이의 중앙값이 ±5px 이내여야 한다.

이 21개 기준은 이 원화 해상도에서 정한 초기 허용 범위다. `--strict`를 쓰면 범위 밖인 값이 하나라도 있을 때 보고서를 저장한 뒤 실패한다. 옵션을 빼면 수치를 검토하면서 작업할 수 있다. `metrics.json`은 측정값을 담는다. `profiles.json`의 각 행에는 y 좌표, 원화 구간의 시작과 끝, 구분자 -1, 모델 구간의 시작과 끝이 차례로 들어 있다. 폭이 3px 이하인 구간은 이 보조 파일에서만 생략한다.

## 메시 다시 만들기

일반 빌드와 린트는 저장소의 완성된 GLB를 쓴다. 조형을 수정할 때만 아래 과정을 실행한다. 기초 인체와 관절 자료는 [MakeHuman Community의 고정 리비전](https://github.com/makehumancommunity/makehuman/tree/a8bc2d54ff0ac92e78ff71431b1023eda42bf482/makehuman/data)에서 가져온 [CC0 데이터](https://github.com/makehumancommunity/makehuman/blob/a8bc2d54ff0ac92e78ff71431b1023eda42bf482/LICENSE.md)다. 알트의 두상, 머리카락, 타이즈 선, 체형 보정과 포즈는 `scripts/build-alt-model.py`에서 만든다.

```bash
set -eu
input=$(mktemp -d /Volumes/InternalFast/build/cydeck/unit/alt-source.XXXXXX)
base=https://raw.githubusercontent.com/makehumancommunity/makehuman/a8bc2d54ff0ac92e78ff71431b1023eda42bf482/makehuman/data
for file in 3dobjs/base.obj rigs/default.mhskel rigs/default_weights.mhw \
    targets/macrodetails/{african,asian,caucasian}-female-young.target
do
    curl -fsSL "$base/$file" -o "$input/${file##*/}"
done
uv run --no-project --python 3.12.16 --with numpy==2.5.5 --with scipy==1.18.1 \
    python scripts/build-alt-model.py "$input" "$input/Alt.glb"
cmp "$input/Alt.glb" Sources/CydeckMenu/Resources/Alt.glb
```

기존 모델을 재현하면 `cmp`가 조용히 끝난다. 의도적으로 형태를 변경했다면 새 파일을 검토한 뒤 저장소의 GLB를 교체하고 린트를 다시 실행한다.

파일은 자세가 고정된 glTF 2.0 메시다. `_POSE`는 부위, 손목 가중치, 손끝과 재질을 기록한다. `extras.cydeckSamples`가 가리키는 여섯 번째 버퍼에는 삼각형 번호와 두 무게중심 좌표가 들어 있다. 일반 뷰어는 이 버퍼를 사용하지 않는다. Cydeck은 이 좌표로 표면 입자를 한 번 계산하고 원본 메시를 해제한다. 범용 편집기로 저장할 때 이 정보가 사라질 수 있으므로 앱용 파일은 생성기로 만든다.
