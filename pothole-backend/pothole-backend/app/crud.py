from typing import Optional
from datetime import datetime

from sqlalchemy import func, select
from sqlalchemy.orm import Session
from geoalchemy2 import Geography
from geoalchemy2.functions import ST_DWithin, ST_Distance, ST_MakePoint, ST_SetSRID

from app.config import settings
from app.models import Pothole, Detection
from app.schemas import DetectionIn
from app.geo_utils import generate_pothole_id, compute_detection_severity, severity_label


def _point(lon: float, lat: float):
    """Build a PostGIS geography point from lon/lat (note: PostGIS wants lon first)."""
    return func.cast(
        ST_SetSRID(ST_MakePoint(lon, lat), 4326),
        Geography(geometry_type="POINT", srid=4326),
    )


def find_nearest_pothole(db: Session, latitude: float, longitude: float) -> tuple[Optional[Pothole], Optional[float]]:
    """
    Find the closest existing pothole within MATCH_RADIUS_METERS, if any.

    Uses ST_DWithin (fast, index-friendly) to filter candidates, then
    ST_Distance to order them and pick the single closest one. Returns
    (pothole_or_None, distance_in_meters_or_None).
    """
    new_point = _point(longitude, latitude)
    radius = settings.match_radius_meters

    distance_expr = ST_Distance(Pothole.geom, new_point)

    stmt = (
        select(Pothole, distance_expr.label("dist"))
        .where(ST_DWithin(Pothole.geom, new_point, radius))
        .order_by(distance_expr)
        .limit(1)
    )
    row = db.execute(stmt).first()
    if row is None:
        return None, None
    pothole, dist = row
    return pothole, float(dist)


def _update_centroid(pothole: Pothole, new_lat: float, new_lon: float, new_confidence: float) -> None:
    """
    Weighted running average of the pothole's centroid, weighted by
    detection_count so far vs. the new point's confidence. This keeps a
    handful of noisy low-confidence detections from dragging the centroid
    away from where most solid detections land.
    """
    n = pothole.detection_count
    w_old = n
    w_new = max(new_confidence, 0.1)  # avoid a near-zero-confidence point being ignored entirely
    total_w = w_old + w_new

    pothole.latitude = (pothole.latitude * w_old + new_lat * w_new) / total_w
    pothole.longitude = (pothole.longitude * w_old + new_lon * w_new) / total_w
    pothole.geom = _point(pothole.longitude, pothole.latitude)


def find_or_create_pothole(db: Session, detection_in: DetectionIn) -> tuple[Pothole, bool, Optional[float]]:
    """
    The core dedup entrypoint. Given an incoming detection:
      1. Look for an existing pothole within the match radius.
      2. If found: update its centroid, running confidence average,
         severity, detection_count, last_seen -- then log the raw Detection.
      3. If not found: create a brand new Pothole with a fresh ID -- then
         log the raw Detection against it.

    Returns (pothole, matched_existing: bool, distance_to_match_m: float|None)
    """
    lat, lon = detection_in.latitude, detection_in.longitude
    captured_at = detection_in.captured_at or datetime.utcnow()

    detection_severity = compute_detection_severity(
        detection_in.confidence, detection_in.bbox_area_ratio
    )

    existing, distance = find_nearest_pothole(db, lat, lon)

    if existing is not None:
        n = existing.detection_count
        existing.avg_confidence = (existing.avg_confidence * n + detection_in.confidence) / (n + 1)
        existing.severity_score = (existing.severity_score * n + detection_severity) / (n + 1)
        existing.detection_count = n + 1
        existing.severity = severity_label(existing.severity_score, existing.detection_count)
        _update_centroid(existing, lat, lon, detection_in.confidence)
        existing.last_seen = captured_at

        pothole = existing
        matched = True
    else:
        pothole_id = generate_pothole_id(lat, lon)
        pothole = Pothole(
            id=pothole_id,
            latitude=lat,
            longitude=lon,
            geom=_point(lon, lat),
            detection_count=1,
            avg_confidence=detection_in.confidence,
            severity_score=detection_severity,
            severity=severity_label(detection_severity, 1),
            first_seen=captured_at,
            last_seen=captured_at,
        )
        db.add(pothole)
        db.flush()  # get pothole.id available for the FK below
        matched = False

    detection_row = Detection(
        pothole_id=pothole.id,
        latitude=lat,
        longitude=lon,
        geom=_point(lon, lat),
        confidence=detection_in.confidence,
        bbox_area_ratio=detection_in.bbox_area_ratio,
        device_id=detection_in.device_id,
        captured_at=captured_at,
    )
    db.add(detection_row)

    db.commit()
    db.refresh(pothole)

    return pothole, matched, distance


def list_potholes(
    db: Session,
    min_lat: Optional[float] = None,
    max_lat: Optional[float] = None,
    min_lon: Optional[float] = None,
    max_lon: Optional[float] = None,
    min_severity_score: Optional[float] = None,
    limit: int = 200,
    offset: int = 0,
):
    """
    List potholes, optionally filtered to a map bounding box (for the
    dashboard) and/or a minimum severity score.
    """
    stmt = select(Pothole)

    if None not in (min_lat, max_lat, min_lon, max_lon):
        stmt = stmt.where(
            Pothole.latitude.between(min_lat, max_lat),
            Pothole.longitude.between(min_lon, max_lon),
        )

    if min_severity_score is not None:
        stmt = stmt.where(Pothole.severity_score >= min_severity_score)

    stmt = stmt.order_by(Pothole.severity_score.desc()).limit(limit).offset(offset)
    return db.execute(stmt).scalars().all()


def get_pothole(db: Session, pothole_id: str) -> Optional[Pothole]:
    return db.get(Pothole, pothole_id)
