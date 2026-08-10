import enum

from geoalchemy2 import Geography
from sqlalchemy import (
    Column,
    String,
    Float,
    Integer,
    DateTime,
    ForeignKey,
    Enum as SAEnum,
    func,
)
from sqlalchemy.orm import relationship

from app.database import Base


class Severity(str, enum.Enum):
    low = "low"
    medium = "medium"
    high = "high"
    critical = "critical"


class Pothole(Base):
    """
    A single physical pothole, identified across many detections.

    This is the deduplicated record: many raw Detection rows can point
    to one Pothole. lat/lon here represent a confidence-weighted centroid
    that is updated (not overwritten) every time a new matching detection
    arrives.
    """

    __tablename__ = "potholes"

    id = Column(String, primary_key=True)  # e.g. PH-tdr1y2z-9f3a1c
    latitude = Column(Float, nullable=False)
    longitude = Column(Float, nullable=False)

    # PostGIS geography column used for all spatial queries (ST_DWithin, ST_Distance).
    # SRID 4326 = standard lat/lon (WGS84).
    geom = Column(Geography(geometry_type="POINT", srid=4326), nullable=False, index=True)

    detection_count = Column(Integer, nullable=False, default=1)
    avg_confidence = Column(Float, nullable=False, default=0.0)
    severity_score = Column(Float, nullable=False, default=0.0)  # 0.0 - 1.0
    severity = Column(SAEnum(Severity), nullable=False, default=Severity.low)

    road_name = Column(String, nullable=True)

    first_seen = Column(DateTime(timezone=True), server_default=func.now())
    last_seen = Column(DateTime(timezone=True), server_default=func.now(), onupdate=func.now())

    detections = relationship("Detection", back_populates="pothole", cascade="all, delete-orphan")


class Detection(Base):
    """
    A single raw detection event coming in from a vehicle's dashcam pipeline.
    Kept even after being matched to a Pothole, both for audit purposes and
    so a periodic batch job (e.g. DBSCAN re-clustering) can recompute
    pothole boundaries from the raw point cloud if needed.
    """

    __tablename__ = "detections"

    id = Column(Integer, primary_key=True, autoincrement=True)
    pothole_id = Column(String, ForeignKey("potholes.id"), nullable=False, index=True)

    latitude = Column(Float, nullable=False)
    longitude = Column(Float, nullable=False)
    geom = Column(Geography(geometry_type="POINT", srid=4326), nullable=False)

    confidence = Column(Float, nullable=False)  # YOLOv8 detection confidence, 0-1
    bbox_area_ratio = Column(Float, nullable=False)  # bbox area / frame area, 0-1

    device_id = Column(String, nullable=True)
    captured_at = Column(DateTime(timezone=True), nullable=False, server_default=func.now())

    pothole = relationship("Pothole", back_populates="detections")
