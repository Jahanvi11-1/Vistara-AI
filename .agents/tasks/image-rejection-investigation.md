# Image Upload Rejection Investigation Report

## Summary Answer

A valid `.jpeg` image is rejected because **Flutter's `http` package sends `application/octet-stream` as the `Content-Type`** when no `MediaType` is explicitly set on `MultipartFile.fromBytes`, and the FastAPI backend rejects any MIME type that does not start with `image/`.

There are two separate bugs — either one alone is enough to cause rejection:

| # | Location | Bug | Trigger condition |
|---|----------|-----|-------------------|
| 1 | `api_service.dart` lines 75–80 | `MultipartFile.fromBytes` is called with no `contentType` argument; the `http` package defaults to `application/octet-stream` | Every image upload on every platform |
| 2 | `main.py` lines 325–332 | MIME validation rejects anything not starting with `image/`; `application/octet-stream` does not start with `image/` | Triggered immediately by bug 1 |

A third, independent potential cause (extension only, no progressive JPEG sniffing) is documented below but is not currently a live bug.

---

## Evidence

### 1. Flutter side — `api_service.dart`

**File:** `vistara/lib/services/api_service.dart`

```dart
// Line 74–80
for (final img in imageFiles) {
  request.files.add(
    http.MultipartFile.fromBytes(   // ← line 75
      'images',
      img.bytes,
      filename: img.name,           // ← no contentType argument
    ),
  );
}
```

`MultipartFile.fromBytes` signature (from `http` ^1.2.0 / pub.dev documentation):

```
factory MultipartFile.fromBytes(String field, List<int> value,
    {String? filename, MediaType? contentType})
```

> "contentType currently defaults to `application/octet-stream`, but in the future may be inferred from filename."

Because `contentType` is never passed, every image — regardless of whether it is a `.jpg`, `.jpeg`, `.png`, or `.webp` — is sent with `Content-Type: application/octet-stream`.

The same omission exists for the PDF path (line 60–65), but PDFs are not routed through `validate_image` so it has no effect there.

---

### 2. FastAPI side — `main.py` MIME validation

**File:** `vistara-backend/main.py`

```python
# Line 302–303
ALLOWED_IMAGE_EXTENSIONS = {".jpg", ".jpeg", ".png", ".webp"}
ALLOWED_IMAGE_MIMETYPES = {"image/jpeg", "image/png", "image/webp"}
```

```python
# Lines 325–332
if content_type and content_type.lower() not in ALLOWED_IMAGE_MIMETYPES:
    # Also allow content_type starting with image/ as a lenient check
    if not content_type.lower().startswith("image/"):
        raise HTTPException(
            status_code=422,
            detail=f"Invalid MIME type '{content_type}' for image upload.",
        )
```

**What this does:** The guard fires whenever `content_type` is truthy AND is not in the allowed set AND does not start with `image/`. `application/octet-stream` satisfies all three conditions → 422 is raised.

The lenient `startswith("image/")` escape hatch would save a file sent as `image/tiff` or `image/bmp`, but it does nothing for `application/octet-stream`.

**Where `content_type` comes from (line 845):**

```python
image_tuples.append((img_bytes, img_upload.filename or "image", img_upload.content_type))
```

FastAPI's `UploadFile.content_type` reflects exactly what the client sends in the multipart `Content-Type` header. There is no byte-sniffing fallback.

---

### 3. Full rejection path

```
Flutter picks photo.jpeg via file_picker
  → FilePicker returns Uint8List bytes + name "photo.jpeg"
  → api_service.dart line 75: MultipartFile.fromBytes('images', bytes, filename: 'photo.jpeg')
      ↳ no contentType argument → http package sets Content-Type: application/octet-stream

FastAPI receives multipart request
  → UploadFile.content_type = "application/octet-stream"
  → analyze_contract() line 845: appends ("application/octet-stream") to image_tuples
  → extract_image_pages() line 430: calls validate_image(bytes, "photo.jpeg", "application/octet-stream")

validate_image() (lines 325–332):
  ext = ".jpeg"  → PASSES (line 319: ".jpeg" is in ALLOWED_IMAGE_EXTENSIONS)
  content_type = "application/octet-stream"
    → not in ALLOWED_IMAGE_MIMETYPES               → condition True
    → not startswith("image/")                     → condition True
    → raises HTTPException(422, "Invalid MIME type 'application/octet-stream' for image upload.")
```

The extension check at line 319 passes correctly (`.jpeg` is in `ALLOWED_IMAGE_EXTENSIONS`). The rejection happens exclusively at the MIME check.

---

### 4. Extension check — is `.jpeg` covered?

Yes. Line 302 of `main.py`:

```python
ALLOWED_IMAGE_EXTENSIONS = {".jpg", ".jpeg", ".png", ".webp"}
```

Both `jpg` and `jpeg` are present. A file named `photo.jpeg` will not be rejected on extension grounds. This is **not** a bug.

---

### 5. Progressive JPEG / byte-sniffing

There is **no `imghdr`, `python-magic`, or any other byte-sniffing** anywhere in `main.py` (confirmed by grep across the full file). The validation path is:

1. Extension check (string comparison)
2. MIME type check (string comparison against client-supplied header)
3. Size check (byte count)
4. Dimension check (`PIL.Image.open` → `.size`)

Progressive JPEGs are **not** at risk from `imghdr` misidentification because `imghdr` is never imported or called. `PIL.Image.open` handles progressive JPEGs correctly, so step 4 would not reject them. This is **not** a bug.

---

### 6. Other validation — could anything reject before MIME check?

The checks in `validate_image` run in this order:

| Order | Check | Condition for rejection |
|-------|-------|------------------------|
| 1 | Extension | Not in `{".jpg", ".jpeg", ".png", ".webp"}` |
| 2 | **MIME type** | Not in allowed set AND not starting with `image/` |
| 3 | File size | > 20 MB |
| 4 | Empty file | 0 bytes |
| 5 | Dimension (PIL) | < 10 px or > 8000 px per side |

For a typical `.jpeg` photo, only check 2 fires. No pre-MIME check can incorrectly reject a valid image.

---

## Root Cause

**Single root cause:** `api_service.dart` never passes `contentType` to `MultipartFile.fromBytes`. The `http ^1.2.0` package's documented default is `application/octet-stream`. FastAPI's MIME guard then rejects it because `application/octet-stream` does not start with `image/`.

---

## Recommended Fixes (do not implement — investigation only)

### Fix A — Flutter side (preferred, fixes the root cause)

Add a `contentType` argument to every `MultipartFile.fromBytes` call for images in `api_service.dart`. Derive the `MediaType` from the filename extension:

```dart
import 'package:http_parser/http_parser.dart';

MediaType _mediaTypeFromName(String name) {
  final ext = name.toLowerCase().split('.').last;
  const map = {
    'jpg':  MediaType('image', 'jpeg'),
    'jpeg': MediaType('image', 'jpeg'),
    'png':  MediaType('image', 'png'),
    'webp': MediaType('image', 'webp'),
  };
  return map[ext] ?? MediaType('application', 'octet-stream');
}

// In analyzeContract():
request.files.add(
  http.MultipartFile.fromBytes(
    'images',
    img.bytes,
    filename: img.name,
    contentType: _mediaTypeFromName(img.name),  // ← add this
  ),
);
```

### Fix B — Backend side (defensive fallback, fixes for any client that sends octet-stream)

In `validate_image` (`main.py` lines 325–332), when `content_type` is `application/octet-stream`, treat it as "unset" rather than "wrong", since it is the browser/HTTP default for binary data. The extension has already been validated at this point:

```python
# Replace lines 325–332 with:
effective_ct = content_type.lower() if content_type else None

# Treat octet-stream as "not provided" — extension already validated above
if effective_ct and effective_ct != "application/octet-stream":
    if effective_ct not in ALLOWED_IMAGE_MIMETYPES and not effective_ct.startswith("image/"):
        raise HTTPException(
            status_code=422,
            detail=f"Invalid MIME type '{content_type}' for image upload.",
        )
```

**Recommendation:** apply both fixes. Fix A is correct behavior (send accurate MIME types). Fix B provides resilience for other clients or edge cases where content-type inference fails.
