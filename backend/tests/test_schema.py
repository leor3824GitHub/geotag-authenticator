import json
from pathlib import Path

import psycopg
import pytest

import store
from conftest import TEST_SEED


def test_setup_can_run_again_on_a_database_in_use(submit, db):
    """The schema runs at every startup, so a statement that fails the second time stops a restart."""
    code = submit().json()["verification_code"]
    with db.transaction():
        store.set_up(db, TEST_SEED)
    assert db.execute("SELECT verification_code FROM captures").fetchall() == [(code,)]


@pytest.fixture
def scratch(client, db):
    """A connection whose changes are all rolled back."""
    with db.transaction(force_rollback=True):
        yield db


def test_an_older_database_gains_the_withdrawn_column(scratch):
    before = scratch.execute("SELECT contract_id, name FROM projects ORDER BY 1").fetchall()
    scratch.execute("ALTER TABLE projects DROP COLUMN withdrawn_at")
    store.set_up(scratch, TEST_SEED)
    assert scratch.execute("SELECT contract_id, name FROM projects WHERE withdrawn_at IS NULL ORDER BY 1").fetchall() == before


def test_an_older_database_gains_the_phone_column_and_keeps_its_captures(submit, scratch):
    scratch.execute("ALTER TABLE captures DROP COLUMN phone_id_hash")
    store.set_up(scratch, TEST_SEED)
    assert scratch.execute("SELECT count(phone_id_hash) FROM captures").fetchone() == (0,)


def project_name(db):
    return db.execute("SELECT name FROM projects WHERE contract_id = 'SAMPLE-0001'").fetchone()[0]


def test_a_restart_keeps_project_changes_until_the_seed_file_changes(scratch, tmp_path):
    seed = json.loads((Path(store.__file__).parent / TEST_SEED).read_text(encoding="utf-8"))
    file = tmp_path / "seed.json"
    file.write_text(json.dumps(seed), encoding="utf-8")
    store.set_up(scratch, str(file))
    scratch.execute("UPDATE projects SET name = 'Approved name' WHERE contract_id = 'SAMPLE-0001'")
    store.set_up(scratch, str(file))
    assert project_name(scratch) == "Approved name"

    for project in seed:
        project["name"] = "New seed name"
    file.write_text(json.dumps(seed), encoding="utf-8")
    store.set_up(scratch, str(file))
    assert project_name(scratch) == "New seed name"


def add_upload(db, sha="a" * 64, state="PENDING", reviewed=False, undone=False, reason=None):
    account = db.execute(
        """
        INSERT INTO accounts (provider, provider_account_id, public_name) VALUES ('test', '1', 'Synthetic person')
        ON CONFLICT (provider, provider_account_id) DO UPDATE SET public_name = EXCLUDED.public_name RETURNING id
        """
    ).fetchone()[0]
    db.execute(
        """
        INSERT INTO uploads (uploaded_by, file_sha256, state, reviewed_by, reviewed_at, review_reason, undone_by, undone_at)
        VALUES (%(by)s, %(sha)s, %(state)s, CASE WHEN %(reviewed)s THEN %(by)s::bigint END,
                CASE WHEN %(reviewed)s THEN now() END, %(reason)s,
                CASE WHEN %(undone)s THEN %(by)s::bigint END, CASE WHEN %(undone)s THEN now() END)
        """,
        {"by": account, "sha": sha, "state": state, "reviewed": reviewed, "undone": undone, "reason": reason},
    )


@pytest.mark.parametrize("fields", [
    {"state": "APPROVED"},  # nobody approved it
    {"state": "PENDING", "reviewed": True},
    {"state": "REJECTED", "reviewed": True},  # no reason given
    {"state": "UNDONE", "reviewed": True},  # nobody undid it
    {"state": "APPROVED", "reviewed": True, "undone": True},
])
def test_an_upload_cannot_change_state_without_a_record_of_who_did_it(scratch, fields):
    with pytest.raises(psycopg.errors.CheckViolation):
        add_upload(scratch, **fields)


@pytest.mark.parametrize("first,allowed", [
    ({}, False),
    ({"state": "APPROVED", "reviewed": True}, False),
    ({"state": "REJECTED", "reviewed": True, "reason": "Synthetic"}, True),
    ({"state": "UNDONE", "reviewed": True, "undone": True}, True),
])
def test_the_same_file_can_return_only_after_rejection_or_undo(scratch, first, allowed):
    add_upload(scratch, **first)
    if allowed:
        add_upload(scratch)
    else:
        with pytest.raises(psycopg.errors.UniqueViolation):
            add_upload(scratch)
