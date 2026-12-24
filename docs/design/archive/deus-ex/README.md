# 보관: Deus Ex Machina의 지운 화면

이 폴더의 문서는 2026-12-23에 지운 코드(커밋 `05bd841`)를 설명한다. 구현의 근거로 쓰지 않는다. 지금의 규격은 [`DEUS_EX_MACHINA.md`](../../DEUS_EX_MACHINA.md)와 [`DEUS_EX_BOARD.md`](../../DEUS_EX_BOARD.md)다. 문서의 본문은 고치지 않으므로 소스 링크와 줄 번호는 맞지 않는다.

| 문서 | 설명하던 것 | 지금 |
|---|---|---|
| [`DEUS_EX_NUMERIC_VISUAL_LANGUAGE.md`](DEUS_EX_NUMERIC_VISUAL_LANGUAGE.md) | 플랩과 드럼 계수기, 압력계 바늘 | 계수기는 지웠다. 바늘의 규칙은 보드 문서 3.1절에 있다. |
| [`NUMERIC_PANEL_3D_MECHANICS.md`](NUMERIC_PANEL_3D_MECHANICS.md) | 계수기의 3D 구조 | 지웠다. |
| [`DEUS_EX_READOUTS.md`](DEUS_EX_READOUTS.md) | 계기판의 색과 대비 | 재료와 색의 역할은 테마 문서 4.4절에 있다. 이 문서의 계기 배치와 일부 색 값은 코드와 다르다. |
| [`DEUS_EX_TRANSFORMER_VISUAL_LANGUAGE.md`](DEUS_EX_TRANSFORMER_VISUAL_LANGUAGE.md) | 패널과 HUD 사이의 변신 | 지웠다. DEM에는 HUD가 없다. |
| [`DEUS_EX_UPDATE_VISUAL_LANGUAGE.md`](DEUS_EX_UPDATE_VISUAL_LANGUAGE.md) | 업데이트의 카트리지 교체 연출 | 지웠다. 새 연출은 계획에 있고 설계는 정하지 않았다. |
| [`MECHANISM_CATALOG.html`](MECHANISM_CATALOG.html) | 기계장치 200가지와 화면의 대응 | 화면의 대응은 맞지 않는다. 기계장치의 설명은 새 부품을 찾을 때 참고해도 된다. |

## 지금도 지키는 원칙

- 자리올림은 하위 자리가 `75 %` 돈 시점에 상위 자리를 움직인다.
- 숫자의 회전 방향은 값이 오르내리는 방향을 따른다. `100 %`에서 내려올 때는 예외다.
- 측정값과 상관없는 장식용 기어를 넣지 않는다.
- 측정하거나 관찰한 진행만 기계를 움직인다. 탈진기의 박자는 예외다.
- 강체는 크기를 바꾸거나 서서히 나타나지 않는다.
