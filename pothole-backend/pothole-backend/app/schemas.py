from datetime import datetime
from typing import Optional

from pydantic import BaseModel, Field, ConfigDict

from app.models import Severity


class DetectionIn(BaseModel):
    """What the mobile app / edge inference service sends per detection."""

    latitude: float = Field(..., ge=-90, le=90)
    longitude: float = Field(..., ge=-180, le=180)
    confidence: float = Field(..., ge=0, le=1)
    bbox_area_ratio: float = Field(..., ge=0, le=1, description="bbox area / frame area")
    device_id: Optional[str] = None
    captured_at: Optional[datetime] = None


class DetectionOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    pothole_id: str
    latitude: float
    longitude: float
    confidence: float
    bbox_area_ratio: float
    device_id: Optional[str]
    captured_at: datetime


class PotholeOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    latitude: float
    longitude: float
    detection_count: int
    avg_confidence: float
    severity_score: float
    severity: Severity
    road_name: Optional[str]
    first_seen: datetime
    last_seen: datetime


class DetectionResult(BaseModel):
    """Response returned right after ingesting a detection."""

    pothole: PotholeOut
    matched_existing: bool
    distance_to_match_m: Optional[float] = None
