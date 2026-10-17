# Coach server API v1

## GET /health

Returns `200` with `{"status":"ok","provider":"mock"}`. `provider` is `mock`, `deepseek`, or `gemini` depending on `COACH_PROVIDER`.

## POST /v1/coach

Content-Type: `application/json`

```json
{"imageBase64":"<base64 JPEG, without a data-URL prefix>"}
```

Maximum decoded image: 2,000,000 bytes. Request body limit: 3 MB. The iOS app prepares an oriented JPEG with maximum dimension 1280 pixels.

Success (`200`):

```json
{
  "tips": [
    {"category":"Framing","instruction":"Check the edges of your frame for distracting objects."},
    {"category":"Background","instruction":"Try a small step sideways to find a cleaner background."},
    {"category":"Steadiness","instruction":"Hold your phone with both hands and pause before tapping the shutter."}
  ],
  "isMock": true
}
```

Exactly three distinct tips; category and instruction must contain non-whitespace text. Each instruction is at most 240 characters. The sample above is fixed mock output, not an assessment of a submitted image. Vision providers return `isMock: false`.

Errors use Vapor's JSON error envelope (`error`, `reason`): `400` for malformed input, `413` for excessive bodies, `502` for invalid provider output or a failed vendor call. The app presents a retryable error and leaves normal photo capture available. Network timeout: 30 seconds on the client; the server waits 20 seconds for the vendor.

## POST /v1/frame

Same request body and image limits as `/v1/coach`. The iOS app sends what its screen shows, as a JPEG with a 512-pixel long edge, every few seconds while AI framing is on and the shot isn't lined up.

Success (`200`):

```json
{
  "subject": "person",
  "subjectBox": {"x":0.316,"y":0.297,"width":0.262,"height":0.591},
  "target": {"x":0.1,"y":0.297,"width":0.262,"height":0.591},
  "isMock": false
}
```

Boxes are normalized to the submitted image with a top-left origin. `subjectBox` bounds the subject as it appears now; `target` is where its box should be after the person moves the phone. When nothing is worth framing, the response is `{"isMock":false}` with the other fields absent. Every box must lie inside the image and be at least 2% of it on each side, and the subject name is at most 40 characters; anything else is `502`. The mock provider returns a fixed plan with `isMock: true`. Errors match `/v1/coach`; the client times out after 15 seconds and keeps the on-device guide.

Images are not persisted by this server or logged as request bodies; for each framing answer it logs only the subject name, the model's time, and the image size. DeepSeek and Gemini receive the prepared JPEG for that request; follow each vendor's retention policy. Gemini free-tier data may be used to improve Google products. There is no authentication in this development API; do not expose it publicly as-is.
