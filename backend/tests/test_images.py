import io

from conftest import make_photo
from PIL import Image


def check(client, photo):
    response = client.post("/v1/verify/image", files={"image": ("p.jpg", photo, "image/jpeg")})
    assert response.status_code == 200
    return response.json()


def test_exact_copy(client, submit):
    photo = make_photo(1)
    code = submit(photo=photo).json()["verification_code"]
    result = check(client, photo)
    assert result["status"] == "CRYPTO_VERIFIED"
    assert result["capture"]["verification_code"] == code


def test_resized_and_recompressed_copy(client, submit):
    code = submit(photo=make_photo(1)).json()["verification_code"]
    result = check(client, make_photo(1, size=(320, 240), quality=40))
    assert result["status"] == "DERIVED_MATCH"
    assert result["capture"]["verification_code"] == code


def test_exif_rotated_original_matches_upright_copy(client, submit):
    upright = Image.open(io.BytesIO(make_photo(1)))
    exif = Image.Exif()
    exif[0x0112] = 6  # stored sideways; viewers rotate it 90 degrees clockwise
    out = io.BytesIO()
    upright.transpose(Image.Transpose.ROTATE_90).save(out, "JPEG", quality=92, exif=exif)
    submit(photo=out.getvalue())
    assert check(client, make_photo(1, quality=60))["status"] == "DERIVED_MATCH"


def test_unrelated_photo(client, submit):
    submit(photo=make_photo(1))
    result = check(client, make_photo(2))
    assert (result["status"], result["capture"]) == ("UNLINKED_FORENSIC", None)


def test_blank_images_do_not_match(client, submit):
    def blank(shade):
        out = io.BytesIO()
        Image.new("RGB", (640, 480), (shade,) * 3).save(out, "JPEG")
        return out.getvalue()

    submit(photo=blank(100))
    assert check(client, blank(101))["status"] == "UNLINKED_FORENSIC"


def test_recycled_photo_is_flagged_on_submission_only(client, submit):
    photo = make_photo(1)
    original = submit(photo=photo).json()
    for recycled in (photo, make_photo(1, quality=50)):
        body = submit(photo=recycled).json()
        assert body["status"] == "FLAGGED_DUPLICATE"
        assert body["capture"]["duplicate_of"] == original["verification_code"]
    assert check(client, photo)["status"] == "CRYPTO_VERIFIED"
