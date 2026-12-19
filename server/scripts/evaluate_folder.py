"""CLI batch calibration runner comparing pipeline predictions against teacher ground truth."""

from __future__ import annotations

import argparse
import csv
import sys
from pathlib import Path

from sqlalchemy import select

SERVER_ROOT = Path(__file__).resolve().parent.parent
if str(SERVER_ROOT) not in sys.path:
    sys.path.insert(0, str(SERVER_ROOT))

from app.config import load_settings
from app.db import create_engine_and_session, init_db
from app.models import Question
from app.routers.rubrics import rubric_orm_to_items
from app.services.evaluator import MiniLMEmbedder, evaluate_answer
from app.services.ocr import TrOCROCRService
from app.services.preprocessing import preprocess_answer_image


def levenshtein_distance(a: str, b: str) -> int:
    if a == b:
        return 0
    if not a:
        return len(b)
    if not b:
        return len(a)
    prev = list(range(len(b) + 1))
    for i, ch_a in enumerate(a, start=1):
        curr = [i]
        for j, ch_b in enumerate(b, start=1):
            cost = 0 if ch_a == ch_b else 1
            curr.append(min(curr[j - 1] + 1, prev[j] + 1, prev[j - 1] + cost))
        prev = curr
    return prev[-1]


def character_error_rate(reference: str, hypothesis: str) -> float:
    ref = " ".join(reference.strip().lower().split())
    hyp = " ".join(hypothesis.strip().lower().split())
    if not ref:
        return 0.0 if not hyp else 1.0
    return levenshtein_distance(ref, hyp) / len(ref)


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Evaluate a folder of answer images against a CSV ground-truth sheet."
    )
    parser.add_argument(
        "images_dir_pos",
        nargs="?",
        type=Path,
        help="Folder containing answer image files (positional or use --images)",
    )
    parser.add_argument(
        "ground_truth_csv_pos",
        nargs="?",
        type=Path,
        help="CSV file matching sample_dataset_template.csv (positional or use --csv)",
    )
    parser.add_argument(
        "--images",
        dest="images_opt",
        type=Path,
        default=None,
        help="Folder containing answer image files",
    )
    parser.add_argument(
        "--csv",
        dest="csv_opt",
        type=Path,
        default=None,
        help="CSV file matching sample_dataset_template.csv",
    )
    parser.add_argument("--exam-id", type=int, default=1, help="Exam ID in database for rubric lookup (default: 1)")
    args = parser.parse_args()

    images_dir: Path | None = args.images_opt or args.images_dir_pos
    ground_truth_csv: Path | None = args.csv_opt or args.ground_truth_csv_pos
    if images_dir is None or ground_truth_csv is None:
        parser.error("Provide images directory and CSV path (either `--images DIR --csv FILE` or positional `DIR FILE`).")

    if not images_dir.is_dir():
        sys.exit(f"Error: images_dir does not exist: {images_dir}")
    if not ground_truth_csv.is_file():
        sys.exit(f"Error: ground_truth_csv does not exist: {ground_truth_csv}")

    cfg = load_settings()
    assert cfg.db_path is not None
    engine, session_factory = create_engine_and_session(cfg.db_path)
    init_db(engine)

    ocr = TrOCROCRService(model_name=cfg.trocr_model)
    embedder = MiniLMEmbedder(model_name=cfg.embedder_model)
    print(f"Loading OCR ({ocr.model_name}) on {ocr.device}...")
    ocr.load()
    print(f"Loading embedder ({embedder.model_name}) on {embedder.device}...")
    embedder.load()

    with session_factory() as db, ground_truth_csv.open(newline="", encoding="utf-8") as fh:
        reader = csv.DictReader(fh)
        rows = list(reader)

        if not rows:
            print("No rows found in ground truth CSV.")
            return

        print(
            f"\n{'File':<22} {'Q#':>3} {'Roll':<6} {'CER':>6} {'Pred':>6} {'True':>6} {'Err':>6}  Flags"
        )
        print("-" * 82)

        abs_errors: list[float] = []
        cers: list[float] = []
        exact_hits = 0
        within_half_hits = 0
        evaluated = 0

        for row in rows:
            filename = (row.get("answer_file") or "").strip()
            q_num = int((row.get("question_number") or "0").strip())
            roll_no = (row.get("student_roll_no") or "").strip()
            expected_ocr = row.get("raw_ocr_expected") or ""
            teacher_mark = float((row.get("teacher_mark") or "0").strip())
            max_marks_csv = float((row.get("max_marks") or "0").strip())

            img_path = images_dir / filename
            if not img_path.is_file():
                print(f"{filename:<22} {q_num:>3} {roll_no:<6}  MISSING IMAGE")
                continue

            question = db.execute(
                select(Question).where(Question.exam_id == args.exam_id, Question.number == q_num)
            ).scalar_one_or_none()
            if question is None:
                print(f"{filename:<22} {q_num:>3} {roll_no:<6}  QUESTION NOT FOUND (exam_id={args.exam_id})")
                continue

            raw_bytes = img_path.read_bytes()
            prep = preprocess_answer_image(raw_bytes, cfg)
            flags = list(prep.flags)

            if prep.is_blurred:
                print(f"{filename:<22} {q_num:>3} {roll_no:<6}    N/A    N/A {teacher_mark:>6.2f}    N/A  blur_rejected (var={prep.blur_score:.1f})")
                continue

            if prep.is_blank:
                transcript = ""
            else:
                ocr_res = ocr.transcribe_lines(prep.lines)
                transcript = ocr_res.text
                if ocr_res.confidence < cfg.ocr_conf_min:
                    flags.append("low_ocr_confidence")

            max_marks = max_marks_csv if max_marks_csv > 0 else float(question.max_marks)
            rubric_items = rubric_orm_to_items(list(question.rubric_points))
            eval_res = evaluate_answer(transcript, rubric_items, max_marks, embedder, cfg)
            for f in eval_res.flags:
                if f not in flags:
                    flags.append(f)

            cer = character_error_rate(expected_ocr, transcript)
            err = abs(eval_res.proposed_mark - teacher_mark)

            cers.append(cer)
            abs_errors.append(err)
            if err < 1e-6:
                exact_hits += 1
            if err <= 0.5 + 1e-6:
                within_half_hits += 1
            evaluated += 1

            print(
                f"{filename:<22} {q_num:>3} {roll_no:<6} {cer:>6.3f} "
                f"{eval_res.proposed_mark:>6.2f} {teacher_mark:>6.2f} {err:>6.2f}  {','.join(flags)}"
            )

        print("-" * 82)
        if evaluated == 0:
            print("No samples evaluated.")
            return

        mean_cer = sum(cers) / len(cers)
        mae = sum(abs_errors) / len(abs_errors)
        exact_pct = (exact_hits / evaluated) * 100.0
        within_half_pct = (within_half_hits / evaluated) * 100.0
        print(f"Samples evaluated : {evaluated}")
        print(f"Mean OCR CER      : {mean_cer:.4f} ({mean_cer * 100:.1f}%)")
        print(f"Mark MAE          : {mae:.3f}")
        print(f"Exact-match acc.  : {exact_pct:.1f}% ({exact_hits}/{evaluated})")
        print(f"Within ±0.5 acc.  : {within_half_pct:.1f}% ({within_half_hits}/{evaluated})")

    engine.dispose()


if __name__ == "__main__":
    main()
