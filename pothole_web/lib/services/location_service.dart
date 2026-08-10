import 'package:geolocator/geolocator.dart';

/// Thin wrapper around geolocator: handles permission requests and exposes
/// a stream of position updates plus a way to grab the latest fix
/// synchronously (used to tag each detection with GPS at capture time).
class LocationService {
  Position? _lastPosition;
  Stream<Position>? _positionStream;

  Position? get lastPosition => _lastPosition;

  /// Call once at app startup. Throws if permission is permanently denied --
  /// the caller should show a settings-redirect dialog in that case.
  Future<void> initialize() async {
    final permission = await _ensurePermission();
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      throw Exception(
          'Location permission denied. GPS is required to tag pothole '
          'locations -- please enable it in device settings.');
    }

    const settings = LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 1, // meters -- update frequently, we're in a moving vehicle
    );

    _positionStream = Geolocator.getPositionStream(locationSettings: settings);
    _positionStream!.listen((pos) {
      _lastPosition = pos;
    });

    // Get an initial fix immediately rather than waiting for the stream's
    // first event, so early detections aren't dropped for lack of GPS.
    _lastPosition = await Geolocator.getCurrentPosition(
      desiredAccuracy: LocationAccuracy.high,
    );
  }

  Future<LocationPermission> _ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw Exception('Location services are disabled on this device.');
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    return permission;
  }
}
