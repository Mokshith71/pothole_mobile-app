import uuid

import pygeohash as pgh

from app.config import settings
from app.models import Severity


def generate_pothole_id(latitude: float, longitude: float) -> str:
    """
    Build a human-readable, roughly location-sortable pothole ID.

    Format: PH-<geohash><short-uuid>
    The geohash prefix means IDs for nearby potholes share a common prefix,
    which is handy for debugging / log scanning, even though the actual
    dedup decision is made with real PostGIS distance, not the geohash.
    """
    geohash = pgh.encode(latitude, longitude, precision=settings.geohash_precision)
    short_uuid = uuid.uuid4().hex[:6]
    return f"PH-{geohash}-{short_uuid}"


def compute_detection_severity(confidence: float, bbox_area_ratio: float) -> float:
    """
    Per-detection severity contribution, 0-1.

    bbox_area_ratio is the dominant signal (a bigger apparent pothole is
    worse), confidence is a secondary weight (low-confidence detections
    shouldn't swing severity much). This is intentionally simple for v1 —
    it does NOT correct for distance-to-camera, which is the main known
    limitation (see notes in README).
    """
    bbox_component = min(bbox_area_ratio * 8, 1.0)  # scale up small ratios
    return round(0.7 * bbox_component + 0.3 * confidence, 4)


def severity_label(score: float, detection_count: int) -> Severity:
    """
    Map a severity score (+ how many times it's been seen) to a category.
    A pothole seen many times gets bumped up a tier even at moderate score,
    since detection frequency is itself a proxy for how much traffic
    it's affecting.
    """
    boosted = score + min(detection_count, 20) * 0.01

    if boosted >= 0.75:
        return Severity.critical
    if boosted >= 0.5:
        return Severity.high
    if boosted >= 0.25:
        return Severity.medium
    return Severity.low
