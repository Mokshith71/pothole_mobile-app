import 'dart:convert';
import 'package:http/http.dart' as http;

/// Posts detections to the backend's /api/v1/detections endpoint.
/// Mirrors the DetectionIn / DetectionResult schemas in pothole-backend.
class ApiService {
  final String baseUrl;
  final String deviceId;

  ApiService({required this.baseUrl, required this.deviceId});

  /// Fire-and-forget style: failures are logged, not thrown, since a single
  /// dropped detection over a flaky mobile connection shouldn't crash the
  /// capture loop. The backend also naturally recovers -- a missed
  /// detection just means one fewer data point for a pothole that will
  /// likely be re-detected on a later pass anyway.
  Future<void> postDetection({
    required double latitude,
    required double longitude,
    required double confidence,
    required double bboxAreaRatio,
  }) async {
    final uri = Uri.parse('$baseUrl/api/v1/detections');

    try {
      final response = await http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'latitude': latitude,
              'longitude': longitude,
              'confidence': confidence,
              'bbox_area_ratio': bboxAreaRatio,
              'device_id': deviceId,
              'captured_at': DateTime.now().toUtc().toIso8601String(),
            }),
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode != 200) {
        // ignore: avoid_print
        print('Detection POST failed: ${response.statusCode} ${response.body}');
        return;
      }

      final result = jsonDecode(response.body) as Map<String, dynamic>;
      final pothole = result['pothole'] as Map<String, dynamic>;
      final matched = result['matched_existing'] as bool;

      // ignore: avoid_print
      print(
        '${matched ? "MATCHED" : "NEW"} pothole=${pothole['id']} '
        'severity=${pothole['severity']} count=${pothole['detection_count']}',
      );
    } catch (e) {
      // ignore: avoid_print
      print('Detection POST error: $e');
    }
  }
}
