"""Submit the drawn sample photos to the videos' own server. Runs in the test image."""

import sys
from pathlib import Path

import httpx
from PIL import Image

sys.path[:0] = [str(Path.cwd()), str(Path.cwd() / "tools"), str(Path.cwd() / "tests")]

from demo_capture import CONTRACT_ID, submit  # noqa: E402
from test_import_dime import component, contract, project as main_row  # noqa: E402
from test_uploads import export  # noqa: E402

DATA = Path("/out")


def main() -> None:
    Image.open(DATA / "river-wall.jpg").resize((640, 480)).save(DATA / "river-wall-copy.jpg", quality=60)
    Image.open(DATA / "road.jpg").save(DATA / "road-copy.jpg", quality=55)
    # A synthetic export for the contributing video: one new project, and one with a moved location.
    rows = (("SAMPLE-0101", "Synthetic sample: covered walkway, uploaded example", 14.60, 121.00),
            ("SAMPLE-0002", "Synthetic sample: farm-to-market road", 14.1800, 120.9170))
    (DATA / "export.zip").write_bytes(export(
        [main_row(code, name) for code, name, _, _ in rows],
        [component(code, lat, lon, contract=f"C-{code}") for code, _, lat, lon in rows],
        [contract(f"C-{code}") for code, *_ in rows],
    ))
    with httpx.Client(base_url="http://api:8000", timeout=30) as client:
        project = client.get(f"/v1/projects/{CONTRACT_ID}").raise_for_status().json()
        for name, options in (("river-wall", {}), ("road", {}), ("hall", {"offline": True}),
                              ("site", {"mock": True}), ("road-copy", {})):
            print(f"{name}: {submit(client, project, (DATA / f'{name}.jpg').read_bytes(), **options)}")


if __name__ == "__main__":
    main()
