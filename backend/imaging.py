import hashlib
import io
import threading
import warnings
from typing import BinaryIO

import imagehash
from PIL import Image, ImageOps, ImageStat

from config import Settings
from errors import api_error

# Near-blank images all get nearly the same pHash, so comparing them gives false matches.
MIN_CONTRAST_STDDEV = 5.0

# A small file can unpack to hundreds of megabytes, so only a few images are held in memory at once.
MAX_AT_ONCE = 2
MAX_WAIT_S = 5
reading = threading.BoundedSemaphore(MAX_AT_ONCE)


def read_image(file: BinaryIO, settings: Settings) -> tuple[str, str | None]:
    """Read and hash an uploaded image, waiting briefly for a turn."""
    if not reading.acquire(timeout=MAX_WAIT_S):
        raise api_error(503, "server_busy", "Many photos are being checked. Try again in a minute.")
    try:
        return hash_image(file.read(settings.max_image_bytes + 1), settings)
    finally:
        reading.release()


def hash_image(data: bytes, settings: Settings) -> tuple[str, str | None]:
    """Return (SHA-256 hex, 64-character pHash bit string or None)."""
    if len(data) > settings.max_image_bytes:
        raise api_error(413, "image_too_large", "Image file is too large.")
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", Image.DecompressionBombWarning)  # checked explicitly below
            with Image.open(io.BytesIO(data), formats=("JPEG", "PNG", "WEBP")) as image:
                if image.width * image.height > settings.max_image_pixels:
                    raise api_error(413, "image_too_large", "Image has too many pixels.")
                # Apply EXIF rotation: re-saved copies usually have it baked in.
                gray = ImageOps.exif_transpose(image).convert("L")
    except (OSError, ValueError, SyntaxError, Image.DecompressionBombError):
        raise api_error(422, "image_invalid", "File is not a readable JPEG, PNG or WebP image.")
    phash = None
    if ImageStat.Stat(gray).stddev[0] >= MIN_CONTRAST_STDDEV:
        phash = "".join("1" if bit else "0" for bit in imagehash.phash(gray).hash.flatten())
    return hashlib.sha256(data).hexdigest(), phash
