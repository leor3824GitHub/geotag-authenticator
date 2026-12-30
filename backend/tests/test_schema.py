import store
from conftest import TEST_SEED


def test_setup_can_run_again_on_a_database_in_use(submit, db):
    """The schema runs at every startup, so a statement that fails the second time stops a restart."""
    code = submit().json()["verification_code"]
    with db.transaction():
        store.set_up(db, TEST_SEED)
    assert db.execute("SELECT verification_code FROM captures").fetchall() == [(code,)]
