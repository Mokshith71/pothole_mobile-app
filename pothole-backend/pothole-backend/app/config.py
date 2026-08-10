from pydantic_settings import BaseSettings


class Settings(BaseSettings):
    """
    Central config, loaded from environment variables / .env file.
    """

    database_url: str = "postgresql://pothole:pothole@localhost:5432/pothole_db"

    # How close (in meters) a new detection must be to an existing
    # pothole record to be considered the SAME pothole rather than a new one.
    # Typical smartphone GPS accuracy is ~5-10m, so this is the main knob
    # for tuning false-merge vs. false-duplicate rate.
    match_radius_meters: float = 6.0

    # Geohash precision used when generating new pothole IDs.
    # 7 characters ~ 153m x 153m cell at the equator, plenty coarse
    # for a human-readable ID prefix (the DB match itself uses real geometry,
    # not the geohash, so this only affects ID readability/sortability).
    geohash_precision: int = 7

    class Config:
        env_file = ".env"


settings = Settings()
