"""Hard geometry errors, soft rig tolerances, optical evidence and art review."""

import numpy as np
from geometry import limits
from measure import BONES, NAMES


def assess(hand, frames):
    rows = []

    def rule(
        kind, code, i, k, label, x, lo, hi, remedy, condition=None, level="review"
    ):
        if condition is None:
            condition = (lo is not None and x < lo) or (hi is not None and x > hi)
        if not condition:
            return
        delta = x - np.clip(
            x, -np.inf if lo is None else lo, np.inf if hi is None else hi
        )
        rows.append(
            {
                "category": kind,
                "code": code,
                "digit": i,
                "segment": k,
                "label": label,
                "value": x,
                "min": lo,
                "max": hi,
                "deviation": delta,
                "action": remedy,
                "level": level,
            }
        )

    ds = hand["digits"]
    for i, d in enumerate(ds):
        for j, l in enumerate(d["length"]):
            k = j if i else 2 * j
            bone = BONES[k]
            rule(
                "골격",
                "link",
                i,
                k,
                bone + " 길이 / 기준 골격",
                l / d["ref"][j],
                0.75,
                1.25,
                "생성기의 관절 중심과 실제 피부 마디를 대조",
            )
            rule(
                "자세",
                "stretch",
                i,
                k,
                bone + " 길이 / 자세 전",
                l / d["rest"][j],
                0.94,
                1.06,
                "각 마디를 관절 중심에서 회전하고 중복 변형 제거",
            )
            rule(
                "메시",
                "section",
                i,
                k,
                bone + " 단면적 / 자세 전",
                d["areaRatio"][j],
                0.8,
                1.2,
                "단면 왜곡과 손가락 사이 가중치 혼입을 확인",
            )
            rule(
                "메시",
                "volume",
                i,
                k,
                bone + " 부피 추정비",
                d["volumeRatio"][j],
                0.75,
                1.25,
                "같은 단면 위치에서 변형 전후 두께와 마디 길이를 대조",
            )
            lo, hi = limits(i)
            name = (["MCP", "IP"] if not i else ["MCP", "PIP", "DIP"])[j]
            rule(
                "자세",
                "bend",
                i,
                k,
                name + " 굽힘 °",
                d["angles"][j],
                lo[j],
                hi[j],
                "손바닥 축과 굽힘 방향을 확인하고 관절 한계 안에서 재조정",
            )
        for j, factor in enumerate(d["shortening"]):
            rule(
                "정상 원근",
                "shortening",
                i,
                j if i else 2 * j,
                BONES[j if i else 2 * j] + " 직교 길이 / 실제 길이",
                factor,
                0.60,
                1,
                "깊이축을 향한 마디의 정상 단축 가능성. 뼈 길이는 별도로 확인",
                level="info",
            )
        rule(
            "자세",
            "ik",
            i,
            0,
            "제약 IK 잔차 / 길이",
            d["rms"] / d["total"],
            0,
            0.08,
            "고정 길이 관절 사슬과 목표 마디 위치 대조",
        )
        if i:
            rule(
                "자세",
                "fan",
                i,
                0,
                "손바닥 세로축 기준 벌림 °",
                d["splay"],
                -26,
                26,
                "손바닥 안쪽의 축과 첫마디 방향을 다시 정렬",
            )
            v = d["length"]
            rule(
                "골격",
                "proximal",
                i,
                0,
                "기절 / 나머지 마디 합",
                v[0] / (v[1] + v[2]),
                0.70,
                1.30,
                "관절 중심 기반 연구와 차이. 리그의 MCP 위치부터 대조",
                level="info",
            )
            ratio = 1 if i == 4 else 1.3
            rule(
                "골격",
                "distal",
                i,
                1,
                "중절 / 말절",
                v[1] / v[2],
                ratio * 0.75,
                ratio * 1.25,
                "DIP 위치와 손끝 패드 포함 여부 대조",
                level="info",
            )
        rule(
            "메시",
            "taper",
            i,
            2,
            "말절 / 첫마디 너비",
            d["sections"][-1, 1, 0] / d["sections"][0, 1, 0],
            0.42,
            0.97,
            "끝마디가 뭉툭한지 단면과 무광 메시로 확인",
        )
        rule(
            "가림",
            "hidden",
            i,
            1,
            "가려진 투영 면적 %",
            100 * d["hidden"],
            0,
            15,
            "손가락별 색상 보기에서 앞쪽 손가락과 틈을 확인",
        )
        if i > 1:
            rule(
                "자세",
                "coupling",
                i,
                1,
                "이웃 PIP 굽힘 차이 °",
                abs(d["angles"][1] - ds[i - 1]["angles"][1]),
                0,
                25,
                "힘이 빠진 상태의 연동을 검토",
            )
    rule(
        "골격",
        "ordering",
        3,
        2,
        "약지 길이 / 중지 길이",
        ds[3]["total"] / ds[2]["total"],
        0.8,
        1.0,
        "실제 길이 역전 검토. 화면의 손끝 순서는 자유",
    )
    rule(
        "자세",
        "spread",
        4,
        0,
        "약지·소지 기절 사이각 °",
        hand["splay"][3],
        0,
        22,
        "소지를 벌린 각도를 줄이고 MCP부터 부드럽게 연결",
    )
    for j, i in enumerate((0, 4)):
        rule(
            "메시",
            "pad",
            i,
            0,
            "손바닥 측면 부피 추정비",
            hand["padRatio"][j],
            0.8,
            1.2,
            "손바닥 가로 단면의 양쪽 두께와 손목 변형을 확인",
        )
    for i, d in enumerate(ds):
        rule(
            "골격",
            "metacarpal",
            i,
            0,
            "중수골 / 리그 기준",
            d["mc"] / d["referenceMC"],
            0.8,
            1.2,
            "CMC와 MCP의 위치를 원본 손목 기준으로 점검",
        )
    rule(
        "자세",
        "wrist",
        2,
        0,
        "손목과 중지 축 사이각 °",
        hand["wristAngle"],
        0,
        45,
        "손목에서 꺾이는 정도 검토",
    )
    rule(
        "자세",
        "arch",
        2,
        0,
        "중지 MCP 아치 높이",
        hand["arch"][1],
        0,
        None,
        "손가락 뿌리가 이루는 아치 확인",
    )
    rule(
        "미적 검토",
        "palmFacing",
        2,
        0,
        "손바닥 법선과 관객 방향의 내적",
        hand["facingEye"],
        0,
        1,
        "음수이면 손등 쪽이 보입니다. 엄지와 손바닥 안쪽이 드러나는지 확인",
        level="art",
    )
    rule(
        "원근",
        "camera",
        2,
        1,
        "재투영 오차",
        hand["cameraError"],
        0,
        0.001,
        "앱 카메라와 기준식의 렌즈, 좌표계 대조",
        level="error",
    )
    for pair, t in hand["collisions"].items():
        j = int(pair[2]) - 1
        rule(
            "메시",
            "intersection",
            j,
            1,
            NAMES[int(pair[0]) - 1] + " 관통 면 쌍",
            t["count"],
            0,
            0,
            "삼각형 교차 영역을 분리하고 접합부 변형 수정",
            level="error",
        )
        rows[-1]["location"] = t["point"]
    for key, f in frames.items():
        begin = len(rows)
        rule(
            "가림",
            "cube",
            2,
            2,
            "호버 큐브와 손의 깊이 간격",
            f["clearance"],
            0,
            None,
            "큐브 뒷면과 가장 가까운 손 정점의 깊이 조정",
            level="error",
        )
        rule(
            "가림",
            "clip",
            4,
            2,
            "손끝 아래 여백 pt",
            f["margin"],
            1,
            None,
            "HUD 하단의 실제 잘림을 확인하고 여백 확보",
            level="error" if f["margin"] < 0 else "review",
        )
        for i, values in enumerate(f["bridge"]):
            on, off, ink = values
            if on is not None and off is not None:
                rule(
                    "발광",
                    "glow",
                    i + 1,
                    1,
                    NAMES[i] + " 사이 외곽광 연결 증가 %p",
                    100 * (on - off),
                    None,
                    25,
                    "간격을 바꾸기 전에 외곽광 반경과 위치를 검토",
                )
            if ink is not None:
                rule(
                    "입자",
                    "ink",
                    i + 1,
                    1,
                    NAMES[i] + " 사이 입자 연결 %",
                    100 * ink,
                    None,
                    45,
                    "면과 외곽광을 꺼서 입자 밀도와 겹침을 확인",
                )
        for r in rows[begin:]:
            r["view"] = key
            if r["code"] == "clip":
                r["location"] = f["lowest"]
    return rows
