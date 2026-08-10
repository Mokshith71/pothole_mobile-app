# Smart Pothole Detection — Backend

FastAPI + PostgreSQL/PostGIS backend that ingests pothole detections from
vehicle dashcams and deduplicates them by location, so the same physical
pothole doesn't get counted as N different potholes just because N vehicles
drove over it.

## Quick start

```bash
cp .env.example .env
docker compose up --build
```

This starts:
- `db` — Postgres 16 with the PostGIS extension
- `api` — FastAPI app on http://localhost:8000 (docs at `/docs`)

The API creates the `postgis` extension and all tables automatically on
startup — no manual migration step needed for this MVP.

## Core idea: how deduplication works

Every incoming detection is `(latitude, longitude, confidence, bbox_area_ratio, device_id, captured_at)`.

1. `find_nearest_pothole()` runs a PostGIS `ST_DWithin` query against the
   `potholes` table using `MATCH_RADIUS_METERS` (default 6m — tuned to
   absorb typical smartphone GPS drift without merging distinct potholes).
2. **Match found** → the existing pothole's centroid, running average
   confidence, severity score, and `detection_count` are all updated. The
   centroid update is confidence-weighted, not a plain overwrite, so noisy
   low-confidence points can't drag the location around.
3. **No match** → a new `Pothole` row is created with a geohash-based ID
   like `PH-tdr1y2z-9f3a1c`.
4. Either way, the raw detection is logged to the `detections` table for
   audit trail and for future batch re-clustering.

All of this logic lives in `app/crud.py::find_or_create_pothole`.

## API endpoints

| Method | Path | Purpose |
|---|---|---|
| POST | `/api/v1/detections` | Ingest one detection event (called per YOLOv8 hit) |
| GET | `/api/v1/potholes` | List potholes, filterable by map bounding box + min severity |
| GET | `/api/v1/potholes/{id}` | Single pothole detail |
| GET | `/api/v1/potholes/{id}/detections` | Raw detection history for a pothole |
| GET | `/health` | Health check |

### Example: ingest a detection

```bash
curl -X POST http://localhost:8000/api/v1/detections \
  -H "Content-Type: application/json" \
  -d '{
    "latitude": 12.9716,
    "longitude": 77.5946,
    "confidence": 0.87,
    "bbox_area_ratio": 0.04,
    "device_id": "test-phone-1"
  }'
```

Send it again with a slightly shifted lat/lon (a few meters) and you should
see `"matched_existing": true` in the response, with `detection_count`
incremented on the returned pothole instead of a new one being created.

### Example: list potholes on a map

```bash
curl "http://localhost:8000/api/v1/potholes?min_lat=12.90&max_lat=13.05&min_lon=77.50&max_lon=77.65&min_severity_score=0.3"
```

## Known limitations (v1) — things to improve next

- **No lane/heading awareness.** Two potholes a few meters apart on
  opposite lanes of a divided road could get merged. A fix: factor in GPS
  bearing/heading and only merge if headings are compatible.
- **Severity doesn't correct for camera distance.** `bbox_area_ratio` from
  a far-away detection looks smaller than the same pothole up close. Real
  fix needs rough depth estimation (stereo, monocular depth model, or
  simple heuristics based on vertical position in frame).
- **No batch re-clustering job yet.** Real-time `ST_DWithin` matching can
  still leave near-duplicate potholes if GPS drift on different days
  exceeds the match radius. A periodic DBSCAN pass over `detections` to
  merge near-duplicate `Pothole` rows is the next thing to build.
- **No auth.** Add API keys per device before this goes anywhere near
  production or a public demo.
- **No image storage.** Detections don't store the actual frame/crop —
  add an `image_ref` (S3/GCS key) column to `Detection` when you wire up
  actual YOLOv8 inference, so severity/label decisions are auditable.

## Project structure

```
pothole-backend/
├── app/
│   ├── main.py        # FastAPI app + routes
│   ├── crud.py         # dedup engine (the core logic)
│   ├── models.py       # SQLAlchemy models (Pothole, Detection)
│   ├── schemas.py       # Pydantic request/response schemas
│   ├── geo_utils.py     # ID generation, severity scoring
│   ├── database.py      # engine/session setup
│   └── config.py        # settings from env vars
├── docker-compose.yml
├── Dockerfile
├── requirements.txt
└── .env.example
```

## Next steps

1. Get this running locally, hit it with `curl`/Postman, and tune
   `MATCH_RADIUS_METERS` against real GPS traces from your test rides.
2. Build the YOLOv8 inference pipeline that produces the
   `(confidence, bbox_area_ratio)` values this API expects.
3. Build the Flutter app: camera capture → on-device or edge inference →
   POST to `/api/v1/detections`.
