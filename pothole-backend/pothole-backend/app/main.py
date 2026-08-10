from typing import Optional, List

from fastapi import FastAPI, Depends, HTTPException
from sqlalchemy import text
from sqlalchemy.orm import Session

from app.database import engine, Base, get_db
from app import crud
from app.schemas import DetectionIn, DetectionResult, PotholeOut, DetectionOut

app = FastAPI(
    title="Smart Pothole Detection API",
    description="Ingests pothole detections from vehicle dashcams, deduplicates them "
    "by location, and exposes aggregated pothole records with severity.",
    version="0.1.0",
)


@app.on_event("startup")
def on_startup():
    with engine.connect() as conn:
        conn.execute(text("CREATE EXTENSION IF NOT EXISTS postgis"))
        conn.commit()
    Base.metadata.create_all(bind=engine)


@app.get("/health")
def health():
    return {"status": "ok"}


@app.post("/api/v1/detections", response_model=DetectionResult)
def ingest_detection(detection: DetectionIn, db: Session = Depends(get_db)):
    """
    Main ingestion endpoint. The mobile app / edge inference service calls
    this once per YOLOv8 detection event. Handles matching against existing
    potholes or creating a new one, entirely server-side.
    """
    pothole, matched, distance = crud.find_or_create_pothole(db, detection)
    return DetectionResult(
        pothole=PotholeOut.model_validate(pothole),
        matched_existing=matched,
        distance_to_match_m=distance,
    )


@app.get("/api/v1/potholes", response_model=List[PotholeOut])
def get_potholes(
    min_lat: Optional[float] = None,
    max_lat: Optional[float] = None,
    min_lon: Optional[float] = None,
    max_lon: Optional[float] = None,
    min_severity_score: Optional[float] = None,
    limit: int = 200,
    offset: int = 0,
    db: Session = Depends(get_db),
):
    """
    List potholes, optionally scoped to a map bounding box -- this is what
    the dashboard/map view calls as the user pans/zooms.
    """
    potholes = crud.list_potholes(
        db, min_lat, max_lat, min_lon, max_lon, min_severity_score, limit, offset
    )
    return potholes


@app.get("/api/v1/potholes/{pothole_id}", response_model=PotholeOut)
def get_pothole_detail(pothole_id: str, db: Session = Depends(get_db)):
    pothole = crud.get_pothole(db, pothole_id)
    if pothole is None:
        raise HTTPException(status_code=404, detail="Pothole not found")
    return pothole


@app.get("/api/v1/potholes/{pothole_id}/detections", response_model=List[DetectionOut])
def get_pothole_detections(pothole_id: str, db: Session = Depends(get_db)):
    pothole = crud.get_pothole(db, pothole_id)
    if pothole is None:
        raise HTTPException(status_code=404, detail="Pothole not found")
    return pothole.detections
