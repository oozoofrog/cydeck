# Cydeck 타치코마 테마 · 숨틈

2026년 12월 17일에 **3차 B안 [품](side.html)**을 확정했다. 오른쪽 코발트 곡면이 주 지표를 감싼다. 호기심은 세 획의 방향과 시차로, 긴장은 부하에 따라 벌어지는 틈으로 표현한다.

## 확정 자료

- [시각 언어와 상호작용](LANGUAGE.md)에 조형 원칙, 금지 요소, 말랑한 밀림과 접근성 동작을 기록했다.
- [디자인 명세](DESIGN.md)와 [토큰](tokens.json)에 색상, 글꼴, 간격, 모서리와 기본 전환값을 저장했다. 포인터에 반응하는 탄성과 세 획의 시차는 [품 시안](side.html)의 개별 동작을 따른다.
- [세션](session.json)에는 두 후보가 있다. [확정 기록](decisions.json)의 선택값은 `side`다. [밀물](cross.html)은 비교용이다.

[품 시안](side.html)을 브라우저에서 열면 예시 데이터로 패널과 HUD를 확인할 수 있다. 실제 Cydeck 앱에는 아직 적용하지 않았다.

## Design Studio 복원

새로 받은 작업 사본에서 이 폴더로 이동해 실행한다. 기존 로컬 세션 파일은 덮어쓰지 않는다.

```sh
mkdir -p .design-env
cp -n session.json decisions.json tokens.json .design-env/
design-workbench compile --project .
design-workbench sync-check --project .
design-workbench lint --project .
design-workbench open --project .
```
