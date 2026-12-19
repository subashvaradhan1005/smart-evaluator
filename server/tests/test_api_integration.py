"""End-to-end API integration tests covering the full REST contract."""

from __future__ import annotations

import csv
import io

from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app
from app.models import RubricPoint
from app.services.ocr import FakeOCRService
from tests.conftest import (
    ConceptFakeEmbedder,
    auth_headers,
    make_blank_image_bytes,
    make_blurred_text_image_bytes,
    make_text_image_bytes,
)


def _setup_exam_with_osmosis(client: TestClient, headers: dict[str, str]):
    exam = client.post(
        "/api/v1/exams",
        headers=headers,
        json={"subject": "Biology", "title": "Unit Test 1", "exam_date": "2026-12-20"},
    )
    assert exam.status_code == 201, exam.text
    exam_id = exam.json()["exam_id"]

    q = client.post(
        f"/api/v1/exams/{exam_id}/questions",
        headers=headers,
        json={"number": 1, "text": "Define osmosis", "max_marks": 3.0},
    )
    assert q.status_code == 201, q.text
    q_id = q.json()["question_id"]

    s1 = client.post(
        f"/api/v1/exams/{exam_id}/students",
        headers=headers,
        json={"roll_no": "17", "name": "Ananya R"},
    )
    assert s1.status_code == 201, s1.text
    s2 = client.post(
        f"/api/v1/exams/{exam_id}/students",
        headers=headers,
        json={"roll_no": "18", "name": "Karthik S"},
    )
    assert s2.status_code == 201, s2.text

    p1 = client.post(
        f"/api/v1/questions/{q_id}/rubric",
        headers=headers,
        json={"text": "Movement of water or solvent", "marks": 1.0, "keywords": ["water", "solvent"]},
    )
    p2 = client.post(
        f"/api/v1/questions/{q_id}/rubric",
        headers=headers,
        json={
            "text": "Through a semi-permeable membrane",
            "marks": 1.0,
            "keywords": ["membrane", "semi-permeable"],
        },
    )
    p3 = client.post(
        f"/api/v1/questions/{q_id}/rubric",
        headers=headers,
        json={
            "text": "From low to high solute concentration",
            "marks": 1.0,
            "keywords": ["low", "high", "concentration"],
        },
    )
    assert p1.status_code == 201 and p2.status_code == 201 and p3.status_code == 201
    p3_id = p3.json()["point_id"]

    d1 = client.post(
        f"/api/v1/questions/{q_id}/rubric",
        headers=headers,
        json={
            "text": "From high to low solute concentration",
            "marks": 0.0,
            "keywords": ["high", "low", "concentration"],
            "is_distractor": True,
            "parent_point_id": p3_id,
        },
    )
    assert d1.status_code == 201, d1.text

    return exam_id, q_id, s1.json()["student_id"], s2.json()["student_id"], [
        p1.json()["point_id"],
        p2.json()["point_id"],
        p3_id,
    ], d1.json()["point_id"]


def test_health_endpoint_public(client: TestClient) -> None:
    resp = client.get("/api/v1/health")
    assert resp.status_code == 200
    body = resp.json()
    assert body["status"] == "ok"
    assert body["ocr_loaded"] is True
    assert body["embedder_loaded"] is True
    assert body["device"] in ("mps", "cpu")


def test_auth_lifecycle(
    client: TestClient,
    test_settings: Settings,
    fake_ocr: FakeOCRService,
    fake_embedder: ConceptFakeEmbedder,
) -> None:
    # Unauthenticated request rejected
    assert client.get("/api/v1/auth/me").status_code == 401

    # Wrong passcode rejected
    bad = client.post("/api/v1/auth/login", json={"teacher_code": "TEACHER01", "passcode": "wrong"})
    assert bad.status_code == 401

    # Valid login
    token, headers = auth_headers(client)
    me = client.get("/api/v1/auth/me", headers=headers)
    assert me.status_code == 200
    assert me.json()["teacher_code"] == "TEACHER01"

    # Session persists across a fresh app instance pointing at the same SQLite DB
    restarted_app = create_app(app_settings=test_settings, ocr_service=fake_ocr, embedder=fake_embedder)
    with TestClient(restarted_app) as restarted_client:
        me2 = restarted_client.get("/api/v1/auth/me", headers=headers)
        assert me2.status_code == 200
        assert me2.json()["teacher_code"] == "TEACHER01"
    restarted_app.state.engine.dispose()

    # Logout revokes session
    logout = client.post("/api/v1/auth/logout", headers=headers)
    assert logout.status_code == 204
    assert client.get("/api/v1/auth/me", headers=headers).status_code == 401
    # Query param token is rejected on non-image routes
    assert client.get(f"/api/v1/auth/me?token={token}").status_code == 401


def test_exam_question_student_crud(client: TestClient) -> None:
    _, headers = auth_headers(client)
    exam_resp = client.post(
        "/api/v1/exams",
        headers=headers,
        json={"subject": "Physics", "title": "Quiz 1", "exam_date": "2026-12-21"},
    )
    assert exam_resp.status_code == 201
    exam_id = exam_resp.json()["exam_id"]

    q = client.post(
        f"/api/v1/exams/{exam_id}/questions",
        headers=headers,
        json={"number": 1, "text": "Define velocity", "max_marks": 2.0},
    )
    assert q.status_code == 201
    q_id = q.json()["question_id"]

    # Duplicate question number -> 409
    dup_q = client.post(
        f"/api/v1/exams/{exam_id}/questions",
        headers=headers,
        json={"number": 1, "text": "Duplicate", "max_marks": 2.0},
    )
    assert dup_q.status_code == 409

    stu = client.post(
        f"/api/v1/exams/{exam_id}/students",
        headers=headers,
        json={"roll_no": "01", "name": "Ravi"},
    )
    assert stu.status_code == 201
    s_id = stu.json()["student_id"]

    # Duplicate roll_no -> 409
    dup_s = client.post(
        f"/api/v1/exams/{exam_id}/students",
        headers=headers,
        json={"roll_no": "01", "name": "Ravi 2"},
    )
    assert dup_s.status_code == 409

    detail = client.get(f"/api/v1/exams/{exam_id}", headers=headers)
    assert detail.status_code == 200
    assert detail.json()["question_count"] == 1
    assert detail.json()["student_count"] == 1

    assert client.delete(f"/api/v1/students/{s_id}", headers=headers).status_code == 204
    assert client.delete(f"/api/v1/questions/{q_id}", headers=headers).status_code == 204
    assert client.delete(f"/api/v1/exams/{exam_id}", headers=headers).status_code == 204
    assert client.get(f"/api/v1/exams/{exam_id}", headers=headers).status_code == 404


def test_rubric_crud_and_warning(client: TestClient, test_app) -> None:
    _, headers = auth_headers(client)
    _, q_id, _, _, point_ids, distractor_id = _setup_exam_with_osmosis(client, headers)

    # Cached embedding_blob persisted for rubric points
    with test_app.state.session_factory() as db:
        row = db.get(RubricPoint, point_ids[0])
        assert row is not None
        assert row.embedding_blob is not None and len(row.embedding_blob) > 0

    listing = client.get(f"/api/v1/questions/{q_id}/rubric", headers=headers)
    assert listing.status_code == 200
    data = listing.json()
    assert data["non_distractor_sum"] == 3.0
    assert data["exceeds_max"] is False
    assert data["warning"] is None
    assert len(data["rubric_points"]) == 4

    # Adding an extra non-distractor point triggers exceeds_max warning
    extra = client.post(
        f"/api/v1/questions/{q_id}/rubric",
        headers=headers,
        json={"text": "Extra point", "marks": 1.0},
    )
    assert extra.status_code == 201
    assert extra.json()["exceeds_max"] is True
    assert extra.json()["non_distractor_sum"] == 4.0
    assert extra.json()["warning"] is not None

    # Unlink distractor parent via explicit null
    patched = client.patch(
        f"/api/v1/rubric/{distractor_id}",
        headers=headers,
        json={"parent_point_id": None},
    )
    assert patched.status_code == 200
    assert patched.json()["parent_point_id"] is None

    # Delete extra point restores non-exceeding state
    assert client.delete(f"/api/v1/rubric/{extra.json()['point_id']}", headers=headers).status_code == 204
    listing2 = client.get(f"/api/v1/questions/{q_id}/rubric", headers=headers)
    assert listing2.json()["exceeds_max"] is False


def test_answer_evaluation_and_evidence(client: TestClient) -> None:
    token, headers = auth_headers(client)
    _, q_id, s1_id, s2_id, _, _ = _setup_exam_with_osmosis(client, headers)

    # 1. Valid crisp upload
    crisp_png = make_text_image_bytes(
        [
            "water moves accross the membrain",
            "from low to high solute concentration",
        ],
        width=900,
        line_height=75,
        font_size=28,
    )
    resp = client.post(
        "/api/v1/answers",
        headers=headers,
        data={"question_id": str(q_id), "student_id": str(s1_id)},
        files={"image": ("answer.png", crisp_png, "image/png")},
    )
    assert resp.status_code == 201, resp.text
    detail = resp.json()
    assert detail["proposed_mark"] == 3.0
    assert detail["final_mark"] is None
    assert detail["status"] == "pending_review"
    assert len(detail["point_matches"]) == 3
    assert all(pm["awarded"] == 1.0 for pm in detail["point_matches"])

    # Image served via both Bearer header and ?token= query param
    img_url = detail["image_url"]
    assert client.get(img_url, headers=headers).status_code == 200
    assert client.get(f"{img_url}?token={token}").status_code == 200
    assert client.get(img_url).status_code == 401

    # 2. Blurred image rejected with 422
    blurred_png = make_blurred_text_image_bytes()
    blur_resp = client.post(
        "/api/v1/answers",
        headers=headers,
        data={"question_id": str(q_id), "student_id": str(s2_id)},
        files={"image": ("blur.png", blurred_png, "image/png")},
    )
    assert blur_resp.status_code == 422
    blur_body = blur_resp.json()
    assert blur_body["code"] == "blur_rejected"
    assert "laplacian_variance" in blur_body

    # 3. Blank image accepted (201) with blank_answer flag and 0 marks
    blank_png = make_blank_image_bytes()
    blank_resp = client.post(
        "/api/v1/answers",
        headers=headers,
        data={"question_id": str(q_id), "student_id": str(s2_id)},
        files={"image": ("blank.png", blank_png, "image/png")},
    )
    assert blank_resp.status_code == 201, blank_resp.text
    blank_detail = blank_resp.json()
    assert blank_detail["proposed_mark"] == 0.0
    assert "blank_answer" in blank_detail["flags"]
    assert blank_detail["raw_transcript"] == ""


def test_transcript_correction_and_override(client: TestClient) -> None:
    _, headers = auth_headers(client)
    _, q_id, s1_id, s2_id, _, _ = _setup_exam_with_osmosis(client, headers)

    crisp_png = make_text_image_bytes(["water moves across membrane", "low to high concentration"])
    created = client.post(
        "/api/v1/answers",
        headers=headers,
        data={"question_id": str(q_id), "student_id": str(s1_id)},
        files={"image": ("a1.png", crisp_png, "image/png")},
    )
    assert created.status_code == 201
    a1 = created.json()
    orig_raw = a1["raw_transcript"]
    assert a1["proposed_mark"] == 3.0

    # Correct transcript to reversed direction -> re-eval drops proposed_mark to 2.0,
    # while raw_transcript remains untouched!
    corrected = client.patch(
        f"/api/v1/answers/{a1['answer_id']}",
        headers=headers,
        json={
            "corrected_transcript": "water moves through a semi-permeable membrane from high to low solute concentration"
        },
    )
    assert corrected.status_code == 200
    c_body = corrected.json()
    assert c_body["raw_transcript"] == orig_raw
    assert c_body["corrected_transcript"] != orig_raw
    assert c_body["proposed_mark"] == 2.0
    assert "distractor_matched" in c_body["flags"]
    assert c_body["final_mark"] is None

    # Manual override keeps proposed_mark untouched and sets status="overridden"
    overridden = client.patch(
        f"/api/v1/answers/{a1['answer_id']}",
        headers=headers,
        json={"final_mark": 2.5},
    )
    assert overridden.status_code == 200
    o_body = overridden.json()
    assert o_body["proposed_mark"] == 2.0
    assert o_body["final_mark"] == 2.5
    assert o_body["status"] == "overridden"
    assert o_body["confirmed_at"] is not None

    # Overriding above max_marks rejected with 422
    too_high = client.patch(
        f"/api/v1/answers/{a1['answer_id']}",
        headers=headers,
        json={"final_mark": 9.0},
    )
    assert too_high.status_code == 422

    # Explicit accept=True sets final_mark = proposed_mark & status="confirmed"
    a2 = client.post(
        "/api/v1/answers",
        headers=headers,
        data={"question_id": str(q_id), "student_id": str(s2_id)},
        files={"image": ("a2.png", crisp_png, "image/png")},
    ).json()
    accepted = client.patch(
        f"/api/v1/answers/{a2['answer_id']}",
        headers=headers,
        json={"accept": True},
    )
    assert accepted.status_code == 200
    assert accepted.json()["final_mark"] == accepted.json()["proposed_mark"]
    assert accepted.json()["status"] == "confirmed"
    assert accepted.json()["confirmed_at"] is not None

    # Re-evaluate endpoint runs cleanly
    reeval = client.post(f"/api/v1/answers/{a2['answer_id']}/reevaluate", headers=headers)
    assert reeval.status_code == 200
    assert reeval.json()["proposed_mark"] == 3.0


def test_low_ocr_confidence_flag(client: TestClient, fake_ocr: FakeOCRService) -> None:
    _, headers = auth_headers(client)
    _, q_id, s1_id, _, _, _ = _setup_exam_with_osmosis(client, headers)

    fake_ocr.confidence = 0.40
    crisp_png = make_text_image_bytes(["water moves through membrane", "low to high concentration"])
    resp = client.post(
        "/api/v1/answers",
        headers=headers,
        data={"question_id": str(q_id), "student_id": str(s1_id)},
        files={"image": ("lowconf.png", crisp_png, "image/png")},
    )
    assert resp.status_code == 201
    assert "low_ocr_confidence" in resp.json()["flags"]


def test_results_and_csv_export(client: TestClient) -> None:
    _, headers = auth_headers(client)
    exam_id, q_id, s1_id, s2_id, _, _ = _setup_exam_with_osmosis(client, headers)
    crisp_png = make_text_image_bytes(["water moves across membrane", "low to high concentration"])

    a1 = client.post(
        "/api/v1/answers",
        headers=headers,
        data={"question_id": str(q_id), "student_id": str(s1_id)},
        files={"image": ("s1.png", crisp_png, "image/png")},
    ).json()
    # Student 1 overridden to 2.5
    client.patch(f"/api/v1/answers/{a1['answer_id']}", headers=headers, json={"final_mark": 2.5})

    # Student 2 left pending review (must NOT be counted as confirmed marks)
    client.post(
        "/api/v1/answers",
        headers=headers,
        data={"question_id": str(q_id), "student_id": str(s2_id)},
        files={"image": ("s2.png", crisp_png, "image/png")},
    )

    res = client.get(f"/api/v1/exams/{exam_id}/results", headers=headers)
    assert res.status_code == 200
    by_roll = {row["roll_no"]: row for row in res.json()["results"]}
    assert by_roll["17"]["total_confirmed_marks"] == 2.5
    assert by_roll["17"]["override_count"] == 1
    assert by_roll["17"]["answers_confirmed"] == 1
    assert by_roll["17"]["pending_count"] == 0
    assert by_roll["18"]["total_confirmed_marks"] == 0.0
    assert by_roll["18"]["pending_count"] == 1

    csv_resp = client.get(f"/api/v1/exams/{exam_id}/export", headers=headers)
    assert csv_resp.status_code == 200
    assert "text/csv" in csv_resp.headers["content-type"]

    rows = list(csv.reader(io.StringIO(csv_resp.text)))
    assert rows[0] == [
        "roll_no",
        "name",
        "total_confirmed_marks",
        "max_marks",
        "answers_confirmed",
        "answers_pending",
        "overridden_count",
    ]
    assert rows[1] == ["17", "Ananya R", "2.50", "3.00", "1", "0", "1"]
    assert rows[2] == ["18", "Karthik S", "0.00", "3.00", "0", "1", "0"]


def test_owner_isolation(client: TestClient) -> None:
    _, headers_t1 = auth_headers(client, "TEACHER01", "smart1234")
    _, headers_t2 = auth_headers(client, "TEACHER02", "other1234")

    exam_id, q_id, s1_id, _, point_ids, _ = _setup_exam_with_osmosis(client, headers_t1)
    crisp_png = make_text_image_bytes(["water moves across membrane", "low to high concentration"])
    a1 = client.post(
        "/api/v1/answers",
        headers=headers_t1,
        data={"question_id": str(q_id), "student_id": str(s1_id)},
        files={"image": ("t1.png", crisp_png, "image/png")},
    ).json()

    # Teacher 2 cannot see or mutate any of Teacher 1's resources
    assert client.get("/api/v1/exams", headers=headers_t2).json() == []
    assert client.get(f"/api/v1/exams/{exam_id}", headers=headers_t2).status_code == 404
    assert client.delete(f"/api/v1/exams/{exam_id}", headers=headers_t2).status_code == 404
    assert client.get(f"/api/v1/questions/{q_id}/rubric", headers=headers_t2).status_code == 404
    assert client.delete(f"/api/v1/rubric/{point_ids[0]}", headers=headers_t2).status_code == 404
    assert client.get(f"/api/v1/answers/{a1['answer_id']}", headers=headers_t2).status_code == 404
    assert client.get(f"/api/v1/answers/{a1['answer_id']}/image", headers=headers_t2).status_code == 404
    assert client.patch(
        f"/api/v1/answers/{a1['answer_id']}", headers=headers_t2, json={"accept": True}
    ).status_code == 404
    assert client.get(f"/api/v1/exams/{exam_id}/results", headers=headers_t2).status_code == 404
    assert client.get(f"/api/v1/exams/{exam_id}/export", headers=headers_t2).status_code == 404


def test_duplicate_answer_upsert_prevents_double_counting_and_unlinks_old_image(
    client: TestClient, test_settings: Settings
) -> None:
    _, headers = auth_headers(client)
    exam_id, q_id, s1_id, _, _, _ = _setup_exam_with_osmosis(client, headers)
    crisp_png = make_text_image_bytes(["water moves across membrane", "low to high concentration"])

    first = client.post(
        "/api/v1/answers",
        headers=headers,
        data={"question_id": str(q_id), "student_id": str(s1_id)},
        files={"image": ("first.png", crisp_png, "image/png")},
    )
    assert first.status_code == 201
    first_id = first.json()["answer_id"]
    client.patch(f"/api/v1/answers/{first_id}", headers=headers, json={"accept": True})
    assert test_settings.image_dir is not None
    first_files = list(test_settings.image_dir.iterdir())
    assert len(first_files) == 1

    # Re-capturing the same (question_id, student_id) replaces the existing answer and unlinks the old photo
    second = client.post(
        "/api/v1/answers",
        headers=headers,
        data={"question_id": str(q_id), "student_id": str(s1_id)},
        files={"image": ("second.png", crisp_png, "image/png")},
    )
    assert second.status_code == 201
    assert second.json()["answer_id"] == first_id
    assert second.json()["status"] == "pending_review"
    assert second.json()["final_mark"] is None

    second_files = list(test_settings.image_dir.iterdir())
    assert len(second_files) == 1
    assert second_files[0].name != first_files[0].name

    client.patch(f"/api/v1/answers/{first_id}", headers=headers, json={"accept": True})
    results = client.get(f"/api/v1/exams/{exam_id}/results", headers=headers).json()["results"]
    s1_row = next(r for r in results if r["student_id"] == s1_id)
    assert s1_row["total_confirmed_marks"] == 3.0
    assert s1_row["answers_confirmed"] == 1


def test_transcript_edit_resets_confirmed_status_and_reset_transcript_restores_raw(
    client: TestClient,
) -> None:
    _, headers = auth_headers(client)
    _, q_id, s1_id, _, _, _ = _setup_exam_with_osmosis(client, headers)
    crisp_png = make_text_image_bytes(["water moves across membrane", "low to high concentration"])

    ans = client.post(
        "/api/v1/answers",
        headers=headers,
        data={"question_id": str(q_id), "student_id": str(s1_id)},
        files={"image": ("a.png", crisp_png, "image/png")},
    ).json()

    # Confirm initial 3.0 mark
    confirmed = client.patch(
        f"/api/v1/answers/{ans['answer_id']}", headers=headers, json={"accept": True}
    ).json()
    assert confirmed["status"] == "confirmed"
    assert confirmed["final_mark"] == 3.0

    # Editing transcript alone resets status to pending_review and clears stale final_mark
    edited = client.patch(
        f"/api/v1/answers/{ans['answer_id']}",
        headers=headers,
        json={
            "corrected_transcript": "water moves through a semi-permeable membrane from high to low solute concentration"
        },
    ).json()
    assert edited["proposed_mark"] == 2.0
    assert edited["status"] == "pending_review"
    assert edited["final_mark"] is None

    # Resetting transcript reverts to raw_transcript and restores 3.0 proposal
    reset = client.patch(
        f"/api/v1/answers/{ans['answer_id']}",
        headers=headers,
        json={"reset_transcript": True},
    ).json()
    assert reset["corrected_transcript"] is None
    assert reset["proposed_mark"] == 3.0


def test_patch_crud_and_cascade_image_cleanup(
    client: TestClient, test_settings: Settings
) -> None:
    _, headers = auth_headers(client)
    exam_id, q_id, s1_id, s2_id, _, _ = _setup_exam_with_osmosis(client, headers)
    crisp_png = make_text_image_bytes(["water moves across membrane", "low to high concentration"])

    # PATCH exam, question (lowering max_marks caps existing answers), and student
    a1 = client.post(
        "/api/v1/answers",
        headers=headers,
        data={"question_id": str(q_id), "student_id": str(s1_id)},
        files={"image": ("s1.png", crisp_png, "image/png")},
    ).json()
    client.patch(f"/api/v1/answers/{a1['answer_id']}", headers=headers, json={"accept": True})

    a2 = client.post(
        "/api/v1/answers",
        headers=headers,
        data={"question_id": str(q_id), "student_id": str(s2_id)},
        files={"image": ("s2.png", crisp_png, "image/png")},
    ).json()

    ex_patch = client.patch(
        f"/api/v1/exams/{exam_id}",
        headers=headers,
        json={"title": "Midterm Biology", "subject": "Life Sciences"},
    )
    assert ex_patch.status_code == 200
    assert ex_patch.json()["title"] == "Midterm Biology"

    q_patch = client.patch(
        f"/api/v1/questions/{q_id}",
        headers=headers,
        json={"text": "Explain osmosis clearly", "max_marks": 2.0},
    )
    assert q_patch.status_code == 200
    assert q_patch.json()["max_marks"] == 2.0
    assert client.get(f"/api/v1/answers/{a1['answer_id']}", headers=headers).json()["final_mark"] == 2.0

    st_patch = client.patch(
        f"/api/v1/students/{s1_id}",
        headers=headers,
        json={"name": "Ananya Rajesh", "roll_no": "17A"},
    )
    assert st_patch.status_code == 200
    assert st_patch.json()["roll_no"] == "17A"

    assert test_settings.image_dir is not None
    assert len(list(test_settings.image_dir.iterdir())) == 2

    # Deleting single answer unlinks its disk image
    del_a2 = client.delete(f"/api/v1/answers/{a2['answer_id']}", headers=headers)
    assert del_a2.status_code == 204
    assert len(list(test_settings.image_dir.iterdir())) == 1

    # Deleting exam unlinks all remaining disk images
    del_ex = client.delete(f"/api/v1/exams/{exam_id}", headers=headers)
    assert del_ex.status_code == 204
    assert len(list(test_settings.image_dir.iterdir())) == 0


def test_bulk_student_import_csv_and_dedup(client: TestClient) -> None:
    _, headers = auth_headers(client)
    exam_id = client.post(
        "/api/v1/exams",
        headers=headers,
        json={"subject": "Chemistry", "title": "Quiz 2", "exam_date": "2026-12-22"},
    ).json()["exam_id"]

    csv_payload = "roll_no,name\n101, Aarav Sharma\n102, Diya Patel\n101, Duplicate Aarav\n103\tRohan Nair\n"
    resp = client.post(
        f"/api/v1/exams/{exam_id}/students/bulk",
        headers=headers,
        json={"csv_text": csv_payload},
    )
    assert resp.status_code == 201, resp.text
    body = resp.json()
    assert body["created_count"] == 3
    assert body["skipped_count"] == 1
    assert [s["roll_no"] for s in body["students"]] == ["101", "102", "103"]


def test_rubric_dry_run_and_pending_answer_auto_refresh(client: TestClient) -> None:
    _, headers = auth_headers(client)
    _, q_id, s1_id, _, point_ids, _ = _setup_exam_with_osmosis(client, headers)

    # Dry-run reverses solute direction -> 2.0/3.0 + distractor_matched without saving an Answer row
    dry = client.post(
        f"/api/v1/questions/{q_id}/rubric/dry-run",
        headers=headers,
        json={
            "transcript": "Water moves across a semi-permeable membrane from high to low solute concentration"
        },
    )
    assert dry.status_code == 200
    dry_body = dry.json()
    assert dry_body["proposed_mark"] == 2.0
    assert "distractor_matched" in dry_body["flags"]
    assert client.get("/api/v1/answers", headers=headers).json() == []

    # Upload pending answer (currently 3.0), then delete 1 rubric concept -> pending answer auto-refreshes to 2.0!
    crisp_png = make_text_image_bytes(["water moves across membrane", "low to high concentration"])
    ans = client.post(
        "/api/v1/answers",
        headers=headers,
        data={"question_id": str(q_id), "student_id": str(s1_id)},
        files={"image": ("p.png", crisp_png, "image/png")},
    ).json()
    assert ans["proposed_mark"] == 3.0

    client.delete(f"/api/v1/rubric/{point_ids[0]}", headers=headers)
    refreshed = client.get(f"/api/v1/answers/{ans['answer_id']}", headers=headers).json()
    assert refreshed["proposed_mark"] == 2.0


def test_analytics_batch_confirm_and_detailed_matrix_csv(client: TestClient) -> None:
    _, headers = auth_headers(client)
    exam_id, q_id, s1_id, s2_id, _, _ = _setup_exam_with_osmosis(client, headers)
    crisp_png = make_text_image_bytes(["water moves across membrane", "low to high concentration"])

    # s1: clean 3.0 unflagged answer
    client.post(
        "/api/v1/answers",
        headers=headers,
        data={"question_id": str(q_id), "student_id": str(s1_id)},
        files={"image": ("s1.png", crisp_png, "image/png")},
    )
    # s2: edited to trigger distractor_matched flag (must be skipped by batch-confirm!)
    a2 = client.post(
        "/api/v1/answers",
        headers=headers,
        data={"question_id": str(q_id), "student_id": str(s2_id)},
        files={"image": ("s2.png", crisp_png, "image/png")},
    ).json()
    client.patch(
        f"/api/v1/answers/{a2['answer_id']}",
        headers=headers,
        json={"corrected_transcript": "water moves across membrane from high to low solute concentration"},
    )

    bc = client.post(
        f"/api/v1/exams/{exam_id}/batch-confirm",
        headers=headers,
        json={"min_ocr_confidence": 0.75},
    )
    assert bc.status_code == 200
    assert bc.json()["confirmed_count"] == 1
    assert bc.json()["skipped_count"] == 1

    analytics = client.get(f"/api/v1/exams/{exam_id}/analytics", headers=headers)
    assert analytics.status_code == 200
    ab = analytics.json()
    assert ab["confirmed_count"] == 1
    assert ab["pending_count"] == 1
    assert ab["mean_score"] == 3.0
    assert len(ab["question_stats"]) == 1
    assert len(ab["top_misconceptions"]) == 1
    assert ab["top_misconceptions"][0]["kind"] == "distractor"

    detailed_csv = client.get(f"/api/v1/exams/{exam_id}/export?format=detailed", headers=headers)
    assert detailed_csv.status_code == 200
    matrix_rows = list(csv.reader(io.StringIO(detailed_csv.text)))
    assert matrix_rows[0] == [
        "roll_no",
        "name",
        "Q1 (3m)",
        "total_confirmed_marks",
        "max_marks",
        "answers_pending",
    ]
    assert matrix_rows[1] == ["17", "Ananya R", "3.00", "3.00", "3.00", "0"]
    assert matrix_rows[2] == ["18", "Karthik S", "PENDING", "0.00", "3.00", "1"]
